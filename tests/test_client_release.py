"""Gitea Android 按分支发布（issue #22）的回归测试。

两部分：
1. 静态断言 `.gitea/workflows/client.yml` 与 `apps/mobile/android/app/build.gradle`
   的关键契约（通道门控、schedule 走 nightly、版本单一事实源、发布不得吞错）；
2. 用 stdlib mock Forgejo API 服务器功能测试 `scripts/gitea-release-publish.py`
   的发布状态机（判重、原地更新、404 与其他错误的区分）。

运行：python3 -m unittest tests.test_client_release -v
不依赖 Node/Gradle/Cangjie/外网，可在沙箱与 CI 直接运行。
"""

import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".gitea" / "workflows" / "client.yml"
GRADLE = ROOT / "apps" / "mobile" / "android" / "app" / "build.gradle"
SCRIPT = ROOT / "scripts" / "gitea-release-publish.py"

MAX_VERSION_CODE = 2**31 - 1  # Android versionCode 上限


def extract_workflow_step(workflow: pathlib.Path, step_name: str) -> str:
    """从 workflow 文本提取指定 step 的 ``run: |`` 块并去缩进为可执行 bash。

    好处是测试对象就是 workflow 里真实运行的那段脚本，不会因复制粘贴漂移。
    """
    text = workflow.read_text(encoding="utf-8")
    start = text.index(f"- name: {step_name}")
    end = text.index("\n      - name:", start)
    block = text[start:end]
    run = block.split("run: |", 1)[1]
    lines = [line[10:] if line.startswith(" " * 10) else line for line in run.splitlines()]
    return "\n".join(lines).strip() + "\n"


class ClientWorkflowTests(unittest.TestCase):
    """静态契约：workflow 与 build.gradle 必须满足 issue #22 的分支发布语义。"""

    def setUp(self):
        self.assertTrue(WORKFLOW.is_file(), f"缺少 {WORKFLOW}")
        self.text = WORKFLOW.read_text(encoding="utf-8")

    def test_android_release_runs_on_schedule_dispatch_and_branch_pushes(self):
        # android-release job 必须在 schedule / dispatch / nightly push / main push 运行
        job_if = self.text.split("android-release:", 1)[1]
        for predicate in (
            "github.event_name == 'schedule'",
            "github.event_name == 'workflow_dispatch'",
            "github.ref == 'refs/heads/nightly'",
            "github.ref == 'refs/heads/main'",
        ):
            self.assertIn(predicate, job_if, f"android-release if 缺少 {predicate}")

    def test_schedule_must_build_from_nightly(self):
        self.assertIn("origin/nightly", self.text, "schedule 必须显式切到 nightly")
        self.assertIn("git rev-parse HEAD", self.text, "发布 sha 必须来自实际 checkout 的 HEAD")

    def test_dispatch_publish_input_defaults_true(self):
        self.assertIn("publish:", self.text)
        self.assertIn("default: true", self.text, "publish 输入必须默认 true")
        self.assertIn("DISPATCH_PUBLISH", self.text, "publish=false 必须被解析并门控发布步骤")

    def test_version_channel_names_derive_from_package_json(self):
        self.assertIn("apps/mobile/package.json", self.text)
        self.assertIn('"v$version"', self.text, "版本通道 tag 必须是 v<version>")
        self.assertIn("lanlu-client-$version.apk", self.text, "版本 asset 必须按版本命名")

    def test_publish_failures_must_be_fatal(self):
        self.assertIn("gitea-release-publish.py", self.text, "发布必须走可测试的脚本")
        publish_block = self.text.split("Publish release", 1)[-1].split("- name:", 1)[0]
        self.assertNotIn("|| true", publish_block, "发布步骤不得用 || true 吞错")

    def test_version_code_yymmddnn_monotonic_within_day(self):
        self.assertIn("* 100", self.text, "versionCode 必须是 yymmddnn 8 位格式")
        self.assertIn("10#$(date -u +%H)", self.text, "日内 nn 必须随时间推进")
        self.assertIn("10#$(date -u +%M)", self.text)
        # 采样验证公式：同日内越晚构建 versionCode 越大，且都在 int32 内
        codes = []
        for hm in ("00:00", "08:07", "14:35", "23:59"):
            h, m = (int(x) for x in hm.split(":"))
            codes.append(261129 * 100 + h * 4 + m // 15)
        self.assertEqual(codes, sorted(codes), "同日 versionCode 必须单调不减")
        self.assertLess(codes[-1], MAX_VERSION_CODE)


class BuildGradleTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(GRADLE.is_file(), f"缺少 {GRADLE}")
        self.text = GRADLE.read_text(encoding="utf-8")

    def test_version_name_comes_from_package_json(self):
        self.assertIn("package.json", self.text, "versionName 必须读 package.json")
        self.assertNotIn('versionName "1.0"', self.text, "不得保留硬编码 versionName")
        self.assertIn("JsonSlurper", self.text)

    def test_version_code_still_from_version_code_txt(self):
        self.assertIn("version-code.txt", self.text)


class FakeForgejoHandler(BaseHTTPRequestHandler):
    server_version = "FakeForgejo/1"

    def log_message(self, *args):  # 静默测试输出
        pass

    def do_GET(self):
        st, path, _ = self._route()
        tag = path.rsplit("/", 1)[-1]
        # 模拟"GET 先 404、随后又能查到"的并发竞态（B7）
        if tag in st.get_404_once:
            st.get_404_once.discard(tag)
            return self._json(404, {"message": "release not found"})
        # 模拟服务器错误（B5）
        if getattr(st, "fail_get_status", None):
            return self._json(st.fail_get_status, {"message": "get boom"})
        rel = st.releases.get(tag)
        if rel is None:
            return self._json(404, {"message": "release not found"})
        return self._json(200, rel)

    def do_POST(self):
        st, path, query = self._route()
        body = self._body()
        if path.endswith("/releases"):
            payload = json.loads(body)
            if payload["tag_name"] in st.releases:
                return self._json(409, {"message": "tag already exists"})
            return self._json(201, st.create_release(payload))
        if path.endswith("/assets"):
            if st.fail_uploads > 0:
                st.fail_uploads -= 1
                return self._json(500, {"message": "upload boom"})
            rid = int(path.rstrip("/").split("/")[-2])
            name = unquote(query.get("name", [""])[0])
            data = extract_multipart_file(body, self.headers.get("Content-Type", ""))
            return self._json(201, st.add_asset(rid, name, data))
        return self._json(404, {"message": "not found"})

    def do_PATCH(self):
        st, path, _ = self._route()
        rid = int(path.rstrip("/").split("/")[-1])
        payload = json.loads(self._body())
        return self._json(200, st.patch_release(rid, payload))

    def do_DELETE(self):
        st, path, _ = self._route()
        # path 以 / 开头，split 后首元素是空串：.../releases/<id>/assets/<aid>
        # 的 release id 落在 parts[-3]，asset id 在 parts[-1]。
        parts = path.rstrip("/").split("/")
        if len(parts) >= 3 and parts[-2] == "assets":
            st.delete_asset(int(parts[-3]), int(parts[-1]))
            # 204 响应按 HTTP 规范不得携带 body
            self.send_response(204)
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            self._json(404, {"message": "not found"})

    def _route(self):
        parsed = urlparse(self.path)
        st = self.server.state
        st.calls.append((self.command, parsed.path, parse_qs(parsed.query)))
        return st, parsed.path, parse_qs(parsed.query)

    def _body(self):
        length = int(self.headers.get("Content-Length", 0))
        return self.rfile.read(length)

    def _json(self, code, payload):
        data = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def extract_multipart_file(body: bytes, content_type: str) -> bytes:
    """从 multipart/form-data 请求体中提取第一个带 filename 的 part。"""
    boundary = content_type.split("boundary=", 1)[1].strip().strip('"')
    for part in body.split(b"--" + boundary.encode()):
        if b"filename=" not in part:
            continue
        _, _, data = part.partition(b"\r\n\r\n")
        return data.rsplit(b"\r\n", 1)[0]
    return b""


class FakeForgejoServer:
    """进程内 Forgejo Releases API 的最小实现 + 调用记录。"""

    def __init__(self):
        self.releases = {}  # tag -> release dict（含 assets）
        self.calls = []  # (method, path, query)
        self.fail_uploads = 0  # >0 时接下来 N 次 asset 上传返回 500
        self.fail_get_status = 0  # 非 0 时所有 release GET 返回该状态码
        self.get_404_once = set()  # 这些 tag 的下一次 GET 返回 404（竞态模拟）
        self.next_id = 1
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), FakeForgejoHandler)
        self.httpd.state = self
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    @property
    def url(self):
        host, port = self.httpd.server_address
        return f"http://{host}:{port}"

    def create_release(self, payload):
        rel = {
            "id": self.next_id,
            "tag_name": payload["tag_name"],
            "name": payload.get("name", payload["tag_name"]),
            "body": payload.get("body", ""),
            "prerelease": payload.get("prerelease", False),
            "target_commitish": payload.get("target_commitish", ""),
            "assets": [],
        }
        self.next_id += 1
        self.releases[rel["tag_name"]] = rel
        return rel

    def patch_release(self, rid, payload):
        for rel in self.releases.values():
            if rel["id"] == rid:
                rel.update({k: v for k, v in payload.items()})
                return rel
        return None

    def add_asset(self, rid, name, data):
        for rel in self.releases.values():
            if rel["id"] == rid:
                rel["assets"] = [a for a in rel["assets"] if a["name"] != name]
                rel["assets"].append({"id": self.next_id, "name": name, "size": len(data)})
                self.next_id += 1
                return rel["assets"][-1]
        return None

    def delete_asset(self, rid, aid):
        for rel in self.releases.values():
            if rel["id"] == rid:
                rel["assets"] = [a for a in rel["assets"] if a["id"] != aid]

    def mutations(self):
        """修改型调用（非 GET），用于判重场景断言零改动。"""
        return [c for c in self.calls if c[0] != "GET"]

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()


class ReleaseScriptFunctionalTests(unittest.TestCase):
    """B1–B7：用 mock 服务器跑发布脚本，覆盖全部状态机分支。"""

    SHA = "abc123def4567890abc123def4567890abc123de"
    RUN_URL = "https://git.example.com/copur/lanlu/actions/runs/42"

    def setUp(self):
        self.assertTrue(SCRIPT.is_file(), f"缺少 {SCRIPT}")
        self.server = FakeForgejoServer()
        self.addCleanup(self.server.close)

    def run_script(self, channel, tag, asset_name, expect_code):
        apk = pathlib.Path(tempfile.mkdtemp()) / "fake.apk"
        apk.write_bytes(b"PK\x03\x04fake-apk-bytes")
        self.addCleanup(apk.unlink, missing_ok=True)
        env = dict(os.environ, TOKEN="test-token", PYTHONIOENCODING="utf-8")
        proc = subprocess.run(
            [
                sys.executable, str(SCRIPT),
                "--server", self.server.url,
                "--repository", "copur/lanlu",
                "--channel", channel,
                "--tag", tag,
                "--asset-name", asset_name,
                "--apk", str(apk),
                "--sha", self.SHA,
                "--run-url", self.RUN_URL,
            ],
            capture_output=True, text=True, env=env, timeout=120,
        )
        self.assertEqual(
            proc.returncode, expect_code,
            f"exit={proc.returncode}\nstdout:\n{proc.stdout}\nstderr:\n{proc.stderr}",
        )
        return proc

    def test_b1_nightly_first_run_creates_prerelease(self):
        proc = self.run_script("nightly", "nightly", "lanlu-client-nightly.apk", 0)
        rel = self.server.releases["nightly"]
        self.assertTrue(rel["prerelease"], "nightly 必须是 prerelease")
        self.assertIn(self.SHA[:7], rel["body"], "body 必须含短 sha")
        self.assertIn(self.RUN_URL, rel["body"], "body 必须含 run 链接")
        self.assertIn("debug", rel["body"], "body 必须标注 debug 签名")
        assets = [a for a in rel["assets"] if a["name"] == "lanlu-client-nightly.apk"]
        self.assertEqual(len(assets), 1)
        self.assertEqual(assets[0]["size"], len(b"PK\x03\x04fake-apk-bytes"))
        self.assertIn("发布完成", proc.stdout + proc.stderr)

    def test_b2_nightly_second_run_updates_in_place(self):
        self.run_script("nightly", "nightly", "lanlu-client-nightly.apk", 0)
        first_id = self.server.releases["nightly"]["id"]
        old_asset_id = self.server.releases["nightly"]["assets"][0]["id"]
        self.run_script("nightly", "nightly", "lanlu-client-nightly.apk", 0)
        rel = self.server.releases["nightly"]
        self.assertEqual(rel["id"], first_id, "nightly 原地更新：release id 不得变化")
        assets = [a for a in rel["assets"] if a["name"] == "lanlu-client-nightly.apk"]
        self.assertEqual(len(assets), 1, "asset 必须被替换而非重复追加")
        self.assertNotEqual(assets[0]["id"], old_asset_id, "旧 asset 必须被删除后重传")
        methods = [c[0] for c in self.server.calls]
        self.assertIn("PATCH", methods, "二次触发必须 PATCH body")
        self.assertIn("DELETE", methods, "二次触发必须删除旧 asset")

    def test_b3_version_first_run_creates_stable_release(self):
        self.run_script("version", "v0.1.0", "lanlu-client-0.1.0.apk", 0)
        rel = self.server.releases["v0.1.0"]
        self.assertFalse(rel["prerelease"], "版本发布不得是 prerelease")
        self.assertEqual(rel["target_commitish"], self.SHA, "tag 必须落在构建 commit 上")
        self.assertIn(self.SHA[:7], rel["body"])
        self.assertIn(self.RUN_URL, rel["body"])
        names = [a["name"] for a in rel["assets"]]
        self.assertEqual(names, ["lanlu-client-0.1.0.apk"])

    def test_b4_version_existing_release_skips_without_touching(self):
        rel = self.server.create_release({
            "tag_name": "v0.1.0", "body": "old", "prerelease": False,
        })
        self.server.add_asset(rel["id"], "lanlu-client-0.1.0.apk", b"PK\x03\x04old-apk")
        existing = self.server.releases["v0.1.0"]
        proc = self.run_script("version", "v0.1.0", "lanlu-client-0.1.0.apk", 0)
        combined = proc.stdout + proc.stderr
        self.assertIn("已存在", combined, "判重跳过必须有明确日志")
        self.assertIn("跳过", combined)
        self.assertEqual(self.server.mutations(), [], "已发布时不得有任何修改调用")
        self.assertIs(self.server.releases["v0.1.0"], existing, "不得覆盖既有 release")
        self.assertEqual(existing["body"], "old", "body 不得被改动")

    def test_b9_existing_release_without_asset_is_repaired(self):
        # 竞态自愈：release 已建但 asset 缺失（上次发布被取消/中断）→ 补传而非跳过
        rel = self.server.create_release({
            "tag_name": "v0.1.0", "body": "incomplete", "prerelease": False,
        })
        first_id = rel["id"]
        proc = self.run_script("version", "v0.1.0", "lanlu-client-0.1.0.apk", 0)
        rel = self.server.releases["v0.1.0"]
        self.assertEqual(rel["id"], first_id, "自愈不得重建 release")
        self.assertEqual([a["name"] for a in rel["assets"]], ["lanlu-client-0.1.0.apk"])
        self.assertIn(self.SHA[:7], rel["body"], "补传时应更新 body 为本次构建信息")
        self.assertIn("补传", proc.stdout + proc.stderr)
        self.assertNotIn("incomplete", rel["body"])

    def test_b5_get_500_is_fatal_not_treated_as_missing(self):
        # GET 返回 500（如鉴权/网络故障）绝不能被当成 "release 不存在" 而误创建
        self.server.fail_get_status = 500
        proc = self.run_script("nightly", "nightly", "lanlu-client-nightly.apk", 2)
        combined = proc.stdout + proc.stderr
        self.assertIn("500", combined, "错误信息必须可定位（含 HTTP 状态码）")
        self.assertNotIn("发布完成", combined)
        self.assertEqual([c for c in self.server.mutations()], [], "500 时不得创建 release")

    def test_b6_upload_failure_is_fatal(self):
        self.server.fail_uploads = 99  # 重试全部失败
        self.run_script("nightly", "nightly", "lanlu-client-nightly.apk", 2)

    def test_b7_create_conflict_on_version_channel_degrades_to_skip(self):
        # 并发竞态：GET 404 → 另一运行创建了 release → POST 409 → 重新 GET 命中
        # → version 通道判重降级为跳过（不覆盖、不上传 asset），退出 0。
        self.server.create_release({"tag_name": "v0.2.0", "body": "raced", "prerelease": False})
        self.server.get_404_once.add("v0.2.0")
        proc = self.run_script("version", "v0.2.0", "lanlu-client-0.2.0.apk", 0)
        combined = proc.stdout + proc.stderr
        self.assertIn("已存在", combined)
        rel = self.server.releases["v0.2.0"]
        self.assertEqual(rel["body"], "raced", "不得覆盖竞态对手创建的 release")
        self.assertEqual(rel["assets"], [], "判重降级时不得上传 asset")


    def test_b8_check_only_exit_codes(self):
        env = dict(os.environ, TOKEN="test-token", PYTHONIOENCODING="utf-8")

        def check():
            return subprocess.run(
                [sys.executable, str(SCRIPT), "--check-only",
                 "--server", self.server.url, "--repository", "copur/lanlu",
                 "--tag", "v9.9.9", "--asset-name", "lanlu-client-9.9.9.apk"],
                capture_output=True, text=True, env=env, timeout=60,
            )

        self.assertEqual(check().returncode, 3, "404 必须返回 3，与错误(2)区分")
        rel = self.server.create_release({"tag_name": "v9.9.9", "prerelease": False})
        self.assertEqual(check().returncode, 3, "release 已建但缺 asset：未完成发布 → 3")
        self.server.add_asset(rel["id"], "lanlu-client-9.9.9.apk", b"PK\x03\x04apk")
        self.assertEqual(check().returncode, 0, "release+asset 齐全才算已发布")
        self.server.fail_get_status = 500
        self.assertEqual(check().returncode, 2, "查询错误返回 2（job 必须红）")


class ResolveStepMatrixTests(unittest.TestCase):
    """C1–C7：把 workflow 里 resolve 步骤的 bash 原文提出来在本地执行，
    覆盖事件/ref → 通道矩阵、判重跳过与失败变红的实际行为。"""

    @classmethod
    def setUpClass(cls):
        if not (shutil.which("bash") and shutil.which("git")):
            raise unittest.SkipTest("需要 bash 与 git")

    def setUp(self):
        self.server = FakeForgejoServer()
        self.addCleanup(self.server.close)
        self.work = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.work, ignore_errors=True)
        (self.work / "apps" / "mobile").mkdir(parents=True)
        package_json = ROOT / "apps" / "mobile" / "package.json"
        (self.work / "apps" / "mobile" / "package.json").write_text(
            package_json.read_text(encoding="utf-8"), encoding="utf-8"
        )
        # runner 在仓库根执行 resolve 步骤；模拟环境同样布局
        scripts = self.work / "scripts"
        scripts.mkdir()
        (scripts / SCRIPT.name).write_text(SCRIPT.read_text(encoding="utf-8"), encoding="utf-8")
        subprocess.run(["git", "init", "-q", str(self.work)], check=True)
        # resolve 步骤用 `git rev-parse HEAD` 取 BUILD_SHA，空仓库无 HEAD，先造一个 commit
        subprocess.run(
            ["git", "-c", "user.email=t@example.com", "-c", "user.name=t",
             "commit", "--allow-empty", "-q", "-m", "init"],
            cwd=self.work, check=True,
        )

    def resolve(self, *, event, ref, dispatch_publish="", server_state=None):
        if server_state:
            server_state(self.server)
        env_file = self.work / "github_env.out"
        env = dict(
            os.environ,
            EVENT=event,
            REF=ref,
            DISPATCH_PUBLISH=dispatch_publish,
            SERVER_URL=self.server.url,
            REPOSITORY="copur/lanlu",
            TOKEN="test-token",
            GITHUB_ENV=str(env_file),
            PYTHONIOENCODING="utf-8",
        )
        proc = subprocess.run(
            ["bash", "-c", extract_workflow_step(WORKFLOW, "Resolve release channel and parameters")],
            cwd=self.work, env=env, capture_output=True, text=True, timeout=60,
        )
        values = {}
        if env_file.exists():
            for line in env_file.read_text(encoding="utf-8").splitlines():
                if "=" in line:
                    key, _, val = line.partition("=")
                    values[key] = val
        return proc, values

    def assert_channel(self, values, **expected):
        for key, val in expected.items():
            self.assertEqual(values.get(key), val, f"{key} 期望 {val}，实际 {values.get(key)}")

    def test_c1_push_nightly(self):
        proc, values = self.resolve(event="push", ref="refs/heads/nightly")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assert_channel(values, CHANNEL="nightly", PUBLISH="true",
                            RELEASE_TAG="nightly", ASSET_NAME="lanlu-client-nightly.apk",
                            SKIP_BUILD="false")

    def test_c2_push_main_new_version(self):
        proc, values = self.resolve(event="push", ref="refs/heads/main")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        version = json.loads((ROOT / "apps" / "mobile" / "package.json").read_text())["version"]
        self.assert_channel(values, CHANNEL="version", PUBLISH="true",
                            RELEASE_TAG=f"v{version}",
                            ASSET_NAME=f"lanlu-client-{version}.apk",
                            SKIP_BUILD="false")

    def test_c3_push_main_existing_release_skips_build(self):
        def seed(server):
            rel = server.create_release({"tag_name": "v0.0.1", "body": "old", "prerelease": False})
            server.add_asset(rel["id"], "lanlu-client-0.0.1.apk", b"PK\x03\x04old-apk")
        proc, values = self.resolve(event="push", ref="refs/heads/main", server_state=seed)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assert_channel(values, SKIP_BUILD="true", CHANNEL="version")
        self.assertIn("已存在", proc.stdout, "判重跳过必须有明确日志")
        self.assertEqual(self.server.mutations(), [], "不得触碰既有 release")

    def test_c4_schedule_is_nightly_regardless_of_default_ref(self):
        proc, values = self.resolve(event="schedule", ref="refs/heads/main")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assert_channel(values, CHANNEL="nightly", PUBLISH="true", RELEASE_TAG="nightly")

    def test_c5_dispatch_main_publish_false(self):
        proc, values = self.resolve(
            event="workflow_dispatch", ref="refs/heads/main", dispatch_publish="false")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assert_channel(values, CHANNEL="version", PUBLISH="false", SKIP_BUILD="false")

    def test_c6_dispatch_other_branch_is_build_only(self):
        proc, values = self.resolve(
            event="workflow_dispatch", ref="refs/heads/feature-x", dispatch_publish="true")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assert_channel(values, CHANNEL="none", PUBLISH="false")

    def test_c7_release_query_error_is_fatal(self):
        def fail(server):
            server.fail_get_status = 500
        proc, values = self.resolve(event="push", ref="refs/heads/main", server_state=fail)
        self.assertNotEqual(proc.returncode, 0, "release 查询失败必须让步骤失败（红）")
        self.assertIn("::error::", proc.stdout)
        self.assertNotIn("CHANNEL", values, "失败时不得写出通道参数")

    def test_c8_build_sha_is_written_from_head(self):
        proc, values = self.resolve(event="push", ref="refs/heads/nightly")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        head = subprocess.run(["git", "-C", str(self.work), "rev-parse", "HEAD"],
                              capture_output=True, text=True, check=True).stdout.strip()
        self.assertEqual(values.get("BUILD_SHA"), head, "BUILD_SHA 必须取实际 checkout 的 HEAD")


if __name__ == "__main__":
    unittest.main()
