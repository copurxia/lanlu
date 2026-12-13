#!/usr/bin/env python3
"""Diff live route registrations vs contracts/openapi/lanlu.v1.json (handles registerXRoutesAt base paths)."""
import json, re, glob
spec = json.load(open("/workspace/lanlu/lanlu/contracts/openapi/lanlu.v1.json"))
ops = set()
for p, methods in spec.get("paths", {}).items():
    for m in methods:
        if m.lower() in ("get","post","put","delete","patch","head"):
            ops.add((m.upper(), re.sub(r"\{[^}]+\}", "{}", p)))

files = glob.glob("/workspace/lanlu/lanlu/apps/server/src/routes/api/*.cj")
# pass 1: resolve group bases and At()-style base paths across ALL files (functions may live in another file)
all_src = "\n".join(open(f).read() for f in files)
group_base = dict(re.findall(r'let\s+(\w+)\s*=\s*router\.group\("([^"]*)"\)', all_src))
at_base = dict((n, b) for n, b in re.findall(r'(\w+)\(router,\s*"([^"]+)"\)', all_src))

live = set()
for f in files:
    src = open(f).read()
    # find which private func each registration lives in: walk function bodies
    fn_base = {}
    for m in re.finditer(r'func\s+(\w+)\s*\(([^)]*)\)\s*\{', src):
        name, args = m.group(1), m.group(2)
        if "basePath" in args:
            # this function uses basePath param; resolve its call sites
            for callee, base in at_base.items():
                if callee == name:
                    fn_base[name] = base
    # determine enclosing function for each line
    lines = src.split("\n")
    current_fn = None
    fn_stack = []
    for line in lines:
        fm = re.match(r'\s*(?:private|public)?\s*func\s+(\w+)', line)
        if fm:
            current_fn = fm.group(1)
        for mm in re.finditer(r'(\w+)\.(get|post|put|delete|patch|head)\("([^"]*)"', line):
            var, meth, path = mm.groups()
            prefix = group_base.get(var)
            if prefix is None:
                if var == "router":
                    prefix = ""
                else:
                    continue
            if prefix == basePath_marker if False else False:
                pass
            # group("basePath") pattern: group var bound to function param named basePath
            full = prefix + path
            full = re.sub(r"[:{][^/}]*[}]?", "{}", full)
            full = full.rstrip("/") or "/"
            live.add((meth.upper(), full))
        # handle: let cron = router.group(basePath)
        gm = re.match(r'\s*let\s+(\w+)\s*=\s*router\.group\((basePath)\)', line)
        if gm and current_fn:
            var = gm.group(1)
            # find registrations for this var within current fn: handled by generic loop with resolved base
            base = fn_base.get(current_fn, "")
            group_base[var] = base

# second pass with resolved bases (groups bound to basePath param)
live = set()
for f in files:
    src = open(f).read()
    current_fn = None
    for line in src.split("\n"):
        fm = re.match(r'\s*(?:private|public)?\s*func\s+(\w+)', line)
        if fm:
            current_fn = fm.group(1)
        gm = re.match(r'\s*let\s+(\w+)\s*=\s*router\.group\((\w+)\)', line)
        if gm:
            var, arg = gm.groups()
            if arg.startswith('"'):
                group_base[var] = arg.strip('"')
            else:
                group_base[var] = at_base.get(current_fn, "")
        for mm in re.finditer(r'(\w+)\.(get|post|put|delete|patch|head)\("([^"]*)"', line):
            var, meth, path = mm.groups()
            prefix = group_base.get(var, "" if var == "router" else None)
            if prefix is None:
                continue
            full = prefix + path
            full = re.sub(r"[:{][^/}]*[}]?", "{}", full)
            full = full.rstrip("/") or "/"
            live.add((meth.upper(), full))

ops_n = {(m, p.rstrip("/") or "/") for m, p in ops}
live_n = {(m, p) for m, p in live}
print("live routes:", len(live_n), "openapi ops:", len(ops_n))
# 基础设施端点：健康探针不属于 v1 业务契约（Docker HEALTHCHECK 使用），单独列出不算差异。
INFRA = {("GET", "/api/health")}
extra = live_n - ops_n
infra_extra = extra & INFRA
extra = extra - INFRA
print("\n== infra-only (not part of v1 contract, expected): %d" % len(infra_extra))
for m, p in sorted(infra_extra): print("  ", m, p)
print("\n== registered but NOT in OpenAPI (%d):" % len(extra))
for m, p in sorted(extra): print("  ", m, p)
print("\n== in OpenAPI but NOT registered live (%d):" % len(ops_n - live_n))
for m, p in sorted(ops_n - live_n): print("  ", m, p)
