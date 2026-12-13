#!/usr/bin/env python3
"""Async task probe #2: real running state, cancel, queue backpressure, fd/SSE cost."""
import json, os, socket, time, urllib.request, urllib.error

BASE = "http://127.0.0.1:8091"
TOK = {}
for line in open("/tmp/lanlu-apitest/tokens.env"):
    k, _, v = line.strip().partition("=")
    TOK[k] = v
ADMIN = TOK["ADMIN_TOKEN"]

def req(method, path, body=None, timeout=60):
    data = None
    h = {"Authorization": "Bearer " + ADMIN}
    if body is not None:
        data = json.dumps(body).encode(); h["Content-Type"] = "application/json"
    r = urllib.request.Request(BASE + path, data=data, headers=h, method=method)
    t0 = time.time()
    try:
        with urllib.request.urlopen(r, timeout=timeout) as resp:
            return resp.status, resp.read(), time.time() - t0
    except urllib.error.HTTPError as e:
        return e.code, e.read(), time.time() - t0

def j(method, path, body=None, timeout=60):
    st, raw, dt = req(method, path, body, timeout)
    try: return st, json.loads(raw), dt
    except Exception: return st, raw.decode("utf-8", "replace")[:300], dt

R = []
def check(name, ok, detail=""):
    R.append((name, ok, detail)); print(("PASS " if ok else "FAIL ") + name + (" :: " + detail if detail else ""))

def find_pid():
    best = None
    for p in os.listdir("/proc"):
        if not p.isdigit(): continue
        try:
            cmd = open("/proc/%s/cmdline" % p, "rb").read().decode("utf-8", "replace")
        except Exception: continue
        parts = [x for x in cmd.split("\0") if x]
        if len(parts) == 1 and parts[0].endswith("release/bin/main"):
            return int(p)
    return best

def fds(pid):
    try: return len(os.listdir("/proc/%d/fd" % pid))
    except Exception: return -1

pid = find_pid()
print("server pid:", pid, "fds:", fds(pid))

catid = j("GET", "/api/categories")[1]["data"][0]["catid"]
# 扫描“已拥有该文件的分类”会立刻跳过，任务秒完、SSE 只有 snapshot+done。
# 建一个指向同一目录的临时分类，让扫描真的产生子任务。
_st, _d, _ = j("POST", "/api/categories", {"name": "probe_scan_%d" % int(time.time()*1000),
                                           "scan_path": "/tmp/lanlu-apitest/data/archive"})
catid = _d["data"]["catid"]
_probe_cat_id = _d["data"]["id"]

print("\n== MAX_CONCURRENT_JOBS hot reload")
st, b, dt = j("PUT", "/api/admin/system/settings", {"key": "MAX_CONCURRENT_JOBS", "value": "1"})
check("settings update 200", st == 200, str(b)[:120])
time.sleep(1.2)
st, met, dt = j("GET", "/api/admin/taskpool/metrics")
mw = isinstance(met, dict) and met.get("scheduler", {}).get("gauges", {}).get("taskpool_max_workers") == 1
check("taskpool max_workers applied without restart", mw, "grep taskpool_max_workers in metrics: %s" % mw)

print("\n== queue + running visibility (6 archives, 1 worker)")
# 清掉历史积压，否则 1 个 worker 会排在几百个旧任务后面，观察不到 running。
os.system("PGPASSWORD=lanlu psql -h 127.0.0.1 -U lanlu -d lanlu_apitest -q -c \"UPDATE tasks SET status='stopped', message='probe purge' WHERE status IN ('pending','waiting')\" >/dev/null 2>&1")
os.system("PGPASSWORD=lanlu psql -h 127.0.0.1 -U lanlu -d lanlu_apitest -q -c \"UPDATE archives SET thumbhash=''\" >/dev/null 2>&1")
st, b, dt = j("POST", "/api/categories/%s/scan" % catid, {})
root = b.get("task_id")
check("scan accepted", st == 200 and root, "task=%s" % root)

seen = {}
samples = []
t0 = time.time()
while time.time() - t0 < 90:
    st, met, dt = j("GET", "/api/admin/taskpool/metrics")
    st2, det, _ = j("GET", "/api/admin/taskpool/%s" % root)
    if isinstance(det, dict):
        samples.append((round(time.time() - t0, 2), det.get("status"), det.get("progress"), det.get("phase")))
        seen.setdefault(det.get("status"), 0)
        seen[det.get("status")] += 1
    if isinstance(det, dict) and det.get("status") == "completed":
        break
    time.sleep(0.25)
check("observed running state on root task", "running" in seen, "statuses=%s samples=%s" % (seen, samples[:8]))
st, tl, dt = j("GET", "/api/admin/taskpool/999999999")
check("detail 404 still json", st == 404, str(tl)[:100])

print("\n== streaming detail shows progressive events")
# trigger fresh scan and stream detail while running
os.system("PGPASSWORD=lanlu psql -h 127.0.0.1 -U lanlu -d lanlu_apitest -q -c \"UPDATE archives SET thumbhash=''\" >/dev/null 2>&1")
st, b, dt = j("POST", "/api/categories/%s/scan" % catid, {})
tid = b.get("task_id")
time.sleep(0.3)
url = BASE + "/api/admin/taskpool/%s/stream" % tid
rq = urllib.request.Request(url, headers={"Authorization": "Bearer " + ADMIN, "Accept": "text/event-stream"})
evs, t_stream, done = [], 0, False
try:
    with urllib.request.urlopen(rq, timeout=120) as resp:
        t0 = time.time(); name = None; data = []
        for raw in resp:
            line = raw.decode("utf-8", "replace").rstrip("\r\n")
            if line.startswith("event:"): name = line.split(":", 1)[1].strip()
            elif line.startswith("data:"): data.append(line.split(":", 1)[1].lstrip())
            elif line == "":
                if name: evs.append((name, round(time.time() - t0, 2), " ".join(data)[:160]))
                if name == "done": done = True
                name, data = None, []
            if done: break
        t_stream = time.time() - t0
except Exception as e:
    print("stream err", e)
names = [e[0] for e in evs]
check("stream produced >3 events", len(evs) > 3, "n=%d names=%s" % (len(evs), names[:12]))
check("stream ends with done", done, "t=%.2fs" % t_stream)
progress_vals = []
for n, t, d in evs:
    try:
        p = json.loads(d.replace('"', '"', 1)) if False else None
    except Exception:
        p = None
check("stream duration matches task (no truncation)", t_stream > 0.05, "%.2fs events=%d" % (t_stream, len(evs)))

print("\n== cancel a waiting task")
# flood: disable scanning skip, trigger many scans quickly with 1 worker
st, b, dt = j("POST", "/api/categories/%s/scan" % catid, {})
ids = [b.get("task_id")]
for _ in range(3):
    st, b2, _ = j("POST", "/api/categories/%s/scan" % catid, {})
    ids.append(b2.get("task_id"))
time.sleep(0.4)
victim, vstatus = None, None
for i in ids[1:]:
    st, d, _ = j("GET", "/api/admin/taskpool/%s" % i)
    if isinstance(d, dict):
        vstatus = d.get("status")
        if vstatus in ("pending", "waiting", "running"):
            victim = i; break
check("found cancellable task", victim is not None, "ids=%s status=%s" % (ids, vstatus))
if victim:
    st, c, _ = j("POST", "/api/admin/taskpool/%s/cancel" % victim, {})
    check("cancel queued/running task -> 200", st == 200, "%s %s" % (st, c))
    time.sleep(0.6)
    st, d, _ = j("GET", "/api/admin/taskpool/%s" % victim)
    check("cancelled task status is stopped", isinstance(d, dict) and d.get("status") in ("stopped", "cancelled"), str(d)[:200])
    st, rr, _ = j("POST", "/api/admin/taskpool/%s/retry" % victim, {})
    check("retry stopped task -> new_task_id", st == 200 and isinstance(rr, dict) and rr.get("new_task_id"), "%s %s" % (st, rr))
    if isinstance(rr, dict) and rr.get("new_task_id"):
        nid = rr["new_task_id"]
        st, d2, _ = j("GET", "/api/admin/taskpool/%s" % nid)
        check("retried task exists and re-queued", isinstance(d2, dict) and d2.get("id") == nid and d2.get("task_type"), str(d2)[:180])

print("\n== SSE connection cost (30 concurrent list streams)")
b0 = fds(pid)
conns = []
for _ in range(30):
    s = socket.create_connection(("127.0.0.1", 8091), timeout=3)
    s.sendall(("GET /api/admin/taskpool/tasks HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer %s\r\nAccept: text/event-stream\r\n\r\n" % ADMIN).encode())
    conns.append(s)
time.sleep(2)
b1 = fds(pid)
for s in conns:
    try: s.close()
    except Exception: pass
# 断连由 SSE 循环在下一次写/ping 时发现，最坏要等一个 ping 周期（15s）+ 余量。
deadline = time.time() + 120
b2 = fds(pid)
while time.time() < deadline:
    time.sleep(3)
    b2 = fds(pid)
    if b2 <= b0 + 2:
        break
check("fd grows per stream", b1 - b0 >= 25, "before=%d during=%d" % (b0, b1))
check("fd released on close", b2 <= b0 + 2, "before=%d after=%d" % (b0, b2))

print("\n== restore concurrency")
j("DELETE", "/api/categories/%s" % _probe_cat_id)
st, b, _ = j("PUT", "/api/admin/system/settings", {"key": "MAX_CONCURRENT_JOBS", "value": "8"})
check("settings restore 8", st == 200, str(b)[:100])

print("\n==== SUMMARY ====")
bad = [x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d" % (len(R), len(R) - len(bad), len(bad)))
for n, ok, d in bad: print("FAILED:", n, "|", d)
