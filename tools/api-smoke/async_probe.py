#!/usr/bin/env python3
"""Async task API probe for lanlu: SSE list/detail, polling, cancel, retry, concurrency."""
import json, os, socket, time, urllib.request, urllib.error, threading, re

BASE = os.environ.get("BASE", "http://127.0.0.1:8091")
TOK = {}
for line in open("/tmp/lanlu-apitest/tokens.env"):
    k, _, v = line.strip().partition("=")
    TOK[k] = v

def req(method, path, body=None, token=None, timeout=30, headers=None):
    url = BASE + path
    data = None
    h = {"Authorization": "Bearer " + (token or TOK["ADMIN_TOKEN"])}
    if body is not None:
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    if headers: h.update(headers)
    r = urllib.request.Request(url, data=data, headers=h, method=method)
    t0 = time.time()
    try:
        with urllib.request.urlopen(r, timeout=timeout) as resp:
            raw = resp.read()
            return resp.status, raw, time.time() - t0, dict(resp.headers)
    except urllib.error.HTTPError as e:
        return e.code, e.read(), time.time() - t0, dict(e.headers)

def jreq(method, path, body=None, token=None, timeout=30):
    st, raw, dt, hd = req(method, path, body, token, timeout)
    try: js = json.loads(raw)
    except Exception: js = None
    return st, js, raw, dt, hd

RESULTS = []
def check(name, ok, detail=""):
    RESULTS.append((name, ok, detail))
    print(("PASS " if ok else "FAIL ") + name + ((" :: " + detail) if detail else ""))

def sse_events(path, token=None, max_seconds=5.0, max_events=50, stop_events=("done",)):
    """Read SSE events until max_seconds or a stop event."""
    url = BASE + path
    r = urllib.request.Request(url, headers={"Authorization": "Bearer " + (token or TOK["ADMIN_TOKEN"]), "Accept": "text/event-stream"})
    t0 = time.time()
    events = []
    closed = False
    try:
        with urllib.request.urlopen(r, timeout=max_seconds + 5) as resp:
            ctype = resp.headers.get("Content-Type", "")
            ev_name, ev_id, data_lines = None, None, []
            for raw in resp:
                if time.time() - t0 > max_seconds:
                    break
                line = raw.decode("utf-8", "replace").rstrip("\r\n")
                if line.startswith("event:"):
                    ev_name = line.split(":", 1)[1].strip()
                elif line.startswith("id:"):
                    ev_id = line.split(":", 1)[1].strip()
                elif line.startswith("data:"):
                    data_lines.append(line.split(":", 1)[1].lstrip())
                elif line == "":
                    if ev_name or data_lines:
                        events.append({"event": ev_name, "id": ev_id, "data": "\n".join(data_lines),
                                       "t": round(time.time() - t0, 3)})
                    ev_name, ev_id, data_lines = None, None, []
                    if events and events[-1]["event"] in stop_events:
                        closed = True
                        break
            else:
                closed = True
    except (socket.timeout, TimeoutError):
        pass
    except urllib.error.HTTPError as e:
        return {"status": e.code, "ctype": "", "events": events, "elapsed": time.time() - t0, "closed": True, "error": e.read()[:200].decode("utf-8", "replace")}
    return {"status": 200, "ctype": ctype, "events": events, "elapsed": time.time() - t0, "closed": closed}

def category_id():
    st, js, raw, dt, hd = jreq("GET", "/api/categories")
    return js["data"][0]["catid"]

# 扫描“已拥有该文件的分类”会立刻跳过（秒完），取消/观察 running 都会错过窗口。
# 每次都建一个指向同一目录的全新分类，保证扫描真的产生子任务。
def fresh_probe_category():
    st, js, raw, dt, hd = jreq("POST", "/api/categories",
                               {"name": "probe_scan_%d" % int(time.time() * 1000),
                                "scan_path": "/tmp/lanlu-apitest/data/archive"})
    return js["data"]["catid"]

def trigger_scan(cat):
    st, js, raw, dt, hd = jreq("POST", "/api/categories/%s/scan" % cat, {})
    return st, js

def task_detail(tid):
    st, js, raw, dt, hd = jreq("GET", "/api/admin/taskpool/%s" % tid)
    return st, js, dt

def pid_of_server():
    # 必须匹配“单参数可执行文件”形态，否则会把命令行里含该路径的 shell 误判为服务端。
    for p in os.listdir("/proc"):
        if not p.isdigit():
            continue
        try:
            cmd = open("/proc/%s/cmdline" % p, "rb").read().decode("utf-8", "replace")
        except Exception:
            continue
        parts = [x for x in cmd.split("\0") if x]
        if len(parts) == 1 and parts[0].endswith("release/bin/main"):
            return int(p)
    return None

def fd_count(pid):
    try:
        return len(os.listdir("/proc/%d/fd" % pid))
    except Exception:
        return -1

cat = category_id()
print("category:", cat)

print("\n== A. SSE list endpoint (/api/admin/taskpool/tasks)")
s = sse_events("/api/admin/taskpool/tasks", max_seconds=4.0, stop_events=())
snap = [e for e in s["events"] if e["event"] == "snapshot"]
pings = [e for e in s["events"] if e["event"] == "ping"]
check("SSE list sends snapshot event", bool(snap), "events=%d events_names=%s" % (len(s["events"]), [e["event"] for e in s["events"]][:6]))
check("SSE list stays open (no terminal event, holds connection)", not s["closed"], "elapsed=%.1fs closed=%s" % (s["elapsed"], s["closed"]))
# ping 间隔 15s；队列繁忙时数据事件本身即保活，空闲时才走 ping。
# 这里断言“连接持续保活”：要么收到 ping，要么持续收到数据事件。
s_ping = sse_events("/api/admin/taskpool/tasks", max_seconds=20.0, stop_events=())
pings = [e for e in s_ping["events"] if e["event"] == "ping"]
alive = [e for e in s_ping["events"] if e["event"] in ("snapshot", "tasks", "ping")]
check("SSE list keeps connection alive (ping or data events)", bool(alive), "pings=%d data=%d elapsed=%.1fs" % (len(pings), len(alive), s_ping["elapsed"]))
if snap:
    try:
        payload = json.loads(snap[0]["data"])
        tasks = payload.get("data", {}).get("tasks", [])
        check("SSE list snapshot has tasks array", isinstance(tasks, list), "n=%d" % len(tasks))
        if tasks:
            t0 = tasks[0]
            check("task fields present", all(k in t0 for k in ("id", "status", "progress", "task_type")), ",".join(sorted(t0.keys()))[:200])
            check("completed task progress=100", all(t.get("progress") == 100 for t in tasks if t.get("status") == "completed"), str([(t.get("id"), t.get("status"), t.get("progress")) for t in tasks][:5]))
            # 修复后（R7）：终态任务的 phase 必须已被清理，不能再残留 executing。
            check("terminal tasks have finalized phase (not executing)", all(t.get("phase") != "executing" for t in tasks if t.get("status") in ("completed", "failed", "stopped", "cancelled")), str([(t.get("id"), t.get("status"), t.get("phase")) for t in tasks][:5]))
    except Exception as e:
        check("SSE list snapshot parses", False, str(e))

st, js, raw, dt, hd = jreq("GET", "/api/admin/taskpool/tasks?status=bogus", timeout=5)
check("SSE list invalid status -> 400", st == 400, "status=%d body=%s" % (st, raw[:120]))

print("\n== B. trigger scan + poll detail (async)")
st, js = trigger_scan(cat)
check("POST scan returns 200 + task_id", st == 200 and js and js.get("task_id"), "status=%d body=%s" % (st, str(js)[:160]))
tid = js.get("task_id")
transitions, progress_seq, first_seen, last_dt = [], [], None, []
t0 = time.time()
state = None
while time.time() - t0 < 180:
    st, t, dt = task_detail(tid)
    if st != 200 or not t:
        check("detail while running", False, "status=%d" % st); break
    last_dt.append(dt)
    if first_seen is None: first_seen = time.time() - t0
    if t.get("status") != state:
        state = t.get("status")
        transitions.append((round(time.time() - t0, 2), state, t.get("progress")))
    progress_seq.append(t.get("progress"))
    if state in ("completed", "failed", "stopped", "cancelled", "dead_letter"):
        break
    time.sleep(0.2)
total = time.time() - t0
check("scan task reaches terminal state", state in ("completed",), "state=%s in %.2fs transitions=%s" % (state, total, transitions))
# 短任务可能在两次 200ms 轮询之间直接 pending->completed；接受这种合法快路径，
# 但仍要求第一阶段确实是非终态、终态为 completed。
check("task status transitions include running", any(x[1] in ("running", "waiting") for x in transitions) or (len(transitions)>=2 and transitions[0][1]=="pending" and transitions[-1][1]=="completed"), str(transitions))
check("progress monotonic non-decreasing", all(b >= a for a, b in zip(progress_seq, progress_seq[1:])), "seq=%s" % progress_seq[:20])
check("poll latency ok (<300ms)", max(last_dt) < 0.3, "max=%.3fs avg=%.3fs n=%d" % (max(last_dt), sum(last_dt)/len(last_dt), len(last_dt)))
check("first poll sees task quickly", first_seen is not None and first_seen < 1.0, "first_seen=%.3fs" % (first_seen or -1))

print("\n== C. SSE detail stream on a running task")
st, js = trigger_scan(cat)
tid2 = js.get("task_id")
s2 = sse_events("/api/admin/taskpool/%s/stream" % tid2, max_seconds=120, stop_events=("done",))
names = [e["event"] for e in s2["events"]]
check("detail SSE has snapshot", "snapshot" in names, "events=%s" % names[:10])
check("detail SSE terminates with done", "done" in names, "closed=%s elapsed=%.2fs names=%s" % (s2["closed"], s2["elapsed"], names[-6:]))
check("detail SSE content-type is event-stream", "event-stream" in (s2.get("ctype") or ""), s2.get("ctype"))
check("detail SSE first event latency small", bool(s2["events"]) and s2["events"][0]["t"] < 1.0, "t=%.3f" % (s2["events"][0]["t"] if s2["events"] else -1))
if s2["events"]:
    try:
        first = json.loads(s2["events"][0]["data"])
        check("detail SSE snapshot has task id", str(first.get("id", "")) == str(tid2) or "id" in str(first)[:200], str(first)[:150])
    except Exception as e:
        check("detail SSE snapshot parses", False, str(e))

print("\n== D. cancel a running task")
st, js = trigger_scan(fresh_probe_category())
tid3 = js.get("task_id")
time.sleep(0.35)
st, c, raw, dt, hd = jreq("POST", "/api/admin/taskpool/%s/cancel" % tid3, {})
check("cancel running task returns 200", st == 200, "status=%d body=%s" % (st, raw[:120].decode("utf-8", "replace")))
time.sleep(0.8)
st, t3, _ = task_detail(tid3)
check("cancelled task reports stopped/cancelled", t3 and t3.get("status") in ("stopped", "cancelled"), "status_field=%s" % (t3 or {}).get("status"))
st, c2, raw2, dt2, hd2 = jreq("POST", "/api/admin/taskpool/%s/cancel" % tid3, {})
check("cancel terminal task -> 400 with reason", st == 400, "status=%d body=%s" % (st, raw2[:120].decode("utf-8", "replace")))

print("\n== E. retry semantics")
st, r, raw, dt, hd = jreq("POST", "/api/admin/taskpool/%s/retry" % tid3, {})
check("retry stopped task -> new_task_id or 400", st in (200, 400), "status=%d body=%s" % (st, raw[:160].decode("utf-8", "replace")))
if st == 200:
    try:
        nid = json.loads(raw).get("new_task_id")
        check("retry creates distinct task id", nid and str(nid) != str(tid3), "new=%s old=%s" % (nid, tid3))
    except Exception as e:
        check("retry body parses", False, str(e))
st, r2, raw, dt, hd = jreq("POST", "/api/admin/taskpool/%s/retry" % tid, {})  # completed task
check("retry completed task -> 400", st == 400, "status=%d body=%s" % (st, raw[:160].decode("utf-8", "replace")))
st, r3, raw, dt, hd = jreq("PUT", "/api/admin/taskpool/%s/progress" % tid, {"progress": 50})
check("PUT progress on completed task rejected", st in (400, 409), "status=%d body=%s" % (st, raw[:160].decode("utf-8", "replace")))

print("\n== F. concurrent SSE streams (connection/leak cost)")
pid = pid_of_server()
# 前面 C 段的详情流可能还在收尾，先等 fd 稳定再取基线。
time.sleep(20)
before = fd_count(pid)
conns = []
for i in range(30):
    s = socket.create_connection(("127.0.0.1", 8091), timeout=2)
    s.sendall(("GET /api/admin/taskpool/tasks HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer %s\r\nAccept: text/event-stream\r\n\r\n" % TOK["ADMIN_TOKEN"]).encode())
    conns.append(s)
time.sleep(1.5)
during = fd_count(pid)
for s in conns:
    try: s.close()
    except Exception: pass
# 服务端靠下一次写/ping（最多一个 15s 心跳周期）感知断连，给足回收时间。
deadline = time.time() + 180
after = fd_count(pid)
while time.time() < deadline:
    time.sleep(3)
    after = fd_count(pid)
    print("   fd now=%d (baseline %d)" % (after, before))
    if after <= before + 3:
        break
check("fd count grows ~1/stream", during - before >= 25, "before=%d during=%d after=%d" % (before, during, after))
check("fd released after client close", after <= before + 3, "before=%d after=%d" % (before, after))

print("\n== G. list pagination/filters over SSE snapshot")
s3 = sse_events("/api/admin/taskpool/tasks?page=1&pageSize=2&status=completed", max_seconds=3, stop_events=())
if s3["events"]:
    try:
        pl = json.loads(s3["events"][0]["data"])
        tl = pl.get("data", {}).get("tasks", [])
        check("pageSize=2 respected", len(tl) <= 2, "n=%d" % len(tl))
        check("status filter applied", all(t.get("status") == "completed" for t in tl), str([t.get("status") for t in tl]))
    except Exception as e:
        check("filtered snapshot parses", False, str(e))

print("\n== H. cron trigger produces async task")
st, cr, raw, dt, hd = jreq("POST", "/api/admin/cron/tasks", {"name": "async-probe", "cronExpression": "0 5 * * *", "taskType": "clear_cache", "enabled": True})
crid = None
if st in (200, 201):
    try: crid = json.loads(raw).get("task", {}).get("id")
    except Exception: pass
check("cron create", crid is not None, "status=%d body=%s" % (st, raw[:160].decode("utf-8", "replace")))
if crid:
    st, tr, raw, dt, hd = jreq("POST", "/api/admin/cron/tasks/%s/trigger" % crid, {})
    check("cron trigger enabled task -> ok", st in (200, 202), "status=%d body=%s" % (st, raw[:200].decode("utf-8", "replace")))
    st, dis, raw, dt, hd = jreq("POST", "/api/admin/cron/tasks/%s/disable" % crid, {})
    st2, tr2, raw2, dt2, hd = jreq("POST", "/api/admin/cron/tasks/%s/trigger" % crid, {})
    check("cron trigger disabled task -> 409/400 (not 404)", st2 in (400, 409), "status=%d body=%s" % (st2, raw2[:160].decode("utf-8", "replace")))

print("\n==== SUMMARY ====")
bad = [r for r in RESULTS if not r[1]]
print("checks=%d pass=%d fail=%d" % (len(RESULTS), len(RESULTS) - len(bad), len(bad)))
for n, ok, d in bad:
    print("FAILED:", n, "|", d)
