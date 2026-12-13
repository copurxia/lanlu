#!/usr/bin/env python3
"""Latency baseline + concurrency smoke for hot endpoints; contract coverage check."""
import json, time, statistics, urllib.request, urllib.error, threading, os
B="http://127.0.0.1:8091"
T={}
for l in open("/tmp/lanlu-apitest/tokens.env"):
    k,_,v=l.strip().partition("="); T[k]=v
A=T["ADMIN_TOKEN"]

def call(m,p,body=None,tok=None,timeout=60):
    d=json.dumps(body).encode() if body is not None else None
    h={"Authorization":"Bearer "+(tok or A)}
    if d: h["Content-Type"]="application/json"
    r=urllib.request.Request(B+p,data=d,headers=h,method=m)
    t0=time.time()
    try:
        with urllib.request.urlopen(r,timeout=timeout) as x:
            raw=x.read(); return x.status,raw,time.time()-t0
    except urllib.error.HTTPError as e:
        return e.code,e.read(),time.time()-t0

def bench(label, path, n=20, tok=None):
    ts=[]
    for i in range(n):
        st,raw,dt=call("GET",path,tok=tok)
        ts.append(dt*1000)
    ts.sort()
    p50=statistics.median(ts); p95=ts[int(len(ts)*0.95)-1]
    print("%-42s n=%d p50=%6.1fms p95=%6.1fms max=%6.1fms" % (label,n,p50,p95,ts[-1]))
    return p50,p95

print("== latency baseline (306 archives)")
bench("/api/info","/api/info")
bench("/api/search?pageSize=20","/api/search?pageSize=20")
bench("/api/search?pageSize=100","/api/search?pageSize=100")
bench("/api/search?filter=synth&pageSize=20","/api/search?filter=synth&pageSize=20")
bench("/api/tags","/api/tags")
bench("/api/tags/cloud","/api/tags/cloud")
bench("/api/tags/namespaces","/api/tags/namespaces")
bench("/api/archives/metadata x5 (first arc)","/api/archives/%s/metadata" % json.loads(call("GET","/api/search?pageSize=1")[1])["data"][0]["arcid"],n=10)
bench("/api/tankoubons","/api/tankoubons")
bench("/api/categories","/api/categories")
bench("/api/smart_filters","/api/smart_filters")
bench("/api/recommendations?scene=discover","/api/recommendations?scene=discover")
bench("/api/user/stats","/api/user/stats")
bench("/api/user/trend","/api/user/trend")
bench("/api/admin/taskpool/metrics","/api/admin/taskpool/metrics")
bench("/api/admin/system/settings","/api/admin/system/settings")

print("\n== concurrency smoke (40 threads x 20 search reqs)")
errs=[]; lat=[]
def w():
    for _ in range(20):
        try:
            st,raw,dt=call("GET","/api/search?pageSize=20")
            lat.append(dt*1000)
            if st!=200: errs.append(st)
        except Exception as e:
            errs.append(str(e))
ths=[threading.Thread(target=w) for _ in range(40)]
t0=time.time()
for t in ths: t.start()
for t in ths: t.join()
el=time.time()-t0
lat.sort()
print("reqs=%d errors=%d wall=%.2fs rps=%.1f p50=%.1fms p95=%.1fms max=%.1fms" % (len(lat),len(errs),el,len(lat)/el,statistics.median(lat),lat[int(len(lat)*.95)-1],lat[-1]))
if errs: print("errors sample:",errs[:5])

print("\n== contract coverage")
spec=json.load(open("/workspace/lanlu/lanlu/contracts/openapi/lanlu.v1.json"))
paths=set(spec.get("paths",{}).keys())
# enumerate live routes
print("openapi paths:",len(paths))
for p in sorted(paths): print("  ",p)
