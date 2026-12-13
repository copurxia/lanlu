#!/usr/bin/env python3
"""Endpoint coverage matrix: call every operation in contracts/openapi/lanlu.v1.json once."""
import json, re, socket, urllib.request, urllib.error, time, collections

BASE = "http://127.0.0.1:8091"
TOK = {}
for line in open("/tmp/lanlu-apitest/tokens.env"):
    k, _, v = line.strip().partition("=")
    TOK[k] = v
ADMIN = TOK.get("ADMIN_TOKEN", "")
NORMAL = TOK.get("NORMAL_TOKEN", "")
STALE_ADMIN, STALE_NORMAL = ADMIN, NORMAL

spec = json.load(open("/workspace/lanlu/lanlu/contracts/openapi/lanlu.v1.json"))

def sse_call(method, path, token, read_seconds=3.0):
    """SSE endpoints never complete: read headers + a bounded slice of the stream."""
    s = socket.create_connection(("127.0.0.1", 8091), timeout=5)
    req = "%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n" % (method, path)
    if token: req += "Authorization: Bearer %s\r\n" % token
    req += "Accept: text/event-stream\r\n\r\n"
    t0 = time.time()
    s.sendall(req.encode())
    buf = b""
    s.settimeout(1.0)
    while time.time() - t0 < read_seconds:
        try:
            chunk = s.recv(65536)
            if not chunk: break
            buf += chunk
        except socket.timeout:
            continue
    try: s.close()
    except Exception: pass
    status = 0
    m = re.match(rb"HTTP/1\.1 (\d+)", buf)
    if m: status = int(m.group(1))
    return status, buf, time.time() - t0

def call(method, path, token=None, body=None, timeout=40):
    if "taskpool/tasks" in path or path.endswith("/stream"):
        return sse_call(method, path, token)
    data = None
    h = {}
    if token: h["Authorization"] = "Bearer " + token
    if body is not None:
        data = json.dumps(body).encode(); h["Content-Type"] = "application/json"
    rq = urllib.request.Request(BASE + path, data=data, headers=h, method=method)
    t0 = time.time()
    try:
        with urllib.request.urlopen(rq, timeout=timeout) as resp:
            raw = resp.read()
            return resp.status, raw, time.time() - t0
    except urllib.error.HTTPError as e:
        return e.code, e.read(), time.time() - t0
    except Exception as e:
        return 0, str(e).encode(), time.time() - t0

def get_json(method, path, token=ADMIN):
    st, raw, dt = call(method, path, token)
    try: return st, json.loads(raw), raw
    except Exception: return st, None, raw

# live sample ids
def first_archive():
    st, js, _ = get_json("GET", "/api/search?pageSize=1")
    return js["data"][0]["arcid"] if js and js.get("data") else "NOPE"
ARC = first_archive()
st, cats, _ = get_json("GET", "/api/categories")
CAT = cats["data"][0]["catid"] if cats and cats.get("data") else "CAT_NOPE"
st, tks, raw = get_json("GET", "/api/tankoubons")
TANK = ""
if isinstance(tks, dict):
    for key in ("result", "data"):
        if isinstance(tks.get(key), list) and tks[key]:
            TANK = tks[key][0].get("id", ""); break
st, tags, raw = get_json("GET", "/api/tags")
TAG = ""
if isinstance(tags, dict):
    lst = tags.get("data") if isinstance(tags.get("data"), list) else None
    if lst: TAG = str(lst[0].get("id"))
st, sfs, _ = get_json("GET", "/api/admin/smart_filters")
SF = ""
if isinstance(sfs, dict):
    lst = sfs.get("items") or (sfs.get("data") or {}).get("items") if isinstance(sfs.get("data"), dict) else sfs.get("data")
    if isinstance(lst, list) and lst: SF = str(lst[0].get("id"))
st, crons, raw = get_json("GET", "/api/admin/cron/tasks")
CRON = ""
try:
    cj = json.loads(raw)
    lst = cj.get("tasks") or cj.get("data") or []
    if isinstance(lst, list) and lst: CRON = str(lst[0].get("id"))
except Exception: pass
st, tasks, raw = get_json("GET", "/api/admin/taskpool/999999999")
TASK = "1"

SAMPLES = {
    "id": ["1", "999999999"],
}
def sub(path):
    p = path
    p = p.replace("{id}", "1")
    return p

# per-path overrides: (method, path template) -> (path, body, token, expect_not)
PLAN = {
    ("GET", "/api/archives/{id}/metadata"): (f"/api/archives/{ARC}/metadata", None, ADMIN),
    ("PUT", "/api/archives/{id}/metadata"): (f"/api/archives/{ARC}/metadata", {"title": "cov"}, ADMIN),
    ("DELETE", "/api/archives/{id}"): (f"/api/archives/NOPE_COV", None, ADMIN),
    ("GET", "/api/archives/{id}/files"): (f"/api/archives/{ARC}/files", None, ADMIN),
    ("GET", "/api/archives/{id}/tankoubons"): (f"/api/archives/{ARC}/tankoubons", None, ADMIN),
    ("GET", "/api/archives/{id}/download/parts"): (f"/api/archives/{ARC}/download/parts", None, ADMIN),
    ("GET", "/api/archives/{id}/download"): (f"/api/archives/{ARC}/download", None, ADMIN),
    ("GET", "/api/archives/{id}/page"): (f"/api/archives/{ARC}/page?path=001.jpg", None, ADMIN),
    ("HEAD", "/api/archives/{id}/page"): (f"/api/archives/{ARC}/page?path=001.jpg", None, ADMIN),
    ("GET", "/api/archives/{id}/cover"): (f"/api/archives/{ARC}/cover", None, ADMIN),
    ("PUT", "/api/archives/{id}/isnew"): (f"/api/archives/{ARC}/isnew", {"isnew": True}, ADMIN),
    ("DELETE", "/api/archives/{id}/isnew"): (f"/api/archives/{ARC}/isnew", None, ADMIN),
    ("PUT", "/api/archives/{id}/progress/{page}"): (f"/api/archives/{ARC}/progress/1", {}, ADMIN),
    ("PUT", "/api/archives/{id}/favorite"): (f"/api/archives/{ARC}/favorite", {}, ADMIN),
    ("DELETE", "/api/archives/{id}/favorite"): (f"/api/archives/{ARC}/favorite", None, ADMIN),
    ("GET", "/api/assets/{id}"): ("/api/assets/1", None, ADMIN),
    ("GET", "/api/auth/avatar/{username}"): ("/api/auth/avatar/admin", None, None),
    ("DELETE", "/api/auth/webauthn/credentials/{id}"): ("/api/auth/webauthn/credentials/999999999", None, ADMIN),
    ("DELETE", "/api/auth/sessions/{id}"): ("/api/auth/sessions/999999999", None, ADMIN),
    ("DELETE", "/api/auth/tokens/{id}"): ("/api/auth/tokens/999999999", None, ADMIN),
    ("DELETE", "/api/auth/admin/users/{id}"): ("/api/auth/admin/users/999999999", None, ADMIN),
    ("PUT", "/api/auth/admin/users/{id}/role"): ("/api/auth/admin/users/2/role", {"isAdmin": False}, ADMIN),
    ("POST", "/api/auth/admin/users/{id}/reset-password"): ("/api/auth/admin/users/2/reset-password", {"newPassword": "ItPassw0rdUser"}, ADMIN),
    ("GET", "/api/categories/{id}"): (f"/api/categories/{CAT}", None, ADMIN),
    ("PUT", "/api/categories/{id}"): (f"/api/categories/{CAT}", {"name": "lib-str"}, ADMIN),
    ("DELETE", "/api/categories/{id}"): ("/api/categories/CAT_NOPE", None, ADMIN),
    ("POST", "/api/categories/{id}/scan"): (f"/api/categories/{CAT}/scan", {}, ADMIN),
    ("GET", "/api/tags/{id}"): (f"/api/tags/{TAG or 1}", None, ADMIN),
    ("PUT", "/api/admin/tags/{id}"): (f"/api/admin/tags/{TAG or 1}", {"name": "tagA"}, ADMIN),
    ("DELETE", "/api/admin/tags/{id}"): ("/api/admin/tags/999999999", None, ADMIN),
    ("GET", "/api/tankoubons/{id}"): (f"/api/tankoubons/{TANK or 'NOPE'}", None, ADMIN),
    ("GET", "/api/tankoubons/{id}/metadata"): (f"/api/tankoubons/{TANK or 'NOPE'}/metadata", None, ADMIN),
    ("PUT", "/api/tankoubons/{id}/metadata"): (f"/api/tankoubons/{TANK or 'NOPE'}/metadata", {"name": "cov"}, ADMIN),
    ("DELETE", "/api/tankoubons/{id}"): ("/api/tankoubons/TANK_NOPE", None, ADMIN),
    ("PUT", "/api/tankoubons/{id}/favorite"): (f"/api/tankoubons/{TANK or 'NOPE'}/favorite", {}, ADMIN),
    ("DELETE", "/api/tankoubons/{id}/favorite"): (f"/api/tankoubons/{TANK or 'NOPE'}/favorite", None, ADMIN),
    ("PUT", "/api/tankoubons/{id}/{archive}"): (f"/api/tankoubons/{TANK or 'NOPE'}/{ARC}", {}, ADMIN),
    ("DELETE", "/api/tankoubons/{id}/{archive}"): (f"/api/tankoubons/{TANK or 'NOPE'}/{ARC}", None, ADMIN),
    ("GET", "/api/admin/smart_filters/{id}"): (f"/api/admin/smart_filters/{SF or 1}", None, ADMIN),
    ("PUT", "/api/admin/smart_filters/{id}"): (f"/api/admin/smart_filters/{SF or 1}", {"name": "cov"}, ADMIN),
    ("DELETE", "/api/admin/smart_filters/{id}"): ("/api/admin/smart_filters/999999999", None, ADMIN),
    ("POST", "/api/admin/smart_filters/{id}/toggle"): (f"/api/admin/smart_filters/{SF or 1}/toggle", {}, ADMIN),
    ("GET", "/api/admin/cron/tasks/{id}"): (f"/api/admin/cron/tasks/{CRON or 1}", None, ADMIN),
    ("PUT", "/api/admin/cron/tasks/{id}"): (f"/api/admin/cron/tasks/{CRON or 1}", {"name": "cov", "cronExpression": "0 9 * * *", "taskType": "clear_cache"}, ADMIN),
    ("DELETE", "/api/admin/cron/tasks/{id}"): ("/api/admin/cron/tasks/999999999", None, ADMIN),
    ("POST", "/api/admin/cron/tasks/{id}/enable"): (f"/api/admin/cron/tasks/{CRON or 1}/enable", {}, ADMIN),
    ("POST", "/api/admin/cron/tasks/{id}/disable"): (f"/api/admin/cron/tasks/{CRON or 1}/disable", {}, ADMIN),
    ("POST", "/api/admin/cron/tasks/{id}/trigger"): (f"/api/admin/cron/tasks/{CRON or 1}/trigger", {}, ADMIN),
    ("GET", "/api/admin/taskpool/{taskId}"): ("/api/admin/taskpool/1", None, ADMIN),
    ("GET", "/api/admin/taskpool/{taskId}/stream"): ("/api/admin/taskpool/999999999/stream", None, ADMIN),
    ("POST", "/api/admin/taskpool/{taskId}/cancel"): ("/api/admin/taskpool/1/cancel", {}, ADMIN),
    ("POST", "/api/admin/taskpool/{taskId}/retry"): ("/api/admin/taskpool/1/retry", {}, ADMIN),
    ("POST", "/api/admin/taskpool/{taskId}/rpc/select"): ("/api/admin/taskpool/1/rpc/select", {"request_id": "x", "selected_index": 0}, ADMIN),
    ("PUT", "/api/admin/taskpool/{taskId}/progress"): ("/api/admin/taskpool/1/progress", {"progress": 1}, ADMIN),
    ("DELETE", "/api/assets/upload/{taskId}"): ("/api/assets/upload/999999999", None, ADMIN),
    ("GET", "/api/admin/plugins/{namespace}/config"): ("/api/admin/plugins/nope/config", None, ADMIN),
    ("PUT", "/api/admin/plugins/{namespace}/config"): ("/api/admin/plugins/nope/config", {}, ADMIN),
    ("PUT", "/api/admin/plugins/{namespace}/enabled"): ("/api/admin/plugins/nope/enabled", {"enabled": False}, ADMIN),
    ("DELETE", "/api/admin/plugins/{namespace}"): ("/api/admin/plugins/nope", None, ADMIN),
    ("POST", "/api/admin/plugins/{namespace}/update"): ("/api/admin/plugins/nope/update", {}, ADMIN),
    ("POST", "/api/admin/plugins/{namespace}/check_update"): ("/api/admin/plugins/nope/check_update", {}, ADMIN),
    ("POST", "/api/admin/source-plugins/{namespace}/action/{action}"): ("/api/admin/source-plugins/nope/action/noop", {}, ADMIN),
    ("POST", "/api/admin/source-plugins/{namespace}/download"): ("/api/admin/source-plugins/nope/download", {"remote_id": "1", "category_id": CAT}, ADMIN),
}

BODIES = {
    ("POST", "/api/auth/login"): ({"username": "admin", "password": "0f4f6432ea56a6f4"}, None),
    ("POST", "/api/auth/logout"): ({}, ADMIN),
    ("POST", "/api/auth/webauthn/authenticate/options"): ({"username": "admin"}, None),
    ("POST", "/api/auth/totp/enroll/start"): ({}, ADMIN),
    ("POST", "/api/auth/totp/enroll/confirm"): ({"code": "000000"}, ADMIN),
    ("POST", "/api/auth/webauthn/register/options"): ({}, ADMIN),
    ("POST", "/api/auth/step-up/totp"): ({"code": "000000"}, ADMIN),
    ("POST", "/api/auth/step-up/webauthn/options"): ({}, ADMIN),
    ("POST", "/api/categories"): ({"name": "cov-cat", "scan_path": "/tmp/lanlu-apitest/data/archive"}, ADMIN),
    ("POST", "/api/categories/scan"): ({}, ADMIN),
    ("POST", "/api/download_url"): ({"arcid": ARC}, ADMIN),
    ("POST", "/api/metadata_plugin"): ({"arcid": ARC, "plugin": "nope"}, ADMIN),
    ("POST", "/api/recommendations/interactions"): ({"type": "view", "archiveId": ARC}, ADMIN),
    ("POST", "/api/admin/tags"): ({"name": "cov-tag"}, ADMIN),
    ("PUT", "/api/admin/tags/import/chunk"): ({}, ADMIN),
    ("POST", "/api/admin/tags/import/complete"): ({"job": 1, "totalChunks": 1}, ADMIN),
    ("POST", "/api/admin/tags/import/init"): ({}, ADMIN),
    ("POST", "/api/admin/smart_filters"): ({"name": "cov-sf", "filter": "tag:*"}, ADMIN),
    ("POST", "/api/admin/smart_filters/reorder"): ({"ids": []}, ADMIN),
    ("POST", "/api/admin/cron/tasks"): ({"name": "cov-cron", "cronExpression": "0 9 * * *", "taskType": "clear_cache", "enabled": False}, ADMIN),
    ("POST", "/api/admin/cron/validate"): ({"expression": "0 9 * * *"}, ADMIN),
    ("POST", "/api/admin/cron/start"): ({}, ADMIN),
    ("POST", "/api/admin/cron/stop"): ({}, ADMIN),
    ("POST", "/api/admin/plugins/install"): ({}, ADMIN),
    ("PUT", "/api/admin/system/settings"): ({"key": "MAX_CONCURRENT_JOBS", "value": "8"}, ADMIN),
    ("PUT", "/api/admin/system/settings/batch"): ({"settings": [{"key": "MAX_CONCURRENT_JOBS", "value": "8"}]}, ADMIN),
    ("POST", "/api/admin/system/settings/reload"): ({}, ADMIN),
    ("POST", "/api/admin/db/explain"): ({"sql": "SELECT 1", "limit": 5}, ADMIN),
    ("POST", "/api/assets/upload/init"): ({"filename": "cov.txt", "filesize": 10, "chunk_size": 1024, "total_chunks": 1, "category_id": CAT}, NORMAL),
    ("PUT", "/api/assets/upload/chunk"): (None, NORMAL),
    ("POST", "/api/auth/username"): ({"username": "admin"}, ADMIN),
    ("POST", "/api/auth/password"): ({"oldPassword": "x", "newPassword": "y"}, ADMIN),
    ("POST", "/api/auth/tokens"): ({"name": "cov-token"}, ADMIN),
    ("POST", "/api/auth/totp/recovery-codes/regenerate"): ({}, ADMIN),
    ("DELETE", "/api/auth/totp"): (None, ADMIN),
    ("POST", "/api/auth/sessions/revoke-others"): ({}, ADMIN),
    ("POST", "/api/auth/step-up/password"): ({"password": "0f4f6432ea56a6f4"}, ADMIN),
    ("POST", "/api/auth/webauthn/authenticate/verify"): ({}, None),
}

GET_QS = {
    "/api/search": "?pageSize=5",
    "/api/tags/autocomplete": "?term=a",
    "/api/tags/by-name": "?name=a",
    "/api/recommendations": "?scene=home",
    "/api/admin/taskpool/tasks": "?pageSize=2",
}

DESTRUCTIVE = {
    ("POST", "/api/auth/logout"),
    ("DELETE", "/api/auth/tokens/{id}"),
    ("DELETE", "/api/auth/sessions/{id}"),
    ("POST", "/api/auth/sessions/revoke-others"),
    ("POST", "/api/auth/password"),
    ("POST", "/api/auth/username"),
    ("DELETE", "/api/auth/totp"),
    ("DELETE", "/api/auth/admin/users/{id}"),
    ("PUT", "/api/auth/admin/users/{id}/role"),
    ("POST", "/api/auth/admin/users/{id}/reset-password"),
}

APW = "0f4f6432ea56a6f4"

def jcall(method, path, token=None, body=None, timeout=40):
    st, raw, dt = call(method, path, token, body, timeout)
    try:
        return st, json.loads(raw)
    except Exception:
        return st, None

# always re-login: earlier destructive tests may have revoked the stored token
st, lg = jcall("POST", "/api/auth/login", None, {"username": "admin", "password": APW, "tokenName": "cov-run"})
if st == 200 and lg:
    ADMIN = lg["data"]["token"]["token"]
    print("admin token refreshed")
else:
    print("WARN admin login failed", st)

# throwaway user + token so destructive auth ops never touch the admin session
THROW_ID, THROW_TOKEN, throw_pw = "", "", ""
st, cj = jcall("POST", "/api/auth/admin/users", ADMIN, {"username": "cov_user", "isAdmin": False})
if st in (200, 201) and isinstance(cj, dict):
    d = cj.get("data") or {}
    print("create-user data keys:", sorted(d.keys()) if isinstance(d, dict) else type(d))
    for k in ("password", "initialPassword", "generatedPassword", "tempPassword"):
        if isinstance(d, dict) and d.get(k):
            throw_pw = d[k]; break
    THROW_ID = str(((cj.get("data") or {}).get("user") or {}).get("id") or "")
if not throw_pw:
    st, ul = jcall("GET", "/api/auth/admin/users", ADMIN)
    for u in ((ul or {}).get("data", {}) or {}).get("users", []):
        if u.get("username") == "cov_user":
            THROW_ID = str(u.get("id"))
            st, rs = jcall("POST", "/api/auth/admin/users/%s/reset-password" % THROW_ID, ADMIN, {"newPassword": "ItPassw0rdUser"})
            throw_pw = "ItPassw0rdUser" if st == 200 else ""
if throw_pw:
    st, lg2 = jcall("POST", "/api/auth/login", None, {"username": "cov_user", "password": throw_pw, "tokenName": "cov"})
    if st == 200 and lg2:
        THROW_TOKEN = lg2["data"]["token"]["token"]
print("throwaway user id=%s token=%s" % (THROW_ID, "yes" if THROW_TOKEN else "no"))

rows = []
hit = collections.Counter()
for path, methods in sorted(spec["paths"].items()):
    for meth, op in sorted(methods.items()):
        m = meth.upper()
        if m not in ("GET", "POST", "PUT", "DELETE", "PATCH", "HEAD"):
            continue
        key = (m, path)
        if key in PLAN:
            real, body, tok = PLAN[key]
        else:
            real = path + GET_QS.get(path, "")
            if key in BODIES:
                body, tok = BODIES[key]
            else:
                body, tok = None, ADMIN
            # unauthenticated public endpoints
            if path.startswith("/api/auth/") and path in ("/api/auth/login", "/api/auth/webauthn/authenticate/options", "/api/auth/webauthn/authenticate/verify", "/api/auth/avatar/{username}"):
                tok = None if path not in ("/api/auth/avatar/{username}",) else None
        if key in DESTRUCTIVE:
            continue
        if tok is not None:
            if tok == STALE_ADMIN: tok = ADMIN
            elif tok and tok == STALE_NORMAL: tok = NORMAL
        if "upload/chunk" in real:
            real += "?taskId=999999999&chunkIndex=0&totalChunks=1"
        st, raw, dt = call(m, real, tok, body)
        hit[(m, path)] += 1
        rows.append((m, path, real, st, len(raw), round(dt * 1000, 1)))

# pass 2: destructive auth ops, using the throwaway session
for key in sorted(DESTRUCTIVE):
    m, path = key
    if key == ("POST", "/api/auth/logout"):
        real, body, tok = "/api/auth/logout", {}, THROW_TOKEN
    elif key == ("DELETE", "/api/auth/tokens/{id}"):
        real, body, tok = "/api/auth/tokens/999999999", None, THROW_TOKEN
    elif key == ("DELETE", "/api/auth/sessions/{id}"):
        real, body, tok = "/api/auth/sessions/999999999", None, THROW_TOKEN
    elif key == ("POST", "/api/auth/sessions/revoke-others"):
        real, body, tok = "/api/auth/sessions/revoke-others", {}, THROW_TOKEN
    elif key == ("POST", "/api/auth/password"):
        real, body, tok = "/api/auth/password", {"oldPassword": "wrong", "newPassword": "x"}, THROW_TOKEN
    elif key == ("POST", "/api/auth/username"):
        real, body, tok = "/api/auth/username", {"username": "admin"}, THROW_TOKEN
    elif key == ("DELETE", "/api/auth/totp"):
        real, body, tok = "/api/auth/totp", None, THROW_TOKEN
    elif key == ("DELETE", "/api/auth/admin/users/{id}"):
        real, body, tok = "/api/auth/admin/users/999999999", None, ADMIN
    elif key == ("PUT", "/api/auth/admin/users/{id}/role"):
        real, body, tok = ("/api/auth/admin/users/%s/role" % THROW_ID), {"isAdmin": False}, ADMIN
    else:
        real, body, tok = ("/api/auth/admin/users/%s/reset-password" % THROW_ID), {"newPassword": "ItPassw0rdUser"}, ADMIN
    st, raw, dt = call(m, real, tok, body)
    hit[key] += 1
    rows.append((m, path, real, st, len(raw), round(dt * 1000, 1)))

# cleanup throwaway user
if THROW_ID:
    call("DELETE", "/api/auth/admin/users/%s" % THROW_ID, ADMIN)

total = len(rows)
print("operations covered: %d / %d" % (total, sum(len([x for x in v if x in ("get","post","put","delete","patch","head")]) for v in spec["paths"].values())))
by_status = collections.Counter(r[3] for r in rows)
print("status distribution:", dict(sorted(by_status.items())))
print("\n== 5xx responses (server errors worth investigating):")
for r in rows:
    if r[3] >= 500:
        print("  %-6s %-52s -> %s" % (r[0], r[1], r[3]))
print("\n== 0 / network errors:")
for r in rows:
    if r[3] == 0: print("  ", r[:5])
print("\n== 405 method-not-allowed (route registered for other verb?):")
for r in rows:
    if r[3] == 405: print("  %-6s %-52s" % (r[0], r[1]))
json.dump([{"method": r[0], "path": r[1], "called": r[2], "status": r[3], "bytes": r[4], "ms": r[5]} for r in rows],
          open("/tmp/lanlu-apitest/api-tests/coverage.json", "w"), indent=1)
