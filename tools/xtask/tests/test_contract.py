"""xtask contract 模块的纯逻辑单元测试（issue #24）。

不依赖仓颉工具链；覆盖规范化、P0 覆盖、schema 校验、fixture 与 breaking 规则。
运行：python3 -m unittest discover -s tools/xtask/tests -t .
"""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from tools.xtask import contract as c


def make_spec(operations: list[tuple[str, str, dict]]) -> dict:
    paths: dict[str, dict] = {}
    for path, method, operation in operations:
        paths.setdefault(path, {})[method] = operation
    return {"openapi": "3.0.0", "info": {"title": "t", "version": "1.0.0"}, "paths": paths}


def make_operation(
    *,
    summary: str = "summary",
    tags: list[str] | None = None,
    schema: dict | None = None,
    status: str = "200",
) -> dict:
    response: dict = {"description": "ok"}
    if schema is not None:
        response["content"] = {"application/json": {"schema": schema}}
    return {
        "summary": summary,
        "tags": ["p0"] if tags is None else tags,
        "responses": {status: response},
    }


def p0_operations(count: int = c.MIN_P0_OPERATIONS) -> list[tuple[str, str, dict]]:
    return [
        (f"/api/auth/item{i}", "get", make_operation(schema={"type": "object"}))
        for i in range(count)
    ]


class CanonicalJsonTests(unittest.TestCase):
    def test_sorts_keys_and_adds_newline(self) -> None:
        text = c.canonical_json_text({"b": 1, "a": {"d": 2, "c": 3}})
        self.assertTrue(text.endswith("\n"))
        self.assertLess(text.index('"a"'), text.index('"b"'))
        self.assertLess(text.index('"c"'), text.index('"d"'))
        self.assertEqual(json.loads(text), {"a": {"c": 3, "d": 2}, "b": 1})

    def test_keeps_unicode_readable(self) -> None:
        self.assertIn("成功", c.canonical_json_text({"description": "成功"}))


class WriteContractTests(unittest.TestCase):
    def test_writes_canonical_artifact_then_checks_clean(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw = root / "raw.json"
            raw.write_text('{"paths": {}, "openapi": "3.0.0", "info": {"version": "1"}}', encoding="utf-8")
            spec = root / "spec.json"
            code, payload = c.write_contract(raw, spec, check=False)
            self.assertEqual(code, 0)
            self.assertTrue(spec.is_file())
            # issue #43：写入时统一升级到 3.1.0（raw 是 3.0.0）
            self.assertEqual(
                spec.read_text(encoding="utf-8"),
                c.canonical_json_text(c.upgrade_spec_31(c.load_json(raw))),
            )
            code, payload = c.write_contract(raw, spec, check=True)
            self.assertEqual(code, 0)
            self.assertFalse(payload["changed"])

    def test_check_reports_out_of_date(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw = root / "raw.json"
            raw.write_text('{"b": 2, "a": 1}', encoding="utf-8")
            spec = root / "spec.json"
            spec.write_text('{"a": 1, "b": 3}\n', encoding="utf-8")
            code, payload = c.write_contract(raw, spec, check=True)
            self.assertEqual(code, 1)
            self.assertEqual(payload["status"], "out_of_date")
            self.assertIn("diff", payload)
            self.assertIn("contract write", payload["hint"])


class SpecCheckTests(unittest.TestCase):
    def test_minimal_p0_spec_passes(self) -> None:
        errors = c.check_spec(make_spec(p0_operations()))
        self.assertEqual(errors, [])

    def test_p0_count_below_minimum_fails(self) -> None:
        errors = c.check_spec(make_spec(p0_operations(c.MIN_P0_OPERATIONS - 1)))
        self.assertTrue(any("P0-count" in error for error in errors))

    def test_missing_summary_tags_and_schema_fail(self) -> None:
        operation = {
            "summary": "",
            "tags": [],
            "responses": {"200": {"description": "OK"}},
        }
        errors = c.check_spec(make_spec([("/api/auth/x", "get", operation)]))
        joined = "\n".join(errors)
        self.assertIn("/summary", joined)
        self.assertIn("/tags", joined)
        self.assertIn("2xx content schema", joined)

    def test_head_without_content_schema_is_allowed(self) -> None:
        operation = {"summary": "probe", "tags": ["p0"], "responses": {"200": {"description": "no body"}}}
        errors = c.check_spec(
            make_spec(p0_operations(c.MIN_P0_OPERATIONS - 1) + [("/api/auth/head", "head", operation)])
        )
        self.assertEqual(errors, [])

    def test_non_p0_operations_do_not_need_schema(self) -> None:
        spec = make_spec(p0_operations() + [("/api/info", "get", {"responses": {"200": {"description": "OK"}}})])
        self.assertEqual(c.check_spec(spec), [])


class ValidateValueTests(unittest.TestCase):
    def check(self, schema: dict, value: object) -> list[str]:
        errors: list[str] = []
        c.validate_value(schema, value, "/x", fixture="f.json", errors=errors)
        return errors

    def test_type_mismatch_has_pointer_and_fixture(self) -> None:
        errors = self.check({"type": "string"}, 1)
        self.assertIn("pointer=/x", errors[0])
        self.assertIn("expected=string", errors[0])
        self.assertIn("actual=integer", errors[0])
        self.assertIn("fixture=f.json", errors[0])

    def test_required_and_additional_properties(self) -> None:
        schema = {
            "type": "object",
            "required": ["id"],
            "properties": {"id": {"type": "integer"}},
            "additionalProperties": False,
        }
        self.assertTrue(any("required" in error for error in self.check(schema, {"extra": 1})))
        self.assertTrue(any("not-allowed" in error for error in self.check(schema, {"id": 1, "extra": 1})))
        self.assertEqual(self.check(schema, {"id": 1}), [])

    def test_nullable_and_enum(self) -> None:
        self.assertEqual(self.check({"type": "string", "nullable": True}, None), [])
        self.assertTrue(self.check({"type": "string", "enum": ["a"]}, "b"))

    def test_array_items(self) -> None:
        errors = self.check({"type": "array", "items": {"type": "integer"}}, [1, "x"])
        self.assertEqual(len(errors), 1)
        self.assertIn("/x/1", errors[0])


class FixtureTests(unittest.TestCase):
    def _write_manifest(self, root: Path, entry: dict) -> Path:
        fixtures = root / "fixtures"
        fixtures.mkdir()
        (fixtures / "manifest.json").write_text(json.dumps({"version": "v1", "fixtures": [entry]}), encoding="utf-8")
        return fixtures

    def test_request_fixture_validates_against_schema(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixtures = self._write_manifest(
                root,
                {"file": "login.request.json", "method": "POST", "path": "/api/auth/login", "kind": "request"},
            )
            (fixtures / "login.request.json").write_text('{"username": "a"}', encoding="utf-8")
            operation = {
                "summary": "login",
                "tags": ["auth"],
                "requestBody": {
                    "content": {
                        "application/json": {
                            "schema": {
                                "type": "object",
                                "required": ["username"],
                                "properties": {"username": {"type": "string"}},
                            }
                        }
                    }
                },
                "responses": {"200": {"description": "ok", "content": {"application/json": {"schema": {"type": "object"}}}}},
            }
            spec = make_spec([("/api/auth/login", "post", operation)])
            self.assertEqual(c.check_fixtures(spec, fixtures), [])

    def test_missing_endpoint_or_file_is_reported(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixtures = self._write_manifest(
                root,
                {"file": "missing.json", "method": "GET", "path": "/api/nope", "kind": "response", "status": 200},
            )
            errors = c.check_fixtures(make_spec([]), fixtures)
            joined = "\n".join(errors)
            self.assertIn("/api/nope", joined)
            self.assertIn("missing.json", joined)


class BreakingTests(unittest.TestCase):
    def base_spec(self) -> dict:
        schema = {
            "type": "object",
            "required": ["id"],
            "properties": {
                "id": {"type": "string"},
                "title": {"type": "string"},
                "tags": {"type": "array", "items": {"type": "string"}},
            },
        }
        return make_spec([("/api/auth/x", "get", make_operation(schema=schema))])

    def test_identical_specs_are_not_breaking(self) -> None:
        self.assertEqual(c.breaking_changes(self.base_spec(), self.base_spec()), [])

    def test_adding_path_field_and_optional_property_is_allowed(self) -> None:
        head = self.base_spec()
        head["paths"]["/api/auth/y"] = {"get": make_operation(schema={"type": "object"})}
        schema = head["paths"]["/api/auth/x"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]
        schema["properties"]["newField"] = {"type": "integer"}
        schema["required"] = ["id"]
        self.assertEqual(c.breaking_changes(self.base_spec(), head), [])

    def test_removed_path_method_response_property_and_type_change_are_breaking(self) -> None:
        base = self.base_spec()
        head = self.base_spec()
        del head["paths"]["/api/auth/x"]["get"]["responses"]["200"]
        head["paths"]["/api/auth/x"]["get"]["responses"]["201"] = {"description": "added"}
        schema = head["paths"]["/api/auth/x"]["get"]["responses"]["201"]
        self.assertTrue(any("responses/200" in error for error in c.breaking_changes(base, head)))

        head = self.base_spec()
        schema = head["paths"]["/api/auth/x"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]
        schema["properties"]["id"] = {"type": "integer"}
        self.assertTrue(any("type" in error for error in c.breaking_changes(base, head)))

        head = self.base_spec()
        schema = head["paths"]["/api/auth/x"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]
        del schema["properties"]["title"]
        self.assertTrue(any("title" in error for error in c.breaking_changes(base, head)))

        head = self.base_spec()
        del head["paths"]["/api/auth/x"]
        self.assertTrue(any("/api/auth/x" in error for error in c.breaking_changes(base, head)))

    def test_new_required_field_is_breaking(self) -> None:
        head = self.base_spec()
        schema = head["paths"]["/api/auth/x"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]
        schema["required"] = ["id", "title"]
        errors = c.breaking_changes(self.base_spec(), head)
        self.assertTrue(any("newly required" in error for error in errors), errors)

        # 新增字段同时标记 required 同样是 breaking。
        head = self.base_spec()
        schema = head["paths"]["/api/auth/x"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]
        schema["properties"]["fresh"] = {"type": "string"}
        schema["required"] = ["id", "fresh"]
        errors = c.breaking_changes(self.base_spec(), head)
        self.assertTrue(any("fresh" in error and "newly required" in error for error in errors), errors)

    def test_parameter_removal_or_tightening_is_breaking(self) -> None:
        base = make_spec(
            [
                (
                    "/api/auth/x",
                    "get",
                    {
                        "summary": "s",
                        "tags": ["t"],
                        "parameters": [
                            {"name": "page", "in": "query", "required": False, "schema": {"type": "integer"}},
                        ],
                        "responses": {"200": {"description": "ok"}},
                    },
                )
            ]
        )
        head = json.loads(json.dumps(base))
        del head["paths"]["/api/auth/x"]["get"]["parameters"][0]
        self.assertTrue(any("parameters/query:page" in error for error in c.breaking_changes(base, head)))

        head = json.loads(json.dumps(base))
        head["paths"]["/api/auth/x"]["get"]["parameters"][0]["required"] = True
        self.assertTrue(any("required" in error for error in c.breaking_changes(base, head)))

        head = json.loads(json.dumps(base))
        head["paths"]["/api/auth/x"]["get"]["parameters"].append(
            {"name": "token", "in": "query", "required": True, "schema": {"type": "string"}}
        )
        self.assertTrue(any("newly required" in error for error in c.breaking_changes(base, head)))

    def test_new_required_request_body_is_breaking(self) -> None:
        base = make_spec([("/api/auth/x", "post", make_operation(schema={"type": "object"}))])
        head = json.loads(json.dumps(base))
        head["paths"]["/api/auth/x"]["post"]["requestBody"] = {
            "required": True,
            "content": {"application/json": {"schema": {"type": "object"}}},
        }
        self.assertTrue(any("newly required" in error for error in c.breaking_changes(base, head)))

    def test_format_and_nullable_tightening_are_breaking(self) -> None:
        base = make_spec(
            [("/api/auth/x", "get", make_operation(schema={"type": "integer", "format": "int64"}))]
        )
        head = make_spec(
            [("/api/auth/x", "get", make_operation(schema={"type": "integer", "format": "int32"}))]
        )
        self.assertTrue(any("/format" in error for error in c.breaking_changes(base, head)))

        base = make_spec(
            [("/api/auth/x", "get", make_operation(schema={"type": "string", "nullable": True}))]
        )
        head = make_spec([("/api/auth/x", "get", make_operation(schema={"type": "string"}))])
        self.assertTrue(any("/nullable" in error for error in c.breaking_changes(base, head)))

    def test_missing_oasdiff_falls_back_to_builtin(self) -> None:
        code, report = c.try_oasdiff("/nonexistent/oasdiff", Path("a.json"), Path("b.json"))
        self.assertIsNone(code)
        self.assertIn("falling back", report)

    def test_removed_enum_value_is_breaking(self) -> None:
        base = make_spec(
            [("/api/auth/x", "get", make_operation(schema={"type": "string", "enum": ["a", "b"]}))]
        )
        head = make_spec(
            [("/api/auth/x", "get", make_operation(schema={"type": "string", "enum": ["a"]}))]
        )
        self.assertTrue(any("enum" in error for error in c.breaking_changes(base, head)))


class AffectedClosureTests(unittest.TestCase):
    def test_contracts_change_triggers_server_desktop_xtask(self) -> None:
        from tools.xtask.affected import affected
        from tools.xtask.graph import build_graph

        root = Path(__file__).resolve().parents[3]
        graph = build_graph(root)
        selected = {target.id for target in affected(graph, ["contracts/openapi/lanlu.v1.json"])}
        self.assertTrue({"lanlu", "lanlu_client_next", "xtask"} <= selected, selected)


if __name__ == "__main__":
    unittest.main()


class UpgradeSpec31Tests(unittest.TestCase):
    """issue #43：OpenAPI 3.0 → 3.1 后处理（方案 B，不 fork ignite）。"""

    def test_version_bumped(self) -> None:
        self.assertEqual(c.upgrade_spec_31({"openapi": "3.0.0"})["openapi"], "3.1.0")

    def test_nullable_with_type_becomes_type_array(self) -> None:
        schema = {"type": "string", "nullable": True}
        self.assertEqual(c.upgrade_spec_31(schema), {"type": ["string", "null"]})

    def test_nullable_without_type_becomes_null_type(self) -> None:
        # SCHEMA_NULL（envelope data=null）语义
        self.assertEqual(c.upgrade_spec_31({"nullable": True}), {"type": "null"})

    def test_nullable_false_is_dropped(self) -> None:
        self.assertEqual(
            c.upgrade_spec_31({"type": "string", "nullable": False}), {"type": "string"}
        )

    def test_recurses_into_nested_structures(self) -> None:
        spec = {
            "openapi": "3.0.0",
            "paths": {
                "/x": {
                    "get": {
                        "responses": {
                            "200": {
                                "content": {
                                    "application/json": {
                                        "schema": {
                                            "type": "object",
                                            "properties": {
                                                "createdAt": {
                                                    "type": "string",
                                                    "nullable": True,
                                                }
                                            },
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            },
        }
        upgraded = c.upgrade_spec_31(spec)
        prop = upgraded["paths"]["/x"]["get"]["responses"]["200"]["content"][
            "application/json"
        ]["schema"]["properties"]["createdAt"]
        self.assertEqual(prop, {"type": ["string", "null"]})
        self.assertEqual(upgraded["openapi"], "3.1.0")

    def test_validate_accepts_type_array_null(self) -> None:
        errors: list[str] = []
        c.validate_value(
            {"type": ["string", "null"]}, None, "/p", fixture="f", errors=errors
        )
        c.validate_value(
            {"type": ["string", "null"]}, "abc", "/p", fixture="f", errors=errors
        )
        self.assertEqual(errors, [])

    def test_validate_null_type_rejects_non_null(self) -> None:
        errors: list[str] = []
        c.validate_value({"type": "null"}, "x", "/p", fixture="f", errors=errors)
        self.assertEqual(len(errors), 1)

    def test_write_contract_upgrades_raw_to_31(self) -> None:
        import tempfile
        from pathlib import Path

        with tempfile.TemporaryDirectory() as tmp:
            raw = Path(tmp) / "raw.json"
            spec = Path(tmp) / "spec.json"
            raw.write_text(
                '{"openapi":"3.0.0","paths":{}}',
                encoding="utf-8",
            )
            code, payload = c.write_contract(raw, spec, check=False)
            self.assertEqual(code, 0)
            on_disk = json.loads(spec.read_text(encoding="utf-8"))
            self.assertEqual(on_disk["openapi"], "3.1.0")
