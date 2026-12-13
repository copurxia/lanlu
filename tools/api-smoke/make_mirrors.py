#!/usr/bin/env python3
"""Build local bare mirrors for every git dependency in cjpm.lock and wire git insteadOf rules."""
import os, re, subprocess, shutil, sys, glob

lock = "/workspace/lanlu/lanlu/apps/server/cjpm.lock"
text = open(lock).read()
deps = []
for m in re.finditer(r'([\w-]+)\s*=\s*\{git\s*=\s*"([^"]+)"\s*,\s*commitId\s*=\s*"([^"]+)"(?:\s*,\s*branch\s*=\s*"([^"]+)")?', text):
    deps.append({"name": m.group(1), "url": m.group(2), "sha": m.group(3), "branch": m.group(4) or "HEAD"})
print("deps in lock:", len(deps))

CACHES = ["/root/.cjpm/git", "/workspace/.cjpm/git"]
MR = "/tmp/cjpm-mirror"
os.makedirs(MR, exist_ok=True)

def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)

subprocess.run(["git", "config", "--global", "--add", "safe.directory", "*"], check=False)

ok = 0
missing = []
for d in deps:
    src = None
    for c in CACHES:
        p = os.path.join(c, d["name"], d["sha"])
        if os.path.isdir(os.path.join(p, ".git")):
            src = p; break
    if not src:
        missing.append(d["name"]); continue
    mirror = os.path.join(MR, d["name"] + ".git")
    if not os.path.isdir(mirror):
        r = run(["git", "clone", "--mirror", src, mirror])
        if r.returncode != 0:
            print("clone failed", d["name"], r.stderr[-200:]); missing.append(d["name"]); continue
    # make sure the pinned commit and branch ref exist
    run(["git", "-C", mirror, "fetch", "--update-head-ok", src, "+refs/heads/*:refs/heads/*"])
    run(["git", "-C", mirror, "update-ref", "refs/heads/%s" % d["branch"], d["sha"]])
    if d["branch"] == "HEAD":
        run(["git", "-C", mirror, "symbolic-ref", "HEAD", "refs/heads/main"])
    else:
        run(["git", "-C", mirror, "symbolic-ref", "HEAD", "refs/heads/%s" % d["branch"]])
    # insteadOf: url -> mirror
    run(["git", "config", "--global", "--replace-all", "url.%s.insteadOf" % mirror, d["url"]])
    ok += 1

print("mirrors ready:", ok, "missing:", missing)

# sanity: ls-remote through the rewrite
for d in deps[:3]:
    r = run(["git", "ls-remote", d["url"], d["branch"] if d["branch"] != "HEAD" else "HEAD"])
    print(d["name"], "->", (r.stdout.strip().split("\n")[0] if r.stdout.strip() else r.stderr.strip()[-120:]))
