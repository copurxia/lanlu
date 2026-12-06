"""OpenAPI 契约导出物校验（issue #24 Phase 2A）。

职责：
- ``write``：把服务端导出的原始 OpenAPI JSON 规范化（键排序、2 空格缩进）后
  写入/比对 ``contracts/openapi/lanlu.v1.json``；
- ``check``：P0 路由覆盖 + summary/tags/responses schema + fixture schema 校验；
- ``breaking``：v1 "只允许追加" 规则（内置），或委托 ``oasdiff`` 二进制。

设计约束：
- 只用 Python 标准库（CI guards job 不装第三方包）；
- 失败信息机器可读：``pointer=... expected=... actual=...``；
- 不解析仓颉源码：artifact 是唯一事实源。
"""

from __future__ import annotations

import difflib
import json
import subprocess
from pathlib import Path
from typing import Any, Iterator

from .errors import ConfigError

# P0 域：issue #24 指定的 auth/archive/search/tankoubon/asset。
# 根级 /api/download_url 与 /api/metadata_plugin 属于 archive 域（archives.cj 注册）。
P0_PREFIXES = (
    "/api/auth/",
    "/api/archives/",
    "/api/assets/",
    "/api/tankoubons/",
)
P0_EXACT = (
    "/api/search",
    "/api/tankoubons",
    "/api/download_url",
    "/api/metadata_plugin",
)
MIN_P0_OPERATIONS = 40
HTTP_METHODS = ("get", "put", "post", "delete", "patch", "head", "options", "trace")


class ContractError(ConfigError):
    """契约文件缺失/不可解析等硬错误（区别于校验失败）。"""


def default_spec(root: Path) -> Path:
    return root / "contracts" / "openapi" / "lanlu.v1.json"


def default_fixtures(root: Path) -> Path:
    return root / "contracts" / "fixtures" / "v1"


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ContractError(f"JSON file not found: {path}") from exc
    except json.JSONDecodeError as exc:
        raise ContractError(f"invalid JSON: {path}: {exc}") from exc


def canonical_json_text(payload: Any) -> str:
    """稳定序列化：键排序 + 2 空格缩进 + 末尾换行 + 保留中文。"""
    return json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


def upgrade_spec_31(payload: Any) -> Any:
    """OpenAPI 3.0 → 3.1 后处理（issue #43 方案 B：不 fork ignite 生成器）。

    ignite 的 SwaggerGenerator 写死 ``"openapi": "3.0.0"``，这里在 canonical
    流水线里统一升级，使入库 artifact 为 3.1.0：

    - ``"openapi": "3.0.0"`` → ``"3.1.0"``；
    - ``{"type": "X", "nullable": true}`` → ``{"type": ["X", "null"]}``（3.1 的
      类型数组方言，JSON Schema 2020-12）；
    - 无 ``type`` 的 ``{"nullable": true}``（SCHEMA_NULL 语义：值为 null）
      → ``{"type": "null"}``；
    - ``nullable: false`` 直接删除（3.1 默认不可空）。

    其余键原样保留；递归处理 dict 与 list。
    """
    if isinstance(payload, dict):
        result = {key: upgrade_spec_31(value) for key, value in payload.items()}
        if result.get("openapi") == "3.0.0":
            result["openapi"] = "3.1.0"
        nullable = result.pop("nullable", None)
        if nullable is True:
            declared_type = result.get("type")
            if isinstance(declared_type, str):
                result["type"] = [declared_type, "null"]
            elif declared_type is None:
                # SCHEMA_NULL（{"nullable": true}）在 envelope 里语义就是 data=null
                result["type"] = "null"
        elif nullable is False:
            pass  # 已被 pop，无需保留
        return result
    if isinstance(payload, list):
        return [upgrade_spec_31(item) for item in payload]
    return payload


def write_contract(raw_path: Path, spec_path: Path, *, check: bool) -> tuple[int, dict]:
    """规范化 raw_path 的生成物（含 3.0→3.1 升级）并与 spec_path 比对/写入。"""
    generated = canonical_json_text(upgrade_spec_31(load_json(raw_path)))
    current = ""
    if spec_path.exists():
        current = spec_path.read_text(encoding="utf-8")
    if generated == current:
        return 0, {"status": "ok", "spec": str(spec_path), "changed": False}
    if check:
        diff = "".join(
            difflib.unified_diff(
                current.splitlines(keepends=True),
                generated.splitlines(keepends=True),
                fromfile=str(spec_path),
                tofile=f"{raw_path} (canonical)",
                n=3,
            )
        )
        return 1, {
            "status": "out_of_date",
            "spec": str(spec_path),
            "changed": True,
            "diff": diff,
            "hint": "run `python3 -m tools.xtask contract write --raw <raw> --spec <spec>` and commit the artifact",
        }
    spec_path.parent.mkdir(parents=True, exist_ok=True)
    spec_path.write_text(generated, encoding="utf-8")
    return 0, {"status": "written", "spec": str(spec_path), "changed": True}


def is_p0_path(path: str) -> bool:
    return path in P0_EXACT or any(path.startswith(prefix) for prefix in P0_PREFIXES)


def iter_operations(spec: dict) -> Iterator[tuple[str, str, dict]]:
    paths = spec.get("paths")
    if not isinstance(paths, dict):
        return
    for path in sorted(paths):
        item = paths[path]
        if not isinstance(item, dict):
            continue
        for method in HTTP_METHODS:
            operation = item.get(method)
            if isinstance(operation, dict):
                yield path, method, operation


def _pointer(path: str, method: str, *rest: str) -> str:
    return "/".join(["", "paths", path, method, *rest])


def _schema_of(container: dict | None) -> dict | None:
    if not isinstance(container, dict):
        return None
    schema = container.get("schema")
    return schema if isinstance(schema, dict) else None


def response_schema(operation: dict, status: str) -> dict | None:
    responses = operation.get("responses")
    if not isinstance(responses, dict):
        return None
    response = responses.get(status)
    if not isinstance(response, dict):
        return None
    content = response.get("content")
    if not isinstance(content, dict):
        return None
    for media in content.values():
        schema = _schema_of(media)
        if schema is not None:
            return schema
    return None


def request_schema(operation: dict) -> dict | None:
    return _schema_of(operation.get("requestBody"))


def _has_body_schema(operation: dict) -> bool:
    responses = operation.get("responses")
    if not isinstance(responses, dict):
        return False
    for status, response in responses.items():
        if not status.startswith("2") or not isinstance(response, dict):
            continue
        content = response.get("content")
        if not isinstance(content, dict):
            continue
        for media in content.values():
            schema = _schema_of(media)
            if schema:
                return True
    return False


def check_spec(spec: dict, fixtures_dir: Path | None = None) -> list[str]:
    """返回错误列表；空列表 = 通过。"""
    errors: list[str] = []

    if spec.get("openapi") not in ("3.0.0", "3.1.0"):
        errors.append(
            f"pointer=/openapi expected=3.0.0|3.1.0 actual={spec.get('openapi')!r}"
        )
    info = spec.get("info")
    if not isinstance(info, dict) or not str(info.get("version", "")).strip():
        errors.append("pointer=/info/version expected=non-empty actual=<missing>")
    paths = spec.get("paths")
    if not isinstance(paths, dict) or not paths:
        errors.append("pointer=/paths expected=non-empty object actual=<missing>")

    p0_count = 0
    for path, method, operation in iter_operations(spec):
        if not is_p0_path(path):
            continue
        p0_count += 1
        pointer = _pointer(path, method)
        if not str(operation.get("summary", "")).strip():
            errors.append(f"pointer={pointer}/summary expected=non-empty actual=<missing>")
        tags = operation.get("tags")
        if not isinstance(tags, list) or not tags:
            errors.append(f"pointer={pointer}/tags expected=non-empty array actual={tags!r}")
        responses = operation.get("responses")
        if not isinstance(responses, dict) or not responses:
            errors.append(f"pointer={pointer}/responses expected=non-empty object actual=<missing>")
            continue
        # HEAD 语义上无响应体：只要求 responses 存在。
        if method != "head" and not _has_body_schema(operation):
            errors.append(
                f"pointer={pointer}/responses expected=2xx content schema actual=<missing>"
            )

    if p0_count < MIN_P0_OPERATIONS:
        errors.append(
            f"pointer=/paths P0-count expected>={MIN_P0_OPERATIONS} actual={p0_count}"
        )

    if fixtures_dir is not None:
        errors.extend(check_fixtures(spec, fixtures_dir))
    return errors


# ===== fixture 校验（OpenAPI schema 的常用子集）=====


def _type_name(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "boolean"
    if isinstance(value, int):
        return "integer"
    if isinstance(value, float):
        return "number"
    if isinstance(value, str):
        return "string"
    if isinstance(value, list):
        return "array"
    if isinstance(value, dict):
        return "object"
    return type(value).__name__


def validate_value(
    schema: Any,
    value: Any,
    pointer: str,
    *,
    fixture: str,
    errors: list[str],
) -> None:
    if not isinstance(schema, dict):
        return
    if value is None and schema.get("nullable") is True:
        return
    declared_types = schema.get("type")
    if isinstance(declared_types, list) and value is None and "null" in declared_types:
        # 3.1 类型数组方言：["string", "null"]
        return
    if "allOf" in schema and isinstance(schema["allOf"], list):
        for index, part in enumerate(schema["allOf"]):
            validate_value(part, value, f"{pointer}/allOf/{index}", fixture=fixture, errors=errors)
    if "enum" in schema and isinstance(schema["enum"], list) and value not in schema["enum"]:
        errors.append(
            f"pointer={pointer} expected=enum{schema['enum']} actual={value!r} fixture={fixture}"
        )
        return
    expected = schema.get("type")
    if isinstance(expected, list):
        # 3.1 类型数组：任一非 null 类型命中即通过（null 已在上方提前返回）
        candidates = [t for t in expected if t != "null"]
        if not candidates:
            if value is not None:
                errors.append(
                    f"pointer={pointer} expected=null actual={_type_name(value)} fixture={fixture}"
                )
            return
        if _type_name(value) in candidates:
            expected = _type_name(value)
        else:
            errors.append(
                f"pointer={pointer} expected={'|'.join(expected)} actual={_type_name(value)} fixture={fixture}"
            )
            return
    if expected == "null":
        if value is not None:
            errors.append(
                f"pointer={pointer} expected=null actual={_type_name(value)} fixture={fixture}"
            )
        return
    if expected == "integer" and (not isinstance(value, int) or isinstance(value, bool)):
        errors.append(
            f"pointer={pointer} expected=integer actual={_type_name(value)} fixture={fixture}"
        )
        return
    if expected == "number" and (
        not isinstance(value, (int, float)) or isinstance(value, bool)
    ):
        errors.append(
            f"pointer={pointer} expected=number actual={_type_name(value)} fixture={fixture}"
        )
        return
    if expected in ("string", "boolean", "array", "object") and _type_name(value) != expected:
        errors.append(
            f"pointer={pointer} expected={expected} actual={_type_name(value)} fixture={fixture}"
        )
        return
    if expected == "object" and isinstance(value, dict):
        properties = schema.get("properties")
        if isinstance(properties, dict):
            for name in schema.get("required", []) or []:
                if name not in value:
                    errors.append(
                        f"pointer={pointer}/{name} expected=required actual=<missing> fixture={fixture}"
                    )
            for name, child in value.items():
                if name in properties:
                    validate_value(
                        properties[name], value[name], f"{pointer}/{name}", fixture=fixture, errors=errors
                    )
                elif schema.get("additionalProperties") is False:
                    errors.append(
                        f"pointer={pointer}/{name} expected=not-allowed actual=<present> fixture={fixture}"
                    )
    if expected == "array" and isinstance(value, list):
        items = schema.get("items")
        if isinstance(items, dict):
            for index, item in enumerate(value):
                validate_value(items, item, f"{pointer}/{index}", fixture=fixture, errors=errors)


def _media_schema(container: dict | None) -> dict | None:
    """requestBody/response 的 JSON media schema。"""
    if not isinstance(container, dict):
        return None
    content = container.get("content")
    if not isinstance(content, dict):
        return None
    media = content.get("application/json")
    if isinstance(media, dict):
        return _schema_of(media)
    for candidate in content.values():
        schema = _schema_of(candidate)
        if schema is not None:
            return schema
    return None


def check_fixtures(spec: dict, fixtures_dir: Path) -> list[str]:
    manifest_path = fixtures_dir / "manifest.json"
    if not manifest_path.is_file():
        return [f"pointer=/fixtures expected=manifest.json actual=<missing> fixture={manifest_path}"]
    try:
        manifest = load_json(manifest_path)
    except ContractError as exc:
        return [str(exc)]
    entries = manifest.get("fixtures")
    if not isinstance(entries, list) or not entries:
        return ["pointer=/fixtures expected=non-empty array actual=<missing>"]
    paths = spec.get("paths") if isinstance(spec.get("paths"), dict) else {}
    errors: list[str] = []
    for entry in entries:
        if not isinstance(entry, dict):
            errors.append(f"pointer=/fixtures expected=object actual={entry!r}")
            continue
        file_name = str(entry.get("file", ""))
        method = str(entry.get("method", "")).lower()
        path = str(entry.get("path", ""))
        kind = str(entry.get("kind", ""))
        fixture_path = fixtures_dir / file_name
        fixture_label = str(fixture_path)
        operation = paths.get(path, {}).get(method) if path in paths else None
        if not isinstance(operation, dict):
            errors.append(
                f"pointer=/paths/{path}/{method} expected=endpoint actual=<missing> fixture={fixture_label}"
            )
            continue
        if not fixture_path.is_file():
            errors.append(f"pointer=/fixtures expected=file actual=<missing> fixture={fixture_label}")
            continue
        try:
            payload = load_json(fixture_path)
        except ContractError as exc:
            errors.append(str(exc))
            continue
        if kind == "request":
            schema = _media_schema(operation.get("requestBody"))
            pointer = f"/paths/{path}/{method}/requestBody/content/application~1json/schema"
        elif kind == "response":
            status = str(entry.get("status", 200))
            responses = operation.get("responses")
            response = responses.get(status) if isinstance(responses, dict) else None
            schema = _media_schema(response)
            pointer = f"/paths/{path}/{method}/responses/{status}/content/application~1json/schema"
        else:
            errors.append(f"pointer=/fixtures kind expected=request|response actual={kind!r} fixture={fixture_label}")
            continue
        if schema is None:
            errors.append(
                f"pointer={pointer} expected=schema actual=<missing> fixture={fixture_label}"
            )
            continue
        validate_value(schema, payload, pointer, fixture=fixture_label, errors=errors)
    return errors


# ===== breaking：v1 只追加 =====


def _compare_schema(base: Any, head: Any, pointer: str, errors: list[str]) -> None:
    if not isinstance(base, dict):
        return
    if not isinstance(head, dict):
        errors.append(f"pointer={pointer} expected=schema actual=<removed>")
        return
    base_type = base.get("type")
    head_type = head.get("type")
    if base_type is not None and head_type is not None and base_type != head_type:
        errors.append(f"pointer={pointer}/type expected={base_type} actual={head_type}")
        return
    base_format = base.get("format")
    head_format = head.get("format")
    if base_format is not None and head_format != base_format:
        errors.append(f"pointer={pointer}/format expected={base_format} actual={head_format!r}")
    if base.get("nullable") is True and head.get("nullable") is not True:
        errors.append(f"pointer={pointer}/nullable expected=true actual=false")
    base_enum = base.get("enum")
    head_enum = head.get("enum")
    if isinstance(base_enum, list) and isinstance(head_enum, list):
        removed = [item for item in base_enum if item not in head_enum]
        if removed:
            errors.append(f"pointer={pointer}/enum expected=superset actual=missing {removed!r}")
    base_props = base.get("properties")
    head_props = head.get("properties")
    if isinstance(base_props, dict):
        if not isinstance(head_props, dict):
            if base_props:
                errors.append(f"pointer={pointer}/properties expected=present actual=<removed>")
        else:
            for name, child in base_props.items():
                if name not in head_props:
                    errors.append(f"pointer={pointer}/properties/{name} expected=present actual=<removed>")
                else:
                    _compare_schema(child, head_props[name], f"{pointer}/properties/{name}", errors)
            base_required = set(base.get("required", []) or [])
            head_required = set(head.get("required", []) or [])
            # v1 允许把 required 放宽为 optional；任何新增 required（含新字段）都是
            # breaking —— 老客户端不会发送新必填字段。
            for name in sorted(head_required - base_required):
                errors.append(
                    f"pointer={pointer}/required/{name} expected=existing-optional actual=<newly required>"
                )
    base_items = base.get("items")
    if isinstance(base_items, dict):
        if not isinstance(head.get("items"), dict):
            errors.append(f"pointer={pointer}/items expected=present actual=<removed>")
        else:
            _compare_schema(base_items, head["items"], f"{pointer}/items", errors)


def _compare_parameters(base_op: dict, head_op: dict, pointer: str, errors: list[str]) -> None:
    def index(operation: dict) -> dict[tuple[str, str], dict]:
        result: dict[tuple[str, str], dict] = {}
        parameters = operation.get("parameters")
        if isinstance(parameters, list):
            for parameter in parameters:
                if isinstance(parameter, dict):
                    key = (str(parameter.get("name", "")), str(parameter.get("in", "")))
                    result[key] = parameter
        return result

    base_params = index(base_op)
    head_params = index(head_op)
    for key, base_param in base_params.items():
        label = f"{key[1]}:{key[0]}"
        head_param = head_params.get(key)
        if head_param is None:
            errors.append(f"pointer={pointer}/parameters/{label} expected=present actual=<removed>")
            continue
        if not base_param.get("required", False) and head_param.get("required", False):
            errors.append(f"pointer={pointer}/parameters/{label}/required expected=false actual=true")
        base_schema = base_param.get("schema") if isinstance(base_param.get("schema"), dict) else {}
        head_schema = head_param.get("schema") if isinstance(head_param.get("schema"), dict) else {}
        base_type = base_schema.get("type")
        head_type = head_schema.get("type")
        if base_type is not None and head_type is not None and base_type != head_type:
            errors.append(f"pointer={pointer}/parameters/{label}/schema/type expected={base_type} actual={head_type}")
    for key, head_param in head_params.items():
        if key not in base_params and head_param.get("required", False):
            errors.append(
                f"pointer={pointer}/parameters/{key[1]}:{key[0]} expected=optional-or-absent actual=<newly required>"
            )


def _compare_request_body(base_op: dict, head_op: dict, pointer: str, errors: list[str]) -> None:
    base_body = base_op.get("requestBody")
    head_body = head_op.get("requestBody")
    if isinstance(base_body, dict):
        if not isinstance(head_body, dict):
            errors.append(f"pointer={pointer}/requestBody expected=present actual=<removed>")
            return
        if not base_body.get("required", False) and head_body.get("required", False):
            errors.append(f"pointer={pointer}/requestBody/required expected=false actual=true")
        _compare_schema(
            _media_schema(base_body),
            _media_schema(head_body),
            f"{pointer}/requestBody/content/application~1json/schema",
            errors,
        )
    elif isinstance(head_body, dict) and head_body.get("required", False):
        errors.append(f"pointer={pointer}/requestBody expected=absent actual=<newly required>")


def breaking_changes(base: dict, head: dict) -> list[str]:
    errors: list[str] = []
    base_paths = base.get("paths") if isinstance(base.get("paths"), dict) else {}
    head_paths = head.get("paths") if isinstance(head.get("paths"), dict) else {}
    for path, base_item in sorted(base_paths.items()):
        if not isinstance(base_item, dict):
            continue
        head_item = head_paths.get(path)
        if not isinstance(head_item, dict):
            errors.append(f"pointer=/paths/{path} expected=present actual=<removed>")
            continue
        for method in HTTP_METHODS:
            base_op = base_item.get(method)
            if not isinstance(base_op, dict):
                continue
            head_op = head_item.get(method)
            if not isinstance(head_op, dict):
                errors.append(f"pointer=/paths/{path}/{method} expected=present actual=<removed>")
                continue
            base_responses = base_op.get("responses")
            head_responses = head_op.get("responses")
            if isinstance(base_responses, dict):
                if not isinstance(head_responses, dict):
                    errors.append(f"pointer=/paths/{path}/{method}/responses expected=present actual=<removed>")
                else:
                    for status in base_responses:
                        if status not in head_responses:
                            errors.append(
                                f"pointer=/paths/{path}/{method}/responses/{status} expected=present actual=<removed>"
                            )
                            continue
                        base_schema = _media_schema(base_responses[status])
                        head_schema = _media_schema(head_responses[status])
                        if base_schema is not None:
                            _compare_schema(
                                base_schema,
                                head_schema,
                                f"/paths/{path}/{method}/responses/{status}/content/application~1json/schema",
                                errors,
                            )
            _compare_parameters(base_op, head_op, f"/paths/{path}/{method}", errors)
            _compare_request_body(base_op, head_op, f"/paths/{path}/{method}", errors)
    return errors


def run_oasdiff(binary: str, base_path: Path, head_path: Path) -> tuple[int, str]:
    result = subprocess.run(
        [binary, "breaking", "--fail-on", "ERR", "--format", "json", str(base_path), str(head_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    return result.returncode, result.stdout + result.stderr


def try_oasdiff(binary: str, base_path: Path, head_path: Path) -> tuple[int | None, str]:
    """oasdiff 不可执行时返回 (None, reason)，由调用方降级到内置检查。"""
    try:
        return run_oasdiff(binary, base_path, head_path)
    except OSError as exc:
        return None, f"oasdiff unavailable ({exc}); falling back to builtin v1 checker"


def git_show(root: Path, ref: str, path: str) -> str | None:
    result = subprocess.run(
        ["git", "show", f"{ref}:{path}"],
        cwd=root,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        return None
    return result.stdout


def write_json_for_breaking(root: Path, payload: str, target: Path) -> Path:
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(payload, encoding="utf-8")
    return target


def _p0_count(spec: dict) -> int:
    return sum(1 for path, _method, _operation in iter_operations(spec) if is_p0_path(path))


def _fixture_count(fixtures_dir: Path) -> int:
    manifest_path = fixtures_dir / "manifest.json"
    if not manifest_path.is_file():
        return 0
    try:
        manifest = load_json(manifest_path)
    except ContractError:
        return 0
    entries = manifest.get("fixtures") if isinstance(manifest, dict) else None
    return len(entries) if isinstance(entries, list) else 0


def contract_check(
    root: Path,
    *,
    spec_path: Path | None = None,
    fixtures_dir: Path | None = None,
    base_ref: str | None = None,
    oasdiff: str | None = None,
) -> tuple[int, dict]:
    spec_path = spec_path or default_spec(root)
    fixtures_dir = fixtures_dir or default_fixtures(root)
    spec = load_json(spec_path)
    errors = check_spec(spec, fixtures_dir)
    payload: dict[str, Any] = {
        "version": 1,
        "spec": str(spec_path),
        "p0_operations": _p0_count(spec),
        "fixtures": _fixture_count(fixtures_dir),
        "errors": errors,
        "warnings": [],
        "breaking": {"checked": False},
    }
    if base_ref:
        relative = str(spec_path.relative_to(root)) if spec_path.is_relative_to(root) else str(spec_path)
        previous_text = git_show(root, base_ref, relative)
        if previous_text is None:
            payload["warnings"].append(
                f"base spec absent at {base_ref}:{relative} (first introduction) — breaking check skipped"
            )
        else:
            try:
                previous = json.loads(previous_text)
            except json.JSONDecodeError as exc:
                payload["warnings"].append(f"base spec unparsable ({exc}) — breaking check skipped")
            else:
                oasdiff_usable = False
                if oasdiff:
                    # 与内置路径同理：base 归一到 3.1 形态，避免跨版本误报
                    normalized_base = canonical_json_text(upgrade_spec_31(previous))
                    base_file = write_json_for_breaking(root, normalized_base, root / "target" / "contract" / "base.json")
                    code, report = try_oasdiff(oasdiff, base_file, spec_path)
                    if code is None:
                        payload["warnings"].append(report)
                    else:
                        oasdiff_usable = True
                        payload["breaking"] = {
                            "checked": True,
                            "tool": "oasdiff",
                            "ok": code == 0,
                            "report": report,
                        }
                        if code != 0:
                            payload["errors"].append(f"oasdiff breaking failed (exit {code})")
                if not oasdiff_usable:
                    # 3.0→3.1 迁移（issue #43）：base 可能仍是 3.0 形态（nullable 字段），
                    # 两侧统一升级到 3.1 类型数组方言后再比较，避免形态差异误报 breaking
                    breaking = breaking_changes(
                        upgrade_spec_31(previous), upgrade_spec_31(spec)
                    )
                    payload["breaking"] = {
                        "checked": True,
                        "tool": "builtin-v1-append-only",
                        "ok": not breaking,
                        "changes": breaking,
                    }
                    payload["errors"].extend(breaking)
    payload["status"] = "ok" if not payload["errors"] else "failed"
    return (0 if not payload["errors"] else 1), payload


def contract_breaking(
    root: Path,
    *,
    base_path: Path,
    head_path: Path,
    oasdiff: str | None = None,
) -> tuple[int, dict]:
    base = upgrade_spec_31(load_json(base_path))
    head = upgrade_spec_31(load_json(head_path))
    if oasdiff:
        code, report = try_oasdiff(oasdiff, base_path, head_path)
        if code is not None:
            return code, {
                "version": 1,
                "tool": "oasdiff",
                "status": "ok" if code == 0 else "breaking",
                "report": report,
            }
        fallback_warning = report
    else:
        fallback_warning = None
    changes = breaking_changes(base, head)
    payload = {
        "version": 1,
        "tool": "builtin-v1-append-only",
        "base": str(base_path),
        "head": str(head_path),
        "status": "ok" if not changes else "breaking",
        "changes": changes,
    }
    if fallback_warning:
        payload["warning"] = fallback_warning
    return (0 if not changes else 1), payload
