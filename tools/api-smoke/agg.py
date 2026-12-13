#!/usr/bin/env python3
"""Aggregate TSV results from all bash suites into one summary."""
import glob, collections
rows=[]
for f in glob.glob("/tmp/lanlu-apitest/api-tests/results*.tsv"):
    for line in open(f):
        p=line.rstrip("\n").split("\t")
        if len(p)>=7: rows.append(p)
print("total",len(rows),"pass",sum(1 for r in rows if r[0]=="OK"),"fail",sum(1 for r in rows if r[0]=="FAIL"))
lat=[float(r[5]) for r in rows if r[0]=="OK"]
lat.sort()
if lat:
    import statistics
    print("latency ms: p50=%.1f p95=%.1f max=%.1f" % (statistics.median(lat)*1000, lat[int(len(lat)*.95)-1]*1000, lat[-1]*1000))
by=collections.Counter(r[6] for r in rows if r[0]=="FAIL")
for k,v in by.items(): print("FAIL",v,k)
