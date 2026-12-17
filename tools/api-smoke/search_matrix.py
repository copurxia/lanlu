#!/usr/bin/env python3
"""搜索接口组合矩阵回归脚本（只读，不修改业务数据）。

覆盖 /api/search 的全部自定义组合逻辑：
- 参数解析与越界/非法输入
- 过滤器语法（普通词 / 引号短语 / 排除 / 精确标签 / 翻译反查 / 通配符转义）
- 排序字段 × 方向 × 过滤/分组
- 布尔开关全组合（newonly/untaggedonly/favoriteonly/groupby_tanks）
- 分类单/多/无效/禁用与 aggregate_by=category 分组聚合
- 日期范围（按排序字段映射与非法日期）
- tankoubon_id 过滤与 tank_order 排序
- keyset 游标分页与 OFFSET 分页逐页等价（含 filter 相关度路径）
- 标签翻译（lang）响应与缓存键隔离
- 缓存命中一致性 / RANDOM() 与 aggregate_by 不缓存语义
- 核心维度笛卡尔组合（filter × category × flag × groupby × sortby × order × lang）

依赖：已启动的服务端（BASE 默认 http://127.0.0.1:8091）与
/tmp/lanlu-apitest/tokens.env（ADMIN_TOKEN / NORMAL_TOKEN）。
脚本会基于库中现有数据动态发现测试样本（标题词/标签/翻译/分类/合集/日期），
因此可在任意有数据的测试库上运行。
"""
import itertools
import json
import os
import random
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ.get("BASE", "http://127.0.0.1:8091")
TOKENS_FILE = os.environ.get("TOKENS_FILE", "/tmp/lanlu-apitest/tokens.env")

ADMIN = ""
NORMAL = ""
try:
    for line in open(TOKENS_FILE):
        k, _, v = line.strip().partition("=")
        if k == "ADMIN_TOKEN":
            ADMIN = v
        elif k == "NORMAL_TOKEN":
            NORMAL = v
except FileNotFoundError:
    print("缺少 tokens 文件:", TOKENS_FILE)
    sys.exit(2)
if not ADMIN or not NORMAL:
    print("缺少 ADMIN_TOKEN / NORMAL_TOKEN")
    sys.exit(2)

CHECKS = []
FAILURES = []
SKIPS = []


def check(name, ok, detail=""):
    CHECKS.append(name)
    if ok:
        return True
    FAILURES.append((name, detail))
    print(("FAIL " + name + (" :: " + str(detail) if detail else "")))
    return False


def skip(name, reason):
    SKIPS.append((name, reason))
    print("SKIP " + name + " :: " + reason)


def http_get(path, token=ADMIN):
    headers = {"Authorization": "Bearer " + token} if token else {}
    req = urllib.request.Request(BASE + path, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def parse_json(raw):
    try:
        return json.loads(raw)
    except Exception:
        return None


def search(params, token=ADMIN):
    return http_get("/api/search?" + urllib.parse.urlencode(params), token)


def search_json(params, token=ADMIN):
    st, raw = search(params, token)
    j = parse_json(raw)
    return st, j, raw


def items(j):
    return j.get("data") or []


def item_key(x):
    return x.get("tankoubon_id") if x.get("type") == "tankoubon" else x.get("arcid")


def tags_of(rec):
    raw = rec.get("tags") or ""
    return [t.strip() for t in raw.split(",") if t.strip()]


def assert_normal_shape(name, params, st, j, token=ADMIN, cursor_mode=False):
    if not check(name + ":status200", st == 200, "status=%d body=%s" % (st, str(j)[:160])):
        return False
    if not check(name + ":json", isinstance(j, dict), str(j)[:120]):
        return False
    data = j.get("data")
    cf = j.get("recordsFiltered")
    rt = j.get("recordsTotal")
    ok = isinstance(data, list) and isinstance(cf, int) and isinstance(rt, int) and cf == rt
    check(name + ":shape", ok, "data=%s cf=%s rt=%s" % (type(data).__name__, cf, rt))
    if not ok:
        return False
    ps = j.get("pageSize")
    if isinstance(ps, int):
        check(name + ":pageSize<=200", 1 <= ps <= 200, "pageSize=%s" % ps)
    check(name + ":len<=pageSize", isinstance(data, list) and len(data) <= (ps or 200), "len=%d ps=%s" % (len(data), ps))
    keys = [item_key(x) for x in data]
    check(name + ":no-dup-page", len(keys) == len(set(keys)), "keys=%s" % keys[:12])
    for x in data:
        if x.get("type") == "tankoubon":
            if not (x.get("tankoubon_id") and isinstance(x.get("children"), list)):
                check(name + ":tankoubon-fields", False, str(x)[:120])
                break
        else:
            if not (x.get("arcid") and "title" in x and "tags" in x and "isfavorite" in x and "isnew" in x):
                check(name + ":archive-fields", False, str(x)[:120])
                break
    if not cursor_mode and not params.get("cursor"):
        page = j.get("page")
        if isinstance(page, int) and page >= 1 and isinstance(ps, int) and ps >= 1:
            if page == 1 and cf <= ps:
                check(name + ":full-page", len(data) == cf, "len=%d cf=%d" % (len(data), cf))
    return True


# ==================== 0. 基线数据发现 ====================
st, base, _ = search_json({"page": 1, "pageSize": 200}, ADMIN)
if st != 200 or not isinstance(base, dict) or not isinstance(base.get("data"), list):
    print("基线搜索失败 status=%d" % st)
    sys.exit(2)
records = items(base)
archives = [x for x in records if x.get("type") == "archive"]
BASE_TOTAL = base.get("recordsFiltered", 0)
if not archives:
    print("测试库没有归档数据，无法运行搜索矩阵")
    sys.exit(2)
print("基线: recordsFiltered=%d archives=%d" % (BASE_TOTAL, len(archives)))

# 去掉极短/特殊字符的候选词，寻找一个稳定命中某个归档的普通搜索词
def collect_terms(rec, fields):
    out = []
    for f in fields:
        v = rec.get(f) or ""
        out.extend(re.findall(r"[A-Za-z0-9]{4,}", v))
        out.extend(re.findall(r"[\u4e00-\u9fff]{2,}", v))
    return out


def find_term(recs, fields):
    seen = set()
    for r in recs:
        for cand in collect_terms(r, fields):
            if cand in seen:
                continue
            seen.add(cand)
            st2, j2, _ = search_json({"filter": cand, "pageSize": 50}, ADMIN)
            if st2 == 200 and isinstance(j2, dict) and j2.get("recordsFiltered", 0) > 0:
                return cand
    return None


TERM = find_term(archives, ("title", "filename"))
if not TERM:
    print("无法发现可命中的搜索词")
    sys.exit(2)

TARGET_ARC = None
st, jt, _ = search_json({"filter": TERM, "pageSize": 200}, ADMIN)
for x in items(jt):
    if x.get("type") == "archive":
        TARGET_ARC = x
        break
if TARGET_ARC is None:
    print("搜索词未命中归档")
    sys.exit(2)

# 摘要专属词（标题里不出现的描述词），用于验证相关度阈值覆盖 summary
SUMMARY_TERM = None
for r in archives:
    desc = r.get("description") or ""
    title = r.get("title") or ""
    for cand in collect_terms(r, ("description",)):
        if cand in title:
            continue
        st2, j2, _ = search_json({"filter": cand, "pageSize": 50}, ADMIN)
        if st2 == 200 and isinstance(j2, dict):
            ids = [x.get("arcid") for x in items(j2) if x.get("type") == "archive"]
            if r.get("arcid") in ids:
                SUMMARY_TERM = (cand, r.get("arcid"))
                break
    if SUMMARY_TERM:
        break

# 精确标签样本
EXACT_TAG = None
for r in archives:
    tags = tags_of(r)
    namespaced = [t for t in tags if ":" in t]
    if namespaced:
        EXACT_TAG = namespaced[0]
        break
    if tags and not EXACT_TAG:
        EXACT_TAG = tags[0]

# 分类样本
st, raw = http_get("/api/categories", ADMIN)
cats = []
if st == 200:
    cj = parse_json(raw)
    if isinstance(cj, dict) and isinstance(cj.get("data"), list):
        cats = [c for c in cj["data"] if c.get("enabled", True)]
CAT_IDS = [c["id"] for c in cats if c.get("id")]
CAT_STR = [c["catid"] for c in cats if c.get("catid")]
CAT = cats[0] if cats else None

# 合集样本（含成员）
st, raw = http_get("/api/tankoubons?limit=100", ADMIN)
tanks = []
if st == 200:
    tj = parse_json(raw)
    if isinstance(tj, dict):
        tanks = tj.get("result") or tj.get("data") or []
TANK = None
for t in tanks:
    if isinstance(t.get("children"), list) and len(t["children"]) >= 1:
        TANK = t
        break

# 翻译标签样本
st, raw = http_get("/api/tags?limit=200", ADMIN)
tags_items = []
if st == 200:
    tgj = parse_json(raw)
    if isinstance(tgj, dict):
        d = tgj.get("data")
        if isinstance(d, dict) and isinstance(d.get("items"), list):
            tags_items = d["items"]
        elif isinstance(d, list):
            tags_items = d
TRANS = None
for t in tags_items:
    ns = t.get("namespace") or ""
    name = t.get("name") or ""
    full = (ns + ":" + name) if ns else name
    trs = t.get("translations") or {}
    for lang, v in trs.items():
        text = (v or {}).get("text") if isinstance(v, dict) else ""
        if text and len(text) >= 2:
            st2, j2, _ = search_json({"filter": full + "$", "pageSize": 50}, ADMIN)
            if st2 == 200 and isinstance(j2, dict) and j2.get("recordsFiltered", 0) > 0:
                TRANS = {"tag": full, "lang": lang, "text": text, "translations": trs}
                break
    if TRANS:
        break

# 日期样本
DATE_SAMPLE = next((r for r in archives if r.get("created_at")), None)
if DATE_SAMPLE is None:
    DATE_SAMPLE = archives[0]
DATE_MID = (DATE_SAMPLE.get("created_at") or "2024-01-01")[:10]
for r in archives:
    if r.get("release_at"):
        RELEASE_DATE = r["release_at"][:10]
        break
else:
    RELEASE_DATE = DATE_MID

print("样本: term=%r summary=%r tag=%r cats=%s tank=%s trans=%s date=%s" % (
    TERM, SUMMARY_TERM, EXACT_TAG,
    [(c.get("id"), c.get("catid")) for c in cats[:3]],
    TANK.get("tankoubon_id") if TANK else None,
    (TRANS["tag"], TRANS["lang"], TRANS["text"]) if TRANS else None,
    DATE_MID,
))

# ==================== 1. 鉴权与非法/边界参数 ====================
st, _ = http_get("/api/search?pageSize=1", None)
check("auth:search without token -> 401", st == 401, "status=%d" % st)

EDGE_CASES = [
    {"page": "0"}, {"page": "-5"}, {"page": "abc"},
    {"page": "2147483647"}, {"page": "999999999999999999999"},
    {"pageSize": "0"}, {"pageSize": "-1"}, {"pageSize": "abc"},
    {"pageSize": "201"}, {"pageSize": "999999999999"},
    {"sortby": "nope"}, {"sortby": "title", "order": "sideways"},
    {"newonly": "maybe"}, {"untaggedonly": "1"}, {"favoriteonly": "0"},
    {"groupby_tanks": "maybe"}, {"groupby_tanks": "1"},
    {"date_from": "not-a-date"}, {"date_to": "2024-13-99"},
    {"date_from": "2024-02-01", "date_to": "2024-01-01"},
    {"tankoubon_id": "source:nope"}, {"tankoubon_id": "NO_SUCH_TANKOUBON"},
    {"aggregate_by": "category"},
    {"aggregate_by": "category", "category_ids": "NO_SUCH_CAT"},
    {"category": "NO_SUCH_CAT"}, {"category_id": "NO_SUCH_CAT"},
    {"category_ids": "NO_SUCH_CAT"}, {"category": "-1"}, {"category": "0"},
    {"filter": "%"}, {"filter": "_"}, {"filter": "\\"},
    {"filter": '"unclosed'}, {"filter": "x" * 200},
    {"lang": "xx"}, {"cursor": "garbage!!"},
    {"sortby": "created_at", "cursor": "2024-01-01T00:00:00|abc"},
    {"sortby": "created_at", "cursor": "|2"},
]
for idx, p in enumerate(EDGE_CASES):
    st, j, _ = search_json(p)
    name = "edge[%d] %s" % (idx, p)
    assert_normal_shape(name, p, st, j)
    if isinstance(j, dict):
        if p.get("page") == "2147483647":
            check(name + ":empty", j.get("recordsFiltered") == BASE_TOTAL and j.get("data") == [],
                  "cf=%s n=%d" % (j.get("recordsFiltered"), len(j.get("data") or [])))
        if p.get("page") in ("0", "-5", "abc", "999999999999999999999"):
            check(name + ":page-normalized", j.get("page") == 1, "page=%s" % j.get("page"))
        if p.get("pageSize") == "201":
            check(name + ":ps-clamped", j.get("pageSize") == 200, "ps=%s" % j.get("pageSize"))
        if p.get("pageSize") in ("0", "-1", "abc", "999999999999"):
            check(name + ":ps-default", j.get("pageSize") == 20, "ps=%s" % j.get("pageSize"))
        if any(k in p for k in ("date_from", "date_to")) and p.get("date_from") in ("not-a-date", "2024-02-01"):
            check(name + ":invalid-date-empty", j.get("recordsFiltered") == 0 and j.get("data") == [])
        if p.get("category") in ("NO_SUCH_CAT", "-1", "0") or p.get("category_id") == "NO_SUCH_CAT" or p.get("category_ids") == "NO_SUCH_CAT":
            check(name + ":invalid-cat-empty", j.get("recordsFiltered") == 0 and j.get("data") == [])
        if p.get("aggregate_by") == "category":
            check(name + ":agg-empty-groups", j.get("groups") == [] and j.get("recordsFiltered") == 0)
        if p.get("tankoubon_id", "").startswith("source:") or p.get("tankoubon_id") == "NO_SUCH_TANKOUBON":
            check(name + ":bad-tank-empty", j.get("recordsFiltered") == 0 and j.get("data") == [])
        if p.get("filter") == "%":
            okp = all(("%" in (x.get("title") or "") or "%" in (x.get("description") or "")
                       or "%" in (x.get("filename") or "") or "%" in (x.get("tags") or "")) for x in items(j))
            check(name + ":percent-literal", okp, str(items(j)[:2]))
        if p.get("filter") == "_":
            oku = all(("_" in (x.get("title") or "") or "_" in (x.get("description") or "")
                       or "_" in (x.get("filename") or "") or "_" in (x.get("tags") or "")) for x in items(j))
            check(name + ":underscore-literal", oku, str(items(j)[:2]))
        if p.get("cursor") == "garbage!!":
            first_ids = [item_key(x) for x in items(j)]
            st0, j0, _ = search_json({"pageSize": 20})
            check(name + ":bad-cursor-fallback-group0",
                  st0 == 200 and isinstance(j0, dict) and j0.get("recordsFiltered") == j.get("recordsFiltered"),
                  "cf=%s/%s" % (j.get("recordsFiltered"), j0.get("recordsFiltered") if isinstance(j0, dict) else None))

# 分类优先级：category_ids 有效 + category 无效 -> 按 category_ids
if CAT_IDS:
    st, j_valid, _ = search_json({"category_ids": str(CAT_IDS[0]), "pageSize": 200})
    st, j_mix, _ = search_json({"category_ids": str(CAT_IDS[0]), "category": "NO_SUCH_CAT", "pageSize": 200})
    check("edge:category_ids wins over invalid category",
          st == 200 and isinstance(j_mix, dict) and j_mix.get("recordsFiltered") == j_valid.get("recordsFiltered"),
          "mix=%s valid=%s" % (j_mix.get("recordsFiltered") if isinstance(j_mix, dict) else None, j_valid.get("recordsFiltered")))

# ==================== 2. 排序矩阵 ====================
SORT_FIELDS = ["title", "date_added", "created_at", "updated_at", "release_at",
               "pagecount", "size", "id", "lastread", "lastreadtime",
               "tank_order", "relevance", "RANDOM()", "unknown_sort"]
for sortby in SORT_FIELDS:
    for order in ("asc", "desc"):
        tok = NORMAL if sortby in ("lastread", "lastreadtime") else ADMIN
        for mode_name, mode in (("plain", {}), ("filter", {"filter": TERM})):
            p = {"sortby": sortby, "order": order, "pageSize": 200, **mode}
            st, j, _ = search_json(p, tok)
            name = "sort:%s/%s/%s" % (mode_name, sortby, order)
            if not assert_normal_shape(name, p, st, j, tok):
                continue
            rows = items(j)
            arcs_rows = [x for x in rows if x.get("type") == "archive"]
            if mode_name == "plain":
                if sortby in ("size", "pagecount") and len(arcs_rows) >= 2:
                    vals = [x.get(sortby) for x in arcs_rows]
                    if all(isinstance(v, (int, float)) for v in vals):
                        expect = sorted(vals, reverse=(order == "desc"))
                        check(name + ":monotonic-" + sortby, vals == expect, vals[:10])
                if sortby in ("created_at", "updated_at") and len(arcs_rows) >= 2:
                    vals = [x.get(sortby) or "" for x in arcs_rows]
                    expect = sorted(vals, reverse=(order == "desc"))
                    check(name + ":monotonic-" + sortby, vals == expect, vals[:5])
                if sortby == "release_at":
                    vals = [x.get("release_at") or "" for x in arcs_rows]
                    nonempty = [v for v in vals if v]
                    check(name + ":release_nonempty_sorted", nonempty == sorted(nonempty, reverse=(order == "desc")), nonempty[:5])
                if sortby in ("lastread", "lastreadtime"):
                    check(name + ":readonly", all((x.get("lastreadtime") or 0) > 0 for x in arcs_rows),
                          str([x.get("lastreadtime") for x in arcs_rows[:5]]))
                if sortby == "relevance":
                    check(name + ":same-total", j.get("recordsFiltered") == BASE_TOTAL,
                          "cf=%s base=%s" % (j.get("recordsFiltered"), BASE_TOTAL))
                if sortby == "RANDOM()":
                    check(name + ":random-total", j.get("recordsFiltered") == BASE_TOTAL)
            else:
                if sortby == "relevance":
                    check(name + ":nonempty", j.get("recordsFiltered", 0) > 0, str(j)[:120])

# ==================== 3. 布尔开关全组合 ====================
flag_names = ["newonly", "untaggedonly", "favoriteonly", "groupby_tanks"]
baseline_by_token = {}
for tok_name, tok in (("admin", ADMIN), ("normal", NORMAL)):
    st, jb, _ = search_json({"pageSize": 1}, tok)
    baseline_by_token[tok_name] = jb.get("recordsFiltered") if isinstance(jb, dict) else 0
single_totals = {}
for tok_name, tok in (("admin", ADMIN), ("normal", NORMAL)):
    for comb in itertools.product((False, True), repeat=4):
        p = {"pageSize": 200}
        for fname, on in zip(flag_names, comb):
            if on:
                p[fname] = "true"
        st, j, _ = search_json(p, tok)
        name = "flags:%s/%s" % (tok_name, "".join(f[0] for f, on in zip(flag_names, comb) if on) or "none")
        if not assert_normal_shape(name, p, st, j, tok):
            continue
        cf = j.get("recordsFiltered", 0)
        if comb[0] and comb[1] and comb[2] and comb[3]:
            pass
        # 单开关基线（用于子集约束）
        if sum(comb) <= 1:
            key = tuple(f if on else False for f, on in zip(flag_names, comb))
            single_totals[(tok_name, key)] = cf
        # 子集约束：任意组合的总数不超过每个开启单开关的独立总数 & 基线
        check(name + ":<=baseline", cf <= baseline_by_token[tok_name], "cf=%d base=%d" % (cf, baseline_by_token[tok_name]))
        for bit, (fname, on) in enumerate(zip(flag_names, comb)):
            if on:
                single_key = tuple(True if i == bit else False for i in range(4))
                single_cf = single_totals.get((tok_name, single_key))
                if single_cf is not None:
                    check(name + ":<=single-" + fname, cf <= single_cf, "cf=%d single=%d" % (cf, single_cf))
        rows = items(j)
        if comb[1] and not comb[3]:  # untaggedonly && !groupby
            check(name + ":untagged-rows", all((x.get("tags") or "") == "" for x in rows if x.get("type") == "archive"),
                  str([(x.get("arcid"), x.get("tags")) for x in rows[:5]]))
        if comb[2] and not comb[3]:  # favoriteonly && !groupby
            bad = [x.get("arcid") for x in rows if x.get("type") == "archive" and not x.get("isfavorite")]
            check(name + ":favorite-rows", not bad, str(bad[:5]))
        if comb[0] and not comb[3]:  # newonly && !groupby
            bad = [x.get("arcid") for x in rows if x.get("type") == "archive" and not x.get("isnew")]
            check(name + ":new-rows", not bad, str(bad[:5]))

# ==================== 4. 分类与聚合矩阵 ====================
if not CAT_IDS:
    skip("categories", "无启用分类数据")
else:
    cat_pairs = list(zip(CAT_IDS, CAT_STR))
    cat_sets = {}
    for cid, cstr in cat_pairs[:2]:
        for key in ("category=" + str(cid), "category=" + cstr, "category_id=" + str(cid),
                    "category_id=" + cstr, "category_ids=" + str(cid)):
            p = {**dict(kv.split("=", 1) for kv in [key]), "pageSize": 200}
            st, j, _ = search_json(p)
            name = "cat:" + key
            assert_normal_shape(name, p, st, j)
            if isinstance(j, dict):
                cat_sets[key] = (j.get("recordsFiltered"), sorted(item_key(x) for x in items(j)))
        vals = [cat_sets[k][0] for k in cat_sets if k.endswith("=" + str(cid)) or k.endswith("=" + cstr)]
        # 上述键里 category_id/category_ids/category 都应一致
        eq_keys = ["category=" + str(cid), "category=" + cstr, "category_id=" + str(cid),
                   "category_id=" + cstr, "category_ids=" + str(cid)]
        eq_vals = [cat_sets[k][0] for k in eq_keys if k in cat_sets]
        check("cat:formats-equal-%s" % cid, len(set(eq_vals)) == 1, str(eq_vals))
    if len(cat_pairs) >= 2:
        c1, s1 = cat_pairs[0]
        c2, s2 = cat_pairs[1]
        st, j1, _ = search_json({"category_ids": str(c1), "pageSize": 200})
        st, j2, _ = search_json({"category_ids": str(c2), "pageSize": 200})
        st, j12, _ = search_json({"category_ids": "%s,%s" % (c1, c2), "pageSize": 200})
        st, jdup, _ = search_json({"category_ids": "%s,%s, %s" % (c1, c1, c2), "pageSize": 200})
        n1, n2, n12 = j1.get("recordsFiltered"), j2.get("recordsFiltered"), j12.get("recordsFiltered")
        check("cat:multi-sum", n12 == n1 + n2, "%s != %s + %s" % (n12, n1, n2))
        check("cat:multi-dups-dedup", jdup.get("recordsFiltered") == n12)
        ids12 = sorted(item_key(x) for x in items(j12))
        ids1 = sorted(item_key(x) for x in items(j1))
        ids2 = sorted(item_key(x) for x in items(j2))
        check("cat:multi-union", ids12 == sorted(ids1 + ids2), "len=%d" % len(ids12))
        # 混合有效+无效：忽略无效项
        st, jmix, _ = search_json({"category_ids": "%s,NO_SUCH_CAT" % c1, "pageSize": 200})
        check("cat:mixed-invalid-ignored", jmix.get("recordsFiltered") == n1, str(jmix.get("recordsFiltered")))
        # aggregate_by=category
        p = {"aggregate_by": "category", "category_ids": "%s,%s" % (c1, c2), "pageSize": 5}
        st, ja, _ = search_json(p)
        check("agg:status200", st == 200 and isinstance(ja, dict), "status=%d" % st)
        if isinstance(ja, dict):
            groups = ja.get("groups")
            check("agg:groups-two", isinstance(groups, list) and len(groups) == 2, str(groups)[:100])
            if isinstance(groups, list) and len(groups) == 2:
                gmap = {str(g.get("category_id")): g for g in groups}
                check("agg:keys", set(gmap.keys()) == {str(c1), str(c2)}, str(gmap.keys()))
                check("agg:group-single-totals",
                      gmap[str(c1)].get("recordsFiltered") == n1 and gmap[str(c2)].get("recordsFiltered") == n2)
                check("agg:sum", ja.get("recordsFiltered") == n1 + n2 and ja.get("data") == [])
                check("agg:pageSize-cap", all(len(g.get("data") or []) == min(5, g.get("recordsFiltered", 0)) for g in groups))
            p2 = {"aggregate_by": "category", "category_ids": str(c1), "pageSize": 2}
            st, ja1, _ = search_json(p2)
            check("agg:single", st == 200 and len(ja1.get("groups", [])) == 1 and ja1.get("groups")[0].get("category_id") == str(c1)
                  and len(ja1["groups"][0].get("data", [])) <= 2, str(ja1)[:160])
            # category 单值路径也进入 aggregate
            p3 = {"aggregate_by": "category", "category": CAT_STR[0], "pageSize": 2}
            st, jac, _ = search_json(p3)
            check("agg:category-param", st == 200 and len(jac.get("groups", [])) == 1, str(jac)[:160])
            # aggregate + filter/groupby/sort
            for extra in ({"filter": TERM}, {"groupby_tanks": "true"}, {"sortby": "created_at", "order": "desc"}):
                p4 = {"aggregate_by": "category", "category_ids": "%s,%s" % (c1, c2), "pageSize": 3, **extra}
                st, jx, _ = search_json(p4)
                check("agg:extra-%s" % list(extra.keys())[0],
                      st == 200 and isinstance(jx, dict) and isinstance(jx.get("groups"), list)
                      and sum(g.get("recordsFiltered", 0) for g in jx["groups"]) == jx.get("recordsFiltered"),
                      str(jx)[:120])

# ==================== 5. 日期范围矩阵 ====================
st, jbase_created, _ = search_json({"sortby": "created_at", "order": "asc", "pageSize": 200})
p = {"sortby": "created_at", "order": "desc", "pageSize": 200, "date_from": DATE_MID}
st, jf, _ = search_json(p)
if assert_normal_shape("date:from", p, st, jf):
    check("date:from-filter", all((x.get("created_at") or "")[:10] >= DATE_MID for x in items(jf)),
          str([x.get("created_at") for x in items(jf)[:3]]))
p = {"sortby": "created_at", "order": "asc", "pageSize": 200, "date_to": DATE_MID}
st, jt, _ = search_json(p)
if assert_normal_shape("date:to", p, st, jt):
    check("date:to-filter", all((x.get("created_at") or "")[:10] <= DATE_MID for x in items(jt)),
          str([x.get("created_at") for x in items(jt)[:3]]))
p = {"sortby": "created_at", "pageSize": 200, "date_from": DATE_MID, "date_to": DATE_MID}
st, jd, _ = search_json(p)
if assert_normal_shape("date:same-day", p, st, jd):
    check("date:same-day-filter", all((x.get("created_at") or "")[:10] == DATE_MID for x in items(jd)),
          str([x.get("created_at") for x in items(jd)[:3]]))
p = {"sortby": "release_at", "order": "desc", "pageSize": 200, "date_from": RELEASE_DATE}
st, jr, _ = search_json(p)
if assert_normal_shape("date:release-from", p, st, jr):
    check("date:release-filter", all((x.get("release_at") or "")[:10] >= RELEASE_DATE for x in items(jr)),
          str([x.get("release_at") for x in items(jr)[:3]]))
p = {"sortby": "date_added", "pageSize": 200, "date_from": DATE_MID, "date_to": DATE_MID}
st, jda, _ = search_json(p)
if assert_normal_shape("date:date_added", p, st, jda):
    check("date:date_added-maps-created", all((x.get("created_at") or "")[:10] == DATE_MID for x in items(jda)),
          str([x.get("created_at") for x in items(jda)[:3]]))
p = {"sortby": "created_at", "pageSize": 200, "date_from": "2000-01-01", "date_to": "2999-12-31"}
st, jall, _ = search_json(p)
check("date:full-range-equals-baseline",
      st == 200 and isinstance(jall, dict) and jall.get("recordsFiltered") == BASE_TOTAL,
      "cf=%s base=%s" % (jall.get("recordsFiltered") if isinstance(jall, dict) else None, BASE_TOTAL))

# ==================== 6. 分页与 keyset 游标矩阵 ====================
def fetch_pages_offset(params, max_pages=60):
    ids = []
    total = None
    page = 1
    while page <= max_pages:
        p = {**params, "page": page}
        st, j, _ = search_json(p)
        if st != 200 or not isinstance(j, dict):
            return None, None, "page %d status=%d" % (page, st)
        if total is None:
            total = j.get("recordsFiltered")
        elif j.get("recordsFiltered") != total:
            return None, None, "recordsFiltered changed %s -> %s at page %d" % (total, j.get("recordsFiltered"), page)
        rows = items(j)
        if not rows:
            break
        ids.extend(item_key(x) for x in rows)
        if len(rows) < j.get("pageSize", params.get("pageSize", 20)):
            break
        page += 1
    return ids, total, ""


def fetch_pages_cursor(params, max_pages=80):
    ids = []
    total = None
    cursor = ""
    for step in range(max_pages):
        p = dict(params)
        if cursor:
            p["cursor"] = cursor
        st, j, _ = search_json(p)
        if st != 200 or not isinstance(j, dict):
            return None, None, "cursor step %d status=%d" % (step, st)
        if total is None:
            total = j.get("recordsFiltered")
        elif j.get("recordsFiltered") != total:
            return None, None, "recordsFiltered changed %s -> %s at step %d" % (total, j.get("recordsFiltered"), step)
        rows = items(j)
        if not rows:
            break
        ids.extend(item_key(x) for x in rows)
        nxt = j.get("next_cursor") or ""
        if not nxt:
            if len(rows) >= j.get("pageSize", params.get("pageSize", 20)):
                return None, None, "full page without next_cursor at step %d" % step
            break
        if nxt == cursor:
            return None, None, "cursor did not advance"
        cursor = nxt
    return ids, total, ""


KEY_SPECS = []
for sortby in ("id", "date_added", "created_at", "updated_at"):
    for order in ("asc", "desc"):
        for fname, filt in (("plain", ""), ("filter", TERM)):
            KEY_SPECS.append((sortby, order, fname, filt))
if CAT_IDS:
    KEY_SPECS.append(("created_at", "desc", "filter+cat", TERM))

for sortby, order, fname, filt in KEY_SPECS:
    params = {"sortby": sortby, "order": order, "pageSize": 3}
    if filt:
        params["filter"] = filt
    if fname == "filter+cat":
        params["category"] = CAT_STR[0]
    name = "keyset:%s/%s/%s" % (sortby, order, fname)
    c_ids, c_total, err = fetch_pages_cursor(params)
    if err:
        check(name + ":cursor-walk", False, err)
        continue
    o_ids, o_total, oerr = fetch_pages_offset(params)
    if oerr:
        check(name + ":offset-walk", False, oerr)
        continue
    check(name + ":no-dup", len(c_ids) == len(set(c_ids)), "n=%d unique=%d" % (len(c_ids), len(set(c_ids))))
    check(name + ":cursor-eq-offset", c_ids == o_ids, "cursor=%s offset=%s" % (c_ids[:8], o_ids[:8]))
    check(name + ":total-consistent", c_total == o_total, "%s vs %s" % (c_total, o_total))
    check(name + ":walk-covers-total", len(c_ids) == c_total, "len=%d total=%s" % (len(c_ids), c_total))

# 非 keyset 排序 + cursor 不应 500；深翻页返回空且总数不变
for sortby in ("title", "release_at", "size", "relevance", "RANDOM()"):
    p = {"sortby": sortby, "pageSize": 4, "cursor": "2024-01-01T00:00:00|2"}
    st, j, _ = search_json(p)
    assert_normal_shape("nonkeyset-cursor:" + sortby, p, st, j)
st, jdeep, _ = search_json({"page": 100000, "pageSize": 3, "sortby": "created_at", "order": "desc"})
check("deep:page100000-empty-same-total",
      st == 200 and isinstance(jdeep, dict) and jdeep.get("data") == [] and jdeep.get("recordsFiltered") == BASE_TOTAL,
      "cf=%s n=%d" % (jdeep.get("recordsFiltered") if isinstance(jdeep, dict) else None,
                      len(jdeep.get("data") or []) if isinstance(jdeep, dict) else -1))

# ==================== 7. 合集过滤与 tank_order ====================
if not TANK:
    skip("tankoubon-filter", "无含成员合集数据")
else:
    tid = TANK["tankoubon_id"]
    children = list(TANK.get("children") or [])
    p = {"tankoubon_id": tid, "pageSize": 200}
    st, jt, _ = search_json(p)
    if assert_normal_shape("tank:filter", p, st, jt):
        got = [x.get("arcid") for x in items(jt) if x.get("type") == "archive"]
        check("tank:filter-members", sorted(got) == sorted(children), "got=%s children=%s" % (got, children))
    p = {"tankoubon_id": tid, "sortby": "tank_order", "order": "asc", "pageSize": 200}
    st, ja, _ = search_json(p)
    if assert_normal_shape("tank:order-asc", p, st, ja):
        got = [x.get("arcid") for x in items(ja) if x.get("type") == "archive"]
        check("tank:order-asc-matches-children", got == children, "got=%s children=%s" % (got, children))
    p["order"] = "desc"
    st, jd, _ = search_json(p)
    if assert_normal_shape("tank:order-desc", p, st, jd):
        got = [x.get("arcid") for x in items(jd) if x.get("type") == "archive"]
        check("tank:order-desc-reversed", got == list(reversed(children)), "got=%s children=%s" % (got, children))
    p = {"groupby_tanks": "true", "tankoubon_id": tid, "pageSize": 100}
    st, jg, _ = search_json(p)
    if assert_normal_shape("tank:groupby", p, st, jg):
        rows = items(jg)
        check("tank:groupby-only-requested", len(rows) == 1 and rows[0].get("type") == "tankoubon"
              and rows[0].get("tankoubon_id") == tid and jg.get("recordsFiltered") == 1,
              "rows=%s cf=%s" % ([item_key(x) for x in rows], jg.get("recordsFiltered")))
    p = {"tankoubon_id": tid, "filter": TERM, "pageSize": 200}
    st, jf, _ = search_json(p)
    if assert_normal_shape("tank:filter+term", p, st, jf):
        got = [x.get("arcid") for x in items(jf)]
        check("tank:filter+term-subset", set(got) <= set(children), "got=%s" % got)
    for extra in ({"category_ids": str(CAT_IDS[0])} if CAT_IDS else {},
                  {"date_from": DATE_MID},
                  {"favoriteonly": "true"},
                  {"untaggedonly": "true"},
                  {"newonly": "true"}):
        p = {"tankoubon_id": tid, "pageSize": 200, **extra}
        st, jx, _ = search_json(p)
        assert_normal_shape("tank:combo-" + list(extra.keys())[0], p, st, jx)
    p = {"groupby_tanks": "true", "pageSize": 100}
    st, jgall, _ = search_json(p)
    if assert_normal_shape("tank:groupby-all", p, st, jgall):
        ks = [item_key(x) for x in items(jgall)]
        check("tank:groupby-unique", len(ks) == len(set(ks)), str(ks[:10]))

# ==================== 8. 语言翻译矩阵 ====================
if not TRANS:
    skip("translation", "库中没有可检索的标签翻译样本")
else:
    full_tag = TRANS["tag"]
    text = TRANS["text"]
    lang = TRANS["lang"]
    p_raw = {"filter": full_tag + "$", "pageSize": 50}
    st, jraw, _ = search_json(p_raw)
    raw_ids = [x.get("arcid") for x in items(jraw) if x.get("type") == "archive"]
    p_tr = {**p_raw, "lang": lang}
    st, jtr, _ = search_json(p_tr)
    if assert_normal_shape("trans:filtered", p_tr, st, jtr):
        for x in items(jtr):
            if x.get("type") == "archive" and full_tag in tags_of(x):
                pass
            elif x.get("type") == "archive" and x.get("arcid") in raw_ids:
                check("trans:translated-tag", text in (x.get("tags") or ""), "arcid=%s tags=%s" % (x.get("arcid"), x.get("tags")))
        check("trans:same-ids", [x.get("arcid") for x in items(jtr) if x.get("type") == "archive"] == raw_ids)
    # 未知语言保持原文
    p_xx = {**p_raw, "lang": "xx"}
    st, jxx, _ = search_json(p_xx)
    if assert_normal_shape("trans:unknown-lang", p_xx, st, jxx):
        raw_tags = {x.get("arcid"): tags_of(x) for x in items(jraw) if x.get("type") == "archive"}
        check("trans:unknown-keeps-raw",
              all(tags_of(x) == raw_tags.get(x.get("arcid")) for x in items(jxx) if x.get("type") == "archive"))
    # 翻译词反查 + lang
    p = {"filter": text, "pageSize": 50, "lang": lang}
    st, jtf, _ = search_json(p)
    if assert_normal_shape("trans:search-by-translation", p, st, jtf):
        check("trans:search-hit", any(full_tag in tags_of(x) or text in (x.get("tags") or "") for x in items(jtf))
              or jtf.get("recordsFiltered", 0) > 0, "cf=%s" % jtf.get("recordsFiltered"))
    # 缓存 lang 隔离：raw -> lang -> raw -> lang
    st, a1 = search(p_raw)[0], search(p_raw)[1]
    st, b1 = search(p_tr)[0], search(p_tr)[1]
    st, a2 = search(p_raw)[0], search(p_raw)[1]
    st, b2 = search(p_tr)[0], search(p_tr)[1]
    check("trans:cache-lang-isolation", a1 == a2 and b1 == b2 and a1 != b1)

# ==================== 9. 过滤器语义专项 ====================
if EXACT_TAG:
    st, jt, _ = search_json({"filter": EXACT_TAG + "$", "pageSize": 200})
    if assert_normal_shape("filter:exact-tag", {"filter": EXACT_TAG + "$"}, st, jt):
        bad = [x.get("arcid") for x in items(jt) if x.get("type") == "archive" and EXACT_TAG not in tags_of(x)]
        check("filter:exact-tag-all-have-tag", not bad, str(bad[:5]))
    st, jn, _ = search_json({"filter": "-" + EXACT_TAG + "$", "pageSize": 200})
    if assert_normal_shape("filter:exclude-exact-tag", {"filter": "-" + EXACT_TAG + "$"}, st, jn):
        bad = [x.get("arcid") for x in items(jn) if x.get("type") == "archive" and EXACT_TAG in tags_of(x)]
        check("filter:exclude-tag-none-have", not bad, str(bad[:5]))
    p_q = {"filter": '"' + EXACT_TAG + '$"', "pageSize": 200}
    st, jq, _ = search_json(p_q)
    if assert_normal_shape("filter:quoted-exact-tag", p_q, st, jq):
        check("filter:quoted-exact-tag-eq", jq.get("recordsFiltered") == jt.get("recordsFiltered"),
              "%s vs %s" % (jq.get("recordsFiltered"), jt.get("recordsFiltered")))
    if " " in EXACT_TAG:
        p_qs = {"filter": '"' + EXACT_TAG + '$"', "pageSize": 50}
        st, jqs, _ = search_json(p_qs)
        check("filter:quoted-tag-with-space", st == 200 and isinstance(jqs, dict) and jqs.get("recordsFiltered", 0) > 0)
    # 负向标签 + 普通词组合
    st, jneg, _ = search_json({"filter": TERM + " -" + EXACT_TAG + "$", "pageSize": 200})
    if assert_normal_shape("filter:term-minus-tag", {"filter": TERM + " -" + EXACT_TAG + "$"}, st, jneg):
        bad = [x.get("arcid") for x in items(jneg) if x.get("type") == "archive" and EXACT_TAG in tags_of(x)]
        check("filter:term-minus-tag-none", not bad, str(bad[:5]))

if SUMMARY_TERM:
    term, arcid = SUMMARY_TERM
    p = {"filter": term, "sortby": "relevance", "pageSize": 50}
    st, js, _ = search_json(p)
    if assert_normal_shape("filter:summary-term", p, st, js):
        ids = [x.get("arcid") for x in items(js) if x.get("type") == "archive"]
        check("filter:summary-relevance-hit", arcid in ids, "term=%r target=%s ids=%s" % (term, arcid, ids))
else:
    skip("filter:summary-term", "未找到仅描述命中的词")

# 引号短语（用命中词所在归档的完整标题片段）
title_val = (TARGET_ARC.get("title") or "").strip()
if len(title_val) >= 2:
    phrase = title_val[: max(2, min(len(title_val), 12))]
    p = {"filter": '"' + phrase + '"', "pageSize": 50}
    st, jp, _ = search_json(p)
    if assert_normal_shape("filter:phrase", p, st, jp):
        check("filter:phrase-hit", jp.get("recordsFiltered", 0) > 0, "phrase=%r" % phrase)

# 多词 OR 语义：两个词合并命中数不少于任一个词
terms_two = []
for r in archives:
    for cand in collect_terms(r, ("title", "filename")):
        if cand == TERM:
            continue
        st2, j2, _ = search_json({"filter": cand, "pageSize": 50})
        if st2 == 200 and isinstance(j2, dict) and j2.get("recordsFiltered", 0) > 0:
            terms_two.append(cand)
            break
    if len(terms_two) >= 2:
        break
if len(terms_two) >= 2:
    t1, t2 = terms_two[0], terms_two[1]
    st, j1, _ = search_json({"filter": t1, "pageSize": 200})
    st, j2x, _ = search_json({"filter": t2, "pageSize": 200})
    st, ju, _ = search_json({"filter": t1 + " " + t2, "pageSize": 200})
    if assert_normal_shape("filter:multi-term", {"filter": t1 + " " + t2}, st, ju):
        check("filter:multi-term-or-count",
              ju.get("recordsFiltered", 0) >= max(j1.get("recordsFiltered", 0), j2x.get("recordsFiltered", 0)),
              "multi=%s t1=%s t2=%s" % (ju.get("recordsFiltered"), j1.get("recordsFiltered"), j2x.get("recordsFiltered")))

# ==================== 10. 缓存语义 ====================
tag_rand = "zcacheprobe" + str(random.randint(100000, 999999))
p = {"filter": tag_rand, "pageSize": 7}
st1, r1 = search(p)
st2, r2 = search(p)
check("cache:stable-repeat", st1 == 200 and st2 == 200 and r1 == r2, "status=%d/%d" % (st1, st2))
st, jr1, _ = search_json({"sortby": "RANDOM()", "pageSize": 5})
st, jr2, _ = search_json({"sortby": "RANDOM()", "pageSize": 5})
check("cache:random-bypass-shape",
      st == 200 and isinstance(jr1, dict) and isinstance(jr2, dict)
      and jr1.get("recordsFiltered") == jr2.get("recordsFiltered") and len(jr1.get("data") or []) == len(jr2.get("data") or []))
if CAT_IDS:
    p = {"aggregate_by": "category", "category_ids": str(CAT_IDS[0]), "pageSize": 3}
    st1, ja1 = search(p)
    st2, ja2 = search(p)
    check("cache:aggregate-stable", st1 == 200 and st2 == 200 and ja1 == ja2)
# 缓存键字段边界注入不应破坏结果
p1 = {"lang": "zh]:cur[Q", "pageSize": 3}
p2 = {"lang": "zh", "cursor": "Q]:cur[", "pageSize": 3}
st1, j1x, _ = search_json(p1)
st2, j2x, _ = search_json(p2)
check("cache:key-injection-distinct", st1 == 200 and st2 == 200 and isinstance(j1x, dict) and isinstance(j2x, dict),
      "status=%d/%d" % (st1, st2))

# ==================== 11. 核心维度笛卡尔组合 ====================
FILTERS = [("empty", ""), ("term", TERM)]
if EXACT_TAG:
    FILTERS.append(("exact_tag", EXACT_TAG + "$"))
CAT_CHOICES = [("all", {})]
if CAT_STR:
    CAT_CHOICES.append(("cat", {"category": CAT_STR[0]}))
FLAG_CHOICES = [("none", {}), ("new", {"newonly": "true"}),
                ("fav", {"favoriteonly": "true"}), ("untagged", {"untaggedonly": "true"})]
GROUP_CHOICES = [("flat", {}), ("grouped", {"groupby_tanks": "true"})]
SORT_CHOICES = ["title", "created_at", "relevance", "size"]
ORDER_CHOICES = ["asc", "desc"]
LANG_CHOICES = [""] + ([TRANS["lang"]] if TRANS else [])
combo_count = 0
for (fname, fval), (cname, cparams), (flname, flparams), (gname, gparams), sortby, order, lang in itertools.product(
        FILTERS, CAT_CHOICES, FLAG_CHOICES, GROUP_CHOICES, SORT_CHOICES, ORDER_CHOICES, LANG_CHOICES):
    params = {"pageSize": 10, "sortby": sortby, "order": order, **flparams, **cparams, **gparams}
    if fval:
        params["filter"] = fval
    if lang:
        params["lang"] = lang
    combo_count += 1
    st, j, _ = search_json(params)
    name = "combo#%d[%s/%s/%s/%s/%s/%s/%s]" % (combo_count, fname, cname, flname, gname, sortby, order, lang)
    if st != 200 or not isinstance(j, dict) or not isinstance(j.get("data"), list):
        check(name + ":status", False, "status=%d body=%s" % (st, str(j)[:120]))
        continue
    data = j.get("data")
    if not isinstance(j.get("recordsFiltered"), int) or j.get("recordsFiltered") != j.get("recordsTotal"):
        check(name + ":cf", False, str(j)[:120])
        continue
    keys = [item_key(x) for x in data]
    if len(keys) != len(set(keys)):
        check(name + ":dup", False, str(keys))
    if flname == "untagged" and gname == "flat":
        bad = [x.get("arcid") for x in data if x.get("type") == "archive" and (x.get("tags") or "") != ""]
        if bad:
            check(name + ":untagged", False, str(bad[:3]))
    if flname == "fav" and gname == "flat":
        bad = [x.get("arcid") for x in data if x.get("type") == "archive" and not x.get("isfavorite")]
        if bad:
            check(name + ":fav", False, str(bad[:3]))
    if flname == "new" and gname == "flat":
        bad = [x.get("arcid") for x in data if x.get("type") == "archive" and not x.get("isnew")]
        if bad:
            check(name + ":new", False, str(bad[:3]))
    if len(data) > params["pageSize"]:
        check(name + ":len", False, "len=%d" % len(data))

print("\n搜索矩阵完成: checks=%d matrix_combos=%d skipped=%d failed=%d" % (
    len(CHECKS), combo_count, len(SKIPS), len(FAILURES)))
if FAILURES:
    print("\n失败清单:")
    for n, d in FAILURES[:40]:
        print(" - %s :: %s" % (n, str(d)[:240]))
    sys.exit(1)
print("ALL PASS")
