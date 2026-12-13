#!/usr/bin/env python3
"""Async probe #4: child task lifecycle at 50ms, running filter, cancel running child, lease/stuck check."""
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

def psql(sql):
    env=dict(os.environ); env["PGPASSWORD"]="lanlu"
    out=subprocess.run(["psql","-h","127.0.0.1","-U","lanlu","-d","lanlu_apitest","-tAc",sql],capture_output=True,text=True,env=env)
    return out.stdout.strip(), out.stderr.strip()

R=[]
def check(n,ok,d=""):
    R.append((n,ok,d)); print(("PASS " if ok else "FAIL ")+n+(" :: "+d if d else ""))

def sse_snapshot(path, timeout=8):
    r=urllib.request.Request(BASE+path,headers={"Authorization":"Bearer "+ADMIN,"Accept":"text/event-stream"})
    name=None; data=[]; t0=time.time()
    try:
        with urllib.request.urlopen(r,timeout=timeout) as resp:
            for raw in resp:
                line=raw.decode("utf-8","replace").rstrip("\r\n")
                if line.startswith("event:"): name=line.split(":",1)[1].strip()
                elif line.startswith("data:"): data.append(line.split(":",1)[1].lstrip())
                elif line=="":
                    if name=="snapshot": return json.loads(" ".join(data))
                    name,data=None,[]
                if time.time()-t0>timeout: break
    except Exception as e: print("sse err",e)
    return None

print("== running filter snapshot")
snap=sse_snapshot("/api/admin/taskpool/tasks?page=1&pageSize=100&status=running")
tasks=(snap or {}).get("data",{}).get("tasks",[])
print("running tasks:", [(t.get("id"),t.get("task_type"),t.get("status")) for t in tasks][:10])
check("running filter returns running tasks", all(t.get("status")=="running" for t in tasks), "n=%d" % len(tasks))

print("\n== pick a fresh pending child and poll at 50ms")
out,_=psql("select id from tasks where status='pending' and task_type='scan_archive' order by id limit 1")
cid=int(out) if out.isdigit() else None
print("child id",cid)
if cid:
    seq=[]; t0=time.time(); seen=set()
    while time.time()-t0<60:
        st,d,_=j("GET","/api/admin/taskpool/%s"%cid)
        if isinstance(d,dict):
            key=(d.get("status"),d.get("progress"),d.get("phase"))
            seq.append((round(time.time()-t0,3),)+key)
            seen.add(d.get("status"))
            if d.get("status") in ("completed","failed","stopped"): break
        time.sleep(0.05)
    check("child task exposes running status", "running" in seen, "statuses=%s seq_head=%s" % (seen, seq[:6]))
    check("child progress advances monotonically", [x[2] for x in seq]==sorted([x[2] for x in seq]), "progress_vals=%s" % [x[2] for x in seq][:12])
    check("child terminal", "completed" in seen or "failed" in seen, str(seq[-3:]))

print("\n== cancel a RUNNING child task")
out,_=psql("select id from tasks where status='running' and task_type='scan_archive' order by id limit 1")
rid=int(out) if out.isdigit() else None
print("running id",rid)
if rid:
    st,c,_=j("POST","/api/admin/taskpool/%s/cancel"%rid,{})
    check("cancel running -> 200", st==200, "%s %s"%(st,c))
    vals=[]
    for _ in range(20):
        st,d,_=j("GET","/api/admin/taskpool/%s"%rid)
        if isinstance(d,dict): vals.append(d.get("status"))
        time.sleep(0.25)
    check("cancelled running stays stopped (no resurrection)", all(v=="stopped" for v in vals if v), "vals=%s" % vals[:10])
    out2,_=psql("select status,coalesce(completed_at,'') from tasks where id=%d" % rid)
    print("db row:",out2)
else:
    print("no running scan_archive task at this moment")

print("\n== duplicate work: same archive enqueued multiple times?")
out,_=psql("select arcid_hint, count(*) from (select parameters->>'arcid' as arcid_hint from tasks where task_type='scan_archive' and status='pending') s group by 1 order by 2 desc limit 5")
print("pending scan_archive by arcid:", out.replace("\n"," | "))
out2,_=psql("select count(*) from tasks where task_type in ('scan_archive','generate_thumbnail') and status='pending'")
print("pending scan tasks:",out2)

print("\n== stuck lease detection (running older than 120s lease)")
out,_=psql("select id, task_type, started_at, lease_expires_at from tasks where status='running' and started_at < now() - interval '2 minutes'")
check("no running task beyond lease window", out=="", "rows=%s" % (out or "none"))

print("\n== backlog drains")
t0=time.time(); last=None
while time.time()-t0<240:
    st,m,_=j("GET","/api/admin/taskpool/metrics")
    q={}
    for row in m.get("queue", []):
        q[row["status"]] = q.get(row["status"], 0) + int(row["count"])
    pend=q.get("pending",0)
    if last!=pend: last=pend
    if pend==0: break
    time.sleep(5)
check("backlog drains to zero", last==0, "final_pending=%s in %.0fs" % (last,time.time()-t0))

print("\n==== SUMMARY ====")
bad=[x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d"%(len(R),len(R)-len(bad),len(bad)))
for n,ok,d in bad: print("FAILED:",n,"|",d)
