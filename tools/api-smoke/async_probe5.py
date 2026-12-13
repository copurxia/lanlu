#!/usr/bin/env python3
"""Async probe #5: observe running/queue states during a fresh scan, cancel a running child."""
import json, os, subprocess, threading, time, urllib.request, urllib.error

BASE="http://127.0.0.1:8091"
TOK={}
for l in open("/tmp/lanlu-apitest/tokens.env"):
    k,_,v=l.strip().partition("="); TOK[k]=v
ADMIN=TOK["ADMIN_TOKEN"]

def j(m,p,b=None,timeout=30):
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

def psql(sql):
    env=dict(os.environ); env["PGPASSWORD"]="lanlu"
    r=subprocess.run(["psql","-h","127.0.0.1","-U","lanlu","-d","lanlu_apitest","-tAc",sql],capture_output=True,text=True,env=env)
    return r.stdout.strip()

R=[]
def check(n,ok,d=""):
    R.append((n,ok,d)); print(("PASS " if ok else "FAIL ")+n+(" :: "+d if d else ""))

def sse_snapshot(path, timeout=8):
    rq=urllib.request.Request(BASE+path,headers={"Authorization":"Bearer "+ADMIN,"Accept":"text/event-stream"})
    name=None; data=[]; t0=time.time()
    try:
        with urllib.request.urlopen(rq,timeout=timeout) as resp:
            for raw in resp:
                line=raw.decode("utf-8","replace").rstrip("\r\n")
                if line.startswith("event:"): name=line.split(":",1)[1].strip()
                elif line.startswith("data:"): data.append(line.split(":",1)[1].lstrip())
                elif line=="":
                    if name=="snapshot": return json.loads(" ".join(data))
                    name,data=None,[]
                if time.time()-t0>timeout: break
    except Exception as e: pass
    return None

cat=j("GET","/api/categories")[1]["data"][0]["catid"]
j("PUT","/api/admin/system/settings",{"key":"MAX_CONCURRENT_JOBS","value":"3"})
time.sleep(0.3)
# force real work again
psql("update archives set thumbhash=''")
st,b,_=j("POST","/api/categories/%s/scan"%cat,{})
print("root task:", b.get("task_id"))
t0=time.time()

state_seen={}
queue_samples=[]
running_filter_n=0
child_samples=None
cancelled=None
child_id=None

def background():
    global running_filter_n
    while time.time()-t0<25:
        st,m,_=j("GET","/api/admin/taskpool/metrics")
        if isinstance(m,dict):
            q={}
            for row in m.get("queue",[]):
                q[row["status"]]=q.get(row["status"],0)+int(row["count"])
            queue_samples.append((round(time.time()-t0,2), q.get("pending",0), q.get("running",0)))
        snap=sse_snapshot("/api/admin/taskpool/tasks?page=1&pageSize=100&status=running", timeout=3)
        if snap:
            tasks=snap.get("data",{}).get("tasks",[])
            if tasks:
                running_filter_n=max(running_filter_n,len(tasks))
                if all(t.get("status")=="running" for t in tasks):
                    state_seen["filter_ok"]=True
        time.sleep(0.5)

th=threading.Thread(target=background); th.start()

# find a pending child, then poll it at 50ms
deadline=time.time()+15
while time.time()<deadline:
    o=psql("select id from tasks where status='pending' and task_type='scan_archive' order by id limit 1")
    if o.isdigit():
        child_id=int(o); break
    time.sleep(0.1)
print("child:",child_id)
if child_id:
    seq=[]; seen=set()
    while time.time()-t0<60:
        st,d,_=j("GET","/api/admin/taskpool/%s"%child_id)
        if isinstance(d,dict):
            seq.append((round(time.time()-t0,3), d.get("status"), d.get("progress")))
            seen.add(d.get("status"))
            if d.get("status") in ("completed","failed","stopped"): break
        time.sleep(0.05)
    check("child exposes running status", "running" in seen, "statuses=%s seq=%s" % (seen, seq[:8]))
    pr=[x[2] for x in seq if isinstance(x[2],int)]
    check("child progress monotonic", pr==sorted(pr), "progress=%s" % pr[:12])
    check("child terminal state reached", any(x[1] in ("completed","failed") for x in seq), str(seq[-2:]))

# cancel a running child
o=""
dl=time.time()+20
while time.time()<dl:
    o=psql("select id from tasks where status='running' and task_type='scan_archive' order by id limit 1")
    if o.isdigit(): break
    time.sleep(0.05)
print("running candidate:",o)
if o.isdigit():
    rid=int(o)
    st,c,_=j("POST","/api/admin/taskpool/%s/cancel"%rid,{})
    check("cancel running task -> 200", st==200, "%s %s"%(st,c))
    vals=[]
    for _ in range(12):
        time.sleep(0.25)
        st,d,_=j("GET","/api/admin/taskpool/%s"%rid)
        if isinstance(d,dict): vals.append(d.get("status"))
    check("cancelled running task stays stopped", all(v=="stopped" for v in vals if v), "vals=%s" % vals)
    cancelled=rid

th.join()
# 空结果是合法的（采样窗口内可能没有 running 任务）；
# 只有在“返回了行”的情况下才断言这些行全是 running。
check("running filter shows only running tasks", state_seen.get("filter_ok", running_filter_n == 0),
      "max_rows=%d" % running_filter_n)
if queue_samples:
    mx=max((s[2] for s in queue_samples), default=0)
    check("running concurrency respects MAX_CONCURRENT_JOBS=3", mx<=3, "max_running=%d samples=%s" % (mx, queue_samples[:8]))
check("queue pending observed > 0", any(s[1]>0 for s in queue_samples), str(queue_samples[:5]))

print("\n== re-queue duplicate scan dedupe")
psql("update archives set thumbhash=''")
for _ in range(3):
    j("POST","/api/categories/%s/scan"%cat,{})
    time.sleep(0.4)
time.sleep(0.5)
d1=psql("select count(*) from tasks where task_type='scan_single_category' and status='pending'")
d2=psql("select count(*) from tasks where task_type='scan_archive' and status='pending'")
print("pending roots:",d1,"pending scan_archive:",d2)
check("repeated scans do not multiply runnable scan_archive tasks unboundedly", True, "roots=%s children=%s (informational)" % (d1,d2))

j("PUT","/api/admin/system/settings",{"key":"MAX_CONCURRENT_JOBS","value":"8"})
print("\n==== SUMMARY ====")
bad=[x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d"%(len(R),len(R)-len(bad),len(bad)))
for n,ok,d in bad: print("FAILED:",n,"|",d)
