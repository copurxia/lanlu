#!/usr/bin/env python3
"""异步验证：分片上传收尾（D1）。init -> 等待 running -> 上传分片 -> 轮询任务终态。"""
import json, time, urllib.request, urllib.error, os

BASE = os.environ.get("BASE", "http://127.0.0.1:8091")
TOK = open("/tmp/lanlu-apitest/tokens.env").read()
ADMIN = [l.split("=", 1)[1].strip() for l in TOK.splitlines() if l.startswith("ADMIN_TOKEN=")][0]

def call(method, path, body=None, tok=ADMIN, raw=None, ctype="application/json"):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if data is not None:
        req.add_header("Content-Type", ctype)
    req.add_header("Authorization", "Bearer " + tok)
    try:
        with urllib.request.urlopen(req) as r:
            txt = r.read().decode()
            return r.status, (json.loads(txt) if txt.strip().startswith("{") else txt)
    except urllib.error.HTTPError as e:
        txt = e.read().decode()
        try:
            return e.code, json.loads(txt)
        except Exception:
            return e.code, txt

st, cats = call("GET", "/api/categories")
cat_id = cats["data"][0]["id"]
st, init = call("POST", "/api/assets/upload/init", {
    "filename": "async_probe_%d.bin" % int(time.time()),
    "filesize": 1024,
    "chunk_size": 1024,
    "total_chunks": 1,
    "category_id": cat_id,
})
print("init:", st, json.dumps(init)[:200])
assert st in (200, 201), "init failed"
task_id = str(init["data"]["taskId"])

# 等待 worker 领取（占位任务从 pending -> running）
t0 = time.time()
status = ""
while time.time() - t0 < 60:
    st, d = call("GET", "/api/admin/taskpool/" + task_id)
    if st == 200:
        data = d.get("data") or d
        status = data.get("status") or data.get("task", {}).get("status", "")
        if status == "running":
            break
    time.sleep(0.5)
print("running after %.2fs (status=%s)" % (time.time() - t0, status))
assert status == "running", "worker did not pick up task"

payload = b"\0" * 1024
st, ch = call("PUT", "/api/assets/upload/chunk?taskId=%s&chunkIndex=0&totalChunks=1" % task_id,
              raw=payload, ctype="application/octet-stream")
print("chunk:", st, json.dumps(ch)[:200])

# 轮询终态：这是 D1 的核心断言（不能卡到 600s 超时）
t1 = time.time()
final = None
while time.time() - t1 < 120:
    st, d = call("GET", "/api/admin/taskpool/" + task_id)
    data = d.get("data") or d
    final = data
    s = data.get("status", "")
    if s in ("completed", "failed", "cancelled", "canceled"):
        break
    time.sleep(1)
elapsed = time.time() - t1
print("terminal after %.1fs: %s" % (elapsed, json.dumps(final)[:300]))
assert final and final.get("status") == "completed", "task did not complete: %s" % json.dumps(final)[:300]
assert elapsed < 120, "task took too long"
phase = final.get("phase", "")
assert phase != "executing", "phase not finalized: %s" % phase
print("PASS async upload finalization: status=completed phase=%s in %.1fs" % (phase, elapsed))
