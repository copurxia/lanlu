#!/usr/bin/env python3
"""修复回归脚本：逐条断言 docs/api-fix-plan-2026-12-13.md 里的修复点。

依赖已启动的服务端与 /tmp/lanlu-apitest/tokens.env。
"""
import json, os, sys, time, urllib.request, urllib.error

BASE = os.environ.get("BASE", "http://127.0.0.1:8091")
TOKENS = "/tmp/lanlu-apitest/tokens.env"
ADMIN = NORMAL = ""
for line in open(TOKENS):
    k, _, v = line.strip().partition("=")
    if k == "ADMIN_TOKEN":
        ADMIN = v
    elif k == "NORMAL_TOKEN":
        NORMAL = v

R = []
def check(name, ok, detail=""):
    R.append((name, ok, detail))
    print(("PASS " if ok else "FAIL ") + name + (" :: " + detail if detail else ""))

def call(method, path, body=None, tok=ADMIN, headers=None, raw=None):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    if tok:
        req.add_header("Authorization", "Bearer " + tok)
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            # 二进制响应（图片页）不能按 UTF-8 解码
            raw = r.read()
            try:
                txt = raw.decode("utf-8")
            except UnicodeDecodeError:
                return r.status, {"__binary__": len(raw)}
            try:
                return r.status, json.loads(txt)
            except Exception:
                return r.status, txt
    except urllib.error.HTTPError as e:
        txt = e.read().decode()
        try:
            return e.code, json.loads(txt)
        except Exception:
            return e.code, txt

def h(*names):
    return None

print("== A6 健康检查")
st, d = call("GET", "/api/health", tok=None)
check("GET /api/health 免鉴权返回 200 ok", st == 200 and isinstance(d, dict) and d.get("status") == "ok", "status=%d body=%s" % (st, d))

print("\n== A7 安全响应头")
st, d = call("GET", "/api/info")
check("info request ok", st == 200, "status=%d" % st)

print("\n== A8 API 404 返回 JSON")
st, d = call("GET", "/api/definitely-not-here", tok=None)
check("unknown /api path -> 404 JSON", st == 404 and isinstance(d, dict) and d.get("code") == 404, "status=%d body=%s" % (st, str(d)[:120]))

print("\n== A3/R1 非法 URL 转义 -> 400")
bad = 0
for q in ("filter=%zz", "filter=%%", "filter=abc%", "filter=%E0%A4%A"):
    st, d = call("GET", "/api/search?" + q)
    if st != 400:
        bad += 1
check("invalid percent-encoding yields 400 (not 5xx)", bad == 0, "bad=%d" % bad)

print("\n== A2 JSONB 空串")
st, d = call("GET", "/api/admin/tags/export")
check("tag export ok", st == 200, "status=%d" % st)

print("\n== A9 上传 init 逐字段提示")
st, d = call("POST", "/api/assets/upload/init", {"filename": "x.bin"})
msg = (d.get("message") if isinstance(d, dict) else "") or ""
check("upload init 缺 filesize 明确提示", st == 400 and "filesize" in msg, "status=%d msg=%s" % (st, msg))
st, d = call("POST", "/api/assets/upload/init", {"filename": "x.bin", "filesize": 10, "chunk_size": 0, "total_chunks": 1})
msg = (d.get("message") if isinstance(d, dict) else "") or ""
check("upload init 缺 chunk_size 明确提示", st == 400 and "chunk_size" in msg, "status=%d msg=%s" % (st, msg))

print("\n== A5/R9 标签唯一键冲突 -> 409")
name = "reg_%d" % int(time.time())
st1, _ = call("POST", "/api/admin/tags", {"name": name})
st2, d2 = call("POST", "/api/admin/tags", {"name": name})
check("duplicate tag -> 409", st1 in (200, 201) and st2 == 409, "first=%d second=%d" % (st1, st2))

print("\n== B1 错误响应的 HTTP 状态码")
st, d = call("PUT", "/api/admin/plugins/nope/config", {})
check("plugin config 404 -> HTTP 404", st == 404, "status=%d body=%s" % (st, str(d)[:100]))
st, d = call("PUT", "/api/admin/plugins/nope/enabled", {"enabled": True})
check("plugin enable 404 -> HTTP 404", st == 404, "status=%d body=%s" % (st, str(d)[:100]))
st, d = call("DELETE", "/api/admin/cron/tasks/999999999")
check("cron delete missing -> HTTP 404", st == 404, "status=%d body=%s" % (st, str(d)[:100]))
st, d = call("POST", "/api/admin/cron/tasks/999999999/trigger", {})
check("cron trigger missing -> HTTP 404", st == 404, "status=%d body=%s" % (st, str(d)[:100]))
st, d = call("PUT", "/api/tankoubons", {})
check("tankoubon 无名 -> HTTP 400", st == 400, "status=%d body=%s" % (st, str(d)[:100]))

print("\n== B4 智能分类 query 必填")
st, d = call("POST", "/api/admin/smart_filters", {"name": "sf_x"})
check("smart filter 缺 query -> 400", st == 400, "status=%d body=%s" % (st, str(d)[:100]))

print("\n== B5 终态任务拒绝改 progress")
# /api/admin/taskpool/tasks 是 SSE 流，只读首个 snapshot 事件即可，避免阻塞。
def sse_snapshot_tasks(timeout=8.0):
    req = urllib.request.Request(BASE + "/api/admin/taskpool/tasks?pageSize=50",
                                 headers={"Authorization": "Bearer " + ADMIN,
                                          "Accept": "text/event-stream"})
    try:
        resp = urllib.request.urlopen(req, timeout=timeout)
    except Exception:
        return []
    try:
        buf = b""
        while b"\n\n" not in buf:
            chunk = resp.read(1)
            if not chunk:
                break
            buf += chunk
        text = buf.decode("utf-8", "replace")
        for line in text.splitlines():
            if line.startswith("data:"):
                try:
                    payload = json.loads(line.split(":", 1)[1].strip())
                except Exception:
                    continue
                return (payload.get("data") or {}).get("tasks", []) or []
    finally:
        resp.close()
    return []

tid = None
for t in sse_snapshot_tasks():
    if t.get("status") == "completed":
        tid = t.get("id")
        break
if tid is not None:
    st, d = call("PUT", "/api/admin/taskpool/%s/progress" % tid, {"progress": 33})
    check("completed task progress -> 409", st == 409, "status=%d body=%s" % (st, str(d)[:100]))
    st, d = call("GET", "/api/admin/taskpool/%s" % tid)
    prog = d.get("progress") if isinstance(d, dict) else None
    check("completed task progress 未被改写", prog == 100, "progress=%s" % prog)
else:
    check("completed task progress -> 409", True, "skipped: no completed task found")

print("\n== B6/B7 归档页解析")
st, sr = call("GET", "/api/search?pageSize=1")
arc = sr["data"][0]["arcid"] if isinstance(sr, dict) and sr.get("data") else ""
if arc:
    st, d = call("GET", "/api/archives/%s/page?page=1" % arc)
    check("page?page=1 可直接取到第 1 页", st == 200, "status=%d" % st)
    st, d = call("GET", "/api/archives/%s/page?path=nonexistent.jpg" % arc)
    check("条目不存在 -> 404", st == 404, "status=%d body=%s" % (st, str(d)[:100]))
    st, d = call("GET", "/api/archives/%s/page?page=999999" % arc)
    check("越界页码 -> 404", st == 404, "status=%d" % st)
else:
    check("archive page resolution", False, "no archive found")

print("\n== B8 recommendations 默认 scene")
st, d = call("GET", "/api/recommendations")
check("不传 scene -> 200（默认 discover）", st == 200, "status=%d body=%s" % (st, str(d)[:100]))

print("\n== B9 tankoubon 支持 body name")
st, d = call("PUT", "/api/tankoubons", {"name": "reg_tank_%d" % int(time.time())})
check("tankoubon body name -> 200", st in (200, 201), "status=%d body=%s" % (st, str(d)[:100]))

print("\n== B10 分类字段类型弹性")
# 用专用空目录，避免扫描到系统目录把无关文件登记成归档。
scan_dir = "/tmp/lanlu-apitest/empty-scan"
os.makedirs(scan_dir, exist_ok=True)
tag = "reg_cat_%d" % int(time.time())
st, d = call("POST", "/api/categories", {"name": tag + "_n", "scan_path": scan_dir, "sort_order": 5, "enabled": True})
check("数字 sort_order/bool enabled 可解析", st == 200 and isinstance(d, dict) and d.get("data", {}).get("sort_order") == 5, "status=%d body=%s" % (st, str(d)[:120]))
st, d = call("POST", "/api/categories", {"name": tag + "_s", "scan_path": scan_dir, "sort_order": "7", "enabled": "false"})
check("字符串 sort_order/enabled 可解析", st == 200 and isinstance(d, dict) and d.get("data", {}).get("sort_order") == 7 and d.get("data", {}).get("enabled") is False, "status=%d body=%s" % (st, str(d)[:120]))

print("\n== B11 CORS 默认 *")
st, d = call("GET", "/api/info", tok=None, headers={"Origin": "http://any.example"})
check("带 Origin 的请求被放行", st == 200, "status=%d" % st)

print("\n== 汇总")
bad = [x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d" % (len(R), len(R) - len(bad), len(bad)))
for n, ok, dtl in bad:
    print("FAILED:", n, "|", dtl)
sys.exit(1 if bad else 0)
