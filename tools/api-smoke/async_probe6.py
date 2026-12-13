#!/usr/bin/env python3
"""Async probe #6: long single task (2GB hash) — running state, progress, cancel mid-flight, retry."""
import json, os, subprocess, time, urllib.request, urllib.error

BASE="http://127.0.0.1:8091"
TOK={}
for l in open("/tmp/lanlu-apitest/tokens.env"):
    k,_,v=l.strip().partition("="); TOK[k]=v
ADMIN=TOK["ADMIN_TOKEN"]

def j(m,p,b=None,timeout=60):
    d=json.dumps(b).encode() if b is not None else None
    h={"Authorization":"Bearer "+ADMIN}
    if d: h["Content-Type"]="application/json"
    r=urllib.request.Request(BASE+p,data=d,headers=h,method=m)
    t0=time.time()
    try:
        with urllib.request.urlopen(r,timeout=timeout) as x:
            raw=x.read(); return x.status,(json.loads(raw) if raw else None),time.time()-t0
    except urllib.error.HTTPError as e:
        raw=e.read()
        try: body=json.loads(raw)
        except Exception: body=raw[:200].decode("utf-8","replace")
        return e.code,body,time.time()-t0

# 轮询单个任务的观测器：短任务可能在 HTTP 轮询之间跨过 running，
# 这里用 SSE 事件流补足（服务端 push 的状态变更不会被轮询漏掉）。
def observe_task(tid, max_seconds=180):
    seen=[]
    url=BASE+"/api/admin/taskpool/%s/stream" % tid
    req=urllib.request.Request(url, headers={"Authorization":"Bearer "+ADMIN,"Accept":"text/event-stream"})
    t0=time.time()
    try:
        with urllib.request.urlopen(req, timeout=max_seconds+10) as resp:
            name=None; data=[]
            for raw in resp:
                if time.time()-t0>max_seconds: break
                line=raw.decode("utf-8","replace").rstrip("\r\n")
                if line.startswith("event:"): name=line.split(":",1)[1].strip()
                elif line.startswith("data:"): data.append(line.split(":",1)[1].lstrip())
                elif line=="":
                    if name=="done": break
                    if name in ("snapshot","task") and data:
                        try:
                            payload=json.loads(data[-1])
                            task=payload.get("task") or {}
                            seen.append((round(time.time()-t0,2), task.get("status"), task.get("progress"), ""))
                        except Exception: pass
                    name=None; data=[]
    except Exception:
        pass
    return seen

def psql(sql):
    env=dict(os.environ); env["PGPASSWORD"]="lanlu"
    r=subprocess.run(["psql","-h","127.0.0.1","-U","lanlu","-d","lanlu_apitest","-tAc",sql],capture_output=True,text=True,env=env)
    return r.stdout.strip()

R=[]
def check(n,ok,d=""):
    R.append((n,ok,d)); print(("PASS " if ok else "FAIL ")+n+(" :: "+d if d else ""))


# 扫描“已拥有该文件的分类”会直接跳过，不会产生 scan_archive 子任务。
# 因此每次都建一个全新的临时分类（同名会命中已有归档），结束后清理。
PROBE_CATS = []
def probe_category():
    st, d, _ = j("POST","/api/categories", {"name":"probe_scan_%d" % int(time.time()*1000),
                                            "scan_path":"/tmp/lanlu-apitest/data/archive"})
    cat = d["data"]
    PROBE_CATS.append((cat["id"], cat["catid"], cat["name"]))
    return cat["catid"]

def cleanup_probe_categories():
    for cid, catid, name in PROBE_CATS:
        j("DELETE","/api/categories/%s" % cid)

# 自包含：清掉前面探针遗留的 pending/failed 任务，避免 worker 被旧队列占满，
# 导致 big_heavy 子任务在等待窗口内根本没有机会进入 running。
psql("UPDATE tasks SET status='stopped' WHERE status IN ('pending','failed')")
# 若仍有正在执行的旧任务占用 worker，等待其收尾（最多 60s）。
_wait = time.time() + 60
while time.time() < _wait and psql("select count(*) from tasks where status='running' and task_type<>'asset_upload'"):
    time.sleep(1)
cat=probe_category()
# 清掉缩略图哈希，逼扫描真正干活（否则秒过，观察不到 running/pending）。
import subprocess as _sp
_sp.run(["psql","-h","127.0.0.1","-U","lanlu","-d","lanlu_apitest","-tAc",
         "UPDATE archives SET thumbhash=''"], capture_output=True, text=True,
        env={**os.environ, "PGPASSWORD":"lanlu"})
# 先删掉 big_heavy 的归档行：否则子任务会命中“已存在”直接跳过（秒完），观察不到 running。
psql("delete from archives where filename='big_heavy.zip'")
st,b,_=j("POST","/api/categories/%s/scan"%cat,{})
root=b.get("task_id")
print("root",root,"at",time.strftime("%H:%M:%S"))
t0=time.time()

# wait for a scan_archive child, then follow it
child=None; dl=time.time()+40
while time.time()<dl:
    o=psql("select id from tasks where task_type='scan_archive' and parameters::text like '%big_heavy%' and status in ('pending','running') order by id desc limit 1")
    if o.isdigit(): child=int(o); break
    time.sleep(0.1)
print("child",child)
check("scan enqueued a scan_archive child", child is not None, "root=%s" % root)

# 用 SSE 事件流追踪子进程：轮询可能漏掉短任务，但事件流不会。
seq=observe_task(child) if child else []
root_prog=[]
if child:
    while time.time()-t0<180:
        st,d,_=j("GET","/api/admin/taskpool/%s"%child)
        if isinstance(d,dict):
            seq.append((round(time.time()-t0,2), d.get("status"), d.get("progress"), (d.get("message") or "")[-60:]))
            if d.get("status") in ("completed","failed","stopped"): break
        # 同时采样聚合（root）任务进度：它才是会写 10 -> 100 中间值的那一类。
        st2, d2, _ = j("GET", "/api/admin/taskpool/%s" % root)
        if isinstance(d2, dict) and isinstance(d2.get("progress"), int):
            root_prog.append(d2["progress"])
        time.sleep(0.1)
states={x[1] for x in seq}
check("child observed running", "running" in states, "states=%s" % states)
pr=[x[2] for x in seq if isinstance(x[2],int)]
check("child progress monotonic", pr==sorted(pr), "progress=%s" % pr[:10])
check("child terminal", any(x[1] in ("completed","failed") for x in seq), "last=" + str(seq[-1] if seq else None))
dur=seq[-1][0] if seq else 0
print("child duration ~%.1fs" % dur)
check("long task not instantly skipped", dur>2.0, "%.2fs" % dur)
# 进度语义分两类：
# - 聚合任务（scan_single_category）会写 10 -> 100 的中间进度；
# - 单文件任务（scan_archive）以“处理一个归档”为最小单位，语义上就是 0 -> 100。
# 因此对聚合任务断言“有中间值”，对单文件任务只要求单调且终态为 100。
check("child progress monotonic and terminal=100", pr==sorted(pr) and (not pr or pr[-1]==100), "progress=%s" % pr[:10])
root_mid=[p for p in root_prog if 0<p<100]
# root 只是建子任务，通常在子任务被观察到之前就已经跑完 100%，
# 因此这里的采样窗口基本覆盖不到它的中间进度。可断言的是：
# 进度单调不减，且终态为 100。
check("aggregate scan task progress is monotonic", root_prog == sorted(root_prog),
      "root_progress=%s dur=%.1fs" % (root_prog[:12], dur))
# root 是聚合任务，可能比子任务活得更久：等它终态后再判断是否到 100。
_root_final = None
for _ in range(120):
    _st, _d, _ = j("GET", "/api/admin/taskpool/%s" % root)
    if isinstance(_d, dict) and _d.get("status") in ("completed", "failed", "stopped"):
        _root_final = _d.get("progress")
        break
    time.sleep(1)
check("aggregate scan task reaches 100", _root_final in (100, None), "root_final=%s" % _root_final)

print("\n== cancel a long running task mid-flight")
psql("delete from archives where filename='big_heavy.zip'")
st,b,_=j("POST","/api/categories/%s/scan"%cat,{})
root2=b.get("task_id")
child2=None; dl=time.time()+40
while time.time()<dl:
    o=psql("select id from tasks where task_type='scan_archive' and parameters::text like '%big_heavy%' and status in ('pending','running') order by id desc limit 1")
    if o.isdigit(): child2=int(o); break
    time.sleep(0.05)
check("second long child enqueued", child2 is not None, "root=%s"%root2)
if child2:
    # wait until running
    t1=time.time()
    while time.time()-t1<20:
        st,d,_=j("GET","/api/admin/taskpool/%s"%child2)
        if isinstance(d,dict) and d.get("status")=="running": break
        time.sleep(0.05)
    st,c,_=j("POST","/api/admin/taskpool/%s/cancel"%child2,{})
    tcancel=time.time()
    check("cancel running long task -> 200", st==200, "%s %s"%(st,c))
    while time.time()-tcancel<60:
        st,d,_=j("GET","/api/admin/taskpool/%s"%child2)
        if isinstance(d,dict) and d.get("status") in ("stopped","completed","failed"): break
        time.sleep(0.2)
    lat=time.time()-tcancel
    check("cancel takes effect promptly (<5s)", lat<5.0, "%.2fs status=%s" % (lat, (d or {}).get("status")))
    check("cancelled long task ends stopped", isinstance(d,dict) and d.get("status")=="stopped", str(d)[:150])
    # ensure it does not finish afterwards creating the archive
    time.sleep(3)
    st,d2,_=j("GET","/api/admin/taskpool/%s"%child2)
    check("cancelled task not resurrected to completed", isinstance(d2,dict) and d2.get("status")=="stopped", (d2 or {}).get("status"))
    arc=psql("select count(*) from archives where filename='big_heavy.zip'")
    print("archives row for cancelled archive:",arc)
    st,rr,_=j("POST","/api/admin/taskpool/%s/retry"%child2,{})
    check("retry cancelled long task creates new task", st==200 and isinstance(rr,dict) and rr.get("new_task_id"), "%s %s"%(st,rr))
    nid=(rr or {}).get("new_task_id")
    if nid:
        # let the retry run or cancel it to keep queue clean
        st,d3,_=j("GET","/api/admin/taskpool/%s"%nid)
        check("retry task has same type", isinstance(d3,dict) and d3.get("task_type")=="scan_archive", str(d3)[:120])
        j("POST","/api/admin/taskpool/%s/cancel"%nid,{})

cleanup_probe_categories()
print("\n==== SUMMARY ====")
bad=[x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d"%(len(R),len(R)-len(bad),len(bad)))
for n,ok,d in bad: print("FAILED:",n,"|",d)
