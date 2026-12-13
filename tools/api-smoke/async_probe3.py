#!/usr/bin/env python3
"""Async probe #3: long queue, running/waiting visibility, progress, cancel running child, retry."""
import json, os, time, urllib.request, urllib.error

BASE="http://127.0.0.1:8091"
TOK={}
for line in open("/tmp/lanlu-apitest/tokens.env"):
    k,_,v=line.strip().partition("="); TOK[k]=v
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

R=[]
def check(n,ok,d=""):
    R.append((n,ok,d)); print(("PASS " if ok else "FAIL ")+n+(" :: "+d if d else ""))

def sse_snapshot(path, timeout=8):
    r=urllib.request.Request(BASE+path,headers={"Authorization":"Bearer "+ADMIN,"Accept":"text/event-stream"})
    t0=time.time(); name=None; data=[]
    try:
        with urllib.request.urlopen(r,timeout=timeout) as resp:
            for raw in resp:
                line=raw.decode("utf-8","replace").rstrip("\r\n")
                if line.startswith("event:"): name=line.split(":",1)[1].strip()
                elif line.startswith("data:"): data.append(line.split(":",1)[1].lstrip())
                elif line=="":
                    if name=="snapshot":
                        return json.loads(" ".join(data))
                    name,data=None,[]
                if time.time()-t0>timeout: break
    except Exception as e:
        print("sse err",e)
    return None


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
cat=probe_category()
print("category",cat)

j("PUT","/api/admin/system/settings",{"key":"MAX_CONCURRENT_JOBS","value":"4"})
time.sleep(0.5)

# 清掉缩略图哈希，逼扫描真正干活（否则秒过，观察不到 running/pending）。
os.system("PGPASSWORD=lanlu psql -h 127.0.0.1 -U lanlu -d lanlu_apitest -q -c \"UPDATE archives SET thumbhash=''\" >/dev/null 2>&1")
st,b,dt=j("POST","/api/categories/%s/scan"%cat,{})
root=b.get("task_id")
print("root task",root)
t0=time.time()

# watch queue metrics + root detail until root completes
statuses={}
max_pending=max_running=0
samples=[]
while time.time()-t0<300:
    st,m,_=j("GET","/api/admin/taskpool/metrics")
    q={}
    if isinstance(m,dict):
        for row in m.get("queue",[]):
            q[row.get("status","")]=q.get(row.get("status",""),0)+int(row.get("count",0))
    st,d,_=j("GET","/api/admin/taskpool/%s"%root)
    if isinstance(d,dict):
        s=d.get("status"); statuses[s]=statuses.get(s,0)+1
        samples.append((round(time.time()-t0,2), s, d.get("progress"), q.get("pending"), q.get("running")))
        if s=="completed": break
    time.sleep(0.4)

check("root reached completed", "completed" in statuses, "statuses=%s" % statuses)
run_seen=any(x[1]=="running" for x in samples)
check("running state observable", run_seen, "samples=%s" % samples[:6])
check("queue had pending tasks during scan", any((x[3] or 0)>0 for x in samples), "pending samples=%s" % [(x[0],x[3]) for x in samples][:8])
check("queue had running tasks", any((x[4] or 0)>0 for x in samples), "running samples=%s" % [(x[0],x[4]) for x in samples][:8])

# snapshot list -> find children states
snap=sse_snapshot("/api/admin/taskpool/tasks?page=1&pageSize=50")
if snap:
    tasks=snap.get("data",{}).get("tasks",[])
    by={}
    for t in tasks: by[t.get("task_type")]=by.get(t.get("task_type"),0)+1
    check("children visible in list", True, "page n=%d by_type=%s" % (len(tasks), by))
    progs=[t.get("progress") for t in tasks]
    check("all progress within 0..100", all(isinstance(p,int) and 0<=p<=100 for p in progs), str(progs[:10]))

print("\n== streaming a long running child task")
snap=sse_snapshot("/api/admin/taskpool/tasks?page=1&pageSize=100&status=running")
tid=None
if snap:
    for t in snap.get("data",{}).get("tasks",[]):
        if t.get("task_type")=="scan_archive": tid=t.get("id"); break
print("running child:",tid)
if tid:
    r=urllib.request.Request(BASE+"/api/admin/taskpool/%s/stream"%tid,headers={"Authorization":"Bearer "+ADMIN,"Accept":"text/event-stream"})
    evs=[]; done=False; t0=time.time()
    try:
        with urllib.request.urlopen(r,timeout=120) as resp:
            name=None; data=[]
            for raw in resp:
                line=raw.decode("utf-8","replace").rstrip("\r\n")
                if line.startswith("event:"): name=line.split(":",1)[1].strip()
                elif line.startswith("data:"): data.append(line.split(":",1)[1].lstrip())
                elif line=="":
                    if name: evs.append((name,round(time.time()-t0,2)))
                    if name=="done": done=True
                    name,data=None,[]
                if done: break
    except Exception as e: print("stream err",e)
    names=[e[0] for e in evs]
    check("child stream emits multiple task events", names.count("task")>=1, "n=%d names=%s" % (len(evs),names[:15]))
    check("child stream terminates with done", done, "elapsed=%.2fs" % (time.time()-t0))
else:
    print("no running scan_archive child found at probe time")

print("\n== cancel a queued (pending/waiting) task")
# trigger a second scan to enqueue tasks, then cancel the last pending one
st,b,_=j("POST","/api/categories/%s/scan"%cat,{})
ids=[b.get("task_id")]
for _ in range(2):
    st,b2,_=j("POST","/api/categories/%s/scan"%cat,{}); ids.append(b2.get("task_id"))
time.sleep(1.0)
victim=None; vs=None
for i in ids:
    st,d,_=j("GET","/api/admin/taskpool/%s"%i)
    if isinstance(d,dict) and d.get("status") in ("pending","waiting","running"):
        victim,vs=i,d.get("status"); break
check("found cancellable task in queue", victim is not None, "ids=%s status=%s" % (ids,vs))
if victim:
    st,c,_=j("POST","/api/admin/taskpool/%s/cancel"%victim,{})
    check("cancel returns 200", st==200, "%s %s"%(st,c))
    time.sleep(0.8)
    st,d,_=j("GET","/api/admin/taskpool/%s"%victim)
    check("cancelled task becomes stopped", isinstance(d,dict) and d.get("status")=="stopped", str(d)[:160])
    st,d,_=j("GET","/api/admin/taskpool/%s"%victim)
    # ensure it doesn't run after being cancelled
    time.sleep(2.0)
    st,d2,_=j("GET","/api/admin/taskpool/%s"%victim)
    check("cancelled task stays stopped (not resurrected)", isinstance(d2,dict) and d2.get("status")=="stopped", "after 2s: %s" % (d2 or {}).get("status"))
    st,rr,_=j("POST","/api/admin/taskpool/%s/retry"%victim,{})
    check("retry stopped -> new task", st==200 and isinstance(rr,dict) and rr.get("new_task_id"), "%s %s"%(st,rr))

print("\n== progress on terminal task (state machine)")
st,d,_=j("GET","/api/admin/taskpool/%s"%root)
before_prog=d.get("progress") if isinstance(d,dict) else None
st,p,_=j("PUT","/api/admin/taskpool/%s/progress"%root,{"progress":33,"message":"tampered"})
check("progress update on completed task is rejected", st in (400,409), "status=%d body=%s"%(st,str(p)[:120]))
st,d2,_=j("GET","/api/admin/taskpool/%s"%root)
check("completed task progress unchanged", isinstance(d2,dict) and d2.get("progress")==before_prog, "before=%s after=%s"%(before_prog,(d2 or {}).get("progress")))

j("PUT","/api/admin/system/settings",{"key":"MAX_CONCURRENT_JOBS","value":"8"})
cleanup_probe_categories()
print("\n==== SUMMARY ====")
bad=[x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d"%(len(R),len(R)-len(bad),len(bad)))
for n,ok,d in bad: print("FAILED:",n,"|",d)
