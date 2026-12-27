// Host regression test for the OHOS rocksdb bridge (rocksdb_bridge_ohos.c).
// Covers: default-CF put/get, column-family isolation, prefix iteration order,
// write batch, delete, and file persistence round-trip.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void* rocksdb_open_column_families(void* o, const char* n, int num, void* names, void* cfopts, void* handles, void* err);
void* rocksdb_create_column_family(void* db, void* o, const char* n, void* err);
void* rocksdb_writebatch_create(void);
void rocksdb_writebatch_put_cf(void* p, void* cf, const char* k, unsigned kl, const char* v, unsigned vl);
void rocksdb_writebatch_delete_range(void* p, const char* s, unsigned sl, const char* e, unsigned el);
void rocksdb_writebatch_delete_range_cf(void* p, void* cf, const char* s, unsigned sl, const char* e, unsigned el);
void rocksdb_write(void* db, void* o, void* p, void* err);
void rocksdb_put_cf(void* db, void* o, void* cf, const char* k, unsigned kl, const char* v, unsigned vl, void* err);
unsigned char* rocksdb_get_cf(void* db, void* o, void* cf, const char* k, unsigned kl, unsigned* vallen, void* err);
void rocksdb_put(void* db, void* o, const char* k, unsigned kl, const char* v, unsigned vl, void* err);
unsigned char* rocksdb_get(void* db, void* o, const char* k, unsigned kl, unsigned* vallen, void* err);
void* rocksdb_create_iterator_cf(void* db, void* o, void* cf);
void* rocksdb_create_iterator(void* db, void* o);
void rocksdb_iter_seek_to_first(void* it);
void rocksdb_iter_seek(void* it, const char* k, unsigned kl);
unsigned char rocksdb_iter_valid(void* it);
unsigned char* rocksdb_iter_key(void* it, unsigned* l);
unsigned char* rocksdb_iter_value(void* it, unsigned* l);
void rocksdb_iter_next(void* it);
void rocksdb_iter_destroy(void* it);
void rocksdb_delete_cf(void* db, void* o, void* cf, const char* k, unsigned kl, void* err);
void rocksdb_flush(void* db, void* o, void* err);

static int fails = 0;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); fails++; } } while (0)

static int get_eq(void* db, const char* key, const char* want, int cf, void* cfh) {
    unsigned n = 0;
    unsigned char* v = cf ? rocksdb_get_cf(db, 0, cfh, key, (unsigned)strlen(key), &n, 0)
                         : rocksdb_get(db, 0, key, (unsigned)strlen(key), &n, 0);
    if (!v) return want == 0;
    int ok = want && n == strlen(want) && memcmp(v, want, n) == 0;
    free(v);
    return ok;
}

int main(int argc, char** argv) {
    const char* dir = argv[1];
    char path[1024];
    snprintf(path, sizeof path, "%s/db", dir);

    const char* cfs[2] = {"meta", "objects"};
    void* handles[2] = {0, 0};
    void* db = rocksdb_open_column_families(0, path, 2, (void*)cfs, 0, handles, 0);
    CHECK(db, "open db");
    void* meta = handles[0];
    void* objects = handles[1];
    CHECK(meta && objects && meta != objects, "distinct cf handles");

    rocksdb_put(db, 0, "plain", 5, "v0", 2, 0);
    rocksdb_put_cf(db, 0, meta, "schema", 6, "v3", 2, 0);
    CHECK(get_eq(db, "plain", "v0", 0, 0), "default cf put/get");
    CHECK(get_eq(db, "schema", "v3", 1, meta), "meta cf put/get");
    // 同一 key 在两个 cf 中必须互相隔离
    rocksdb_put_cf(db, 0, objects, "schema", 6, "other", 5, 0);
    CHECK(get_eq(db, "schema", "v3", 1, meta), "cf isolation (meta)");
    CHECK(get_eq(db, "schema", "other", 1, objects), "cf isolation (objects)");

    // 批处理
    void* b = rocksdb_writebatch_create();
    rocksdb_writebatch_put_cf(b, objects, "k1", 2, "a", 1);
    rocksdb_writebatch_put_cf(b, objects, "k2", 2, "b", 1);
    rocksdb_write(db, 0, b, 0);
    CHECK(get_eq(db, "k1", "a", 1, objects), "batch k1");
    CHECK(get_eq(db, "k2", "b", 1, objects), "batch k2");

    // 前缀迭代顺序：objects cf 里 k1<k2<schema
    void* it = rocksdb_create_iterator_cf(db, 0, objects);
    rocksdb_iter_seek_to_first(it);
    CHECK(rocksdb_iter_valid(it), "iter valid");
    unsigned kl = 0;
    unsigned char* k = rocksdb_iter_key(it, &kl);
    CHECK(k && kl == 2 && memcmp(k, "k1", 2) == 0, "iter first key");
    rocksdb_iter_next(it);
    k = rocksdb_iter_key(it, &kl);
    CHECK(k && kl == 2 && memcmp(k, "k2", 2) == 0, "iter second key");
    rocksdb_iter_destroy(it);

    // seek
    it = rocksdb_create_iterator_cf(db, 0, objects);
    rocksdb_iter_seek(it, "k2", 2);
    k = rocksdb_iter_key(it, &kl);
    CHECK(k && kl == 2 && memcmp(k, "k2", 2) == 0, "iter seek");
    rocksdb_iter_destroy(it);

    // 删除
    rocksdb_delete_cf(db, 0, objects, "k1", 2, 0);
    CHECK(get_eq(db, "k1", 0, 1, objects), "delete");

    // 批处理按区间替换（查询快照重写路径）：delete_range 仅删本列族半开区间，
    // 随后 put 生效，其他列族/区间外 key 保留。
    rocksdb_put_cf(db, 0, meta, "keep", 4, "1", 1, 0);
    rocksdb_put_cf(db, 0, objects, "r/a", 3, "old", 3, 0);
    rocksdb_put_cf(db, 0, objects, "r/b", 3, "old", 3, 0);
    rocksdb_put_cf(db, 0, objects, "r/z", 3, "keep", 4, 0);
    void* rb = rocksdb_writebatch_create();
    rocksdb_writebatch_delete_range_cf(rb, objects, "r/", 2, "r/z", 3);
    rocksdb_writebatch_put_cf(rb, objects, "r/a", 3, "new", 3);
    rocksdb_write(db, 0, rb, 0);
    CHECK(get_eq(db, "r/a", "new", 1, objects), "delete_range then put");
    CHECK(get_eq(db, "r/b", 0, 1, objects), "delete_range removed b");
    CHECK(get_eq(db, "r/z", "keep", 1, objects), "delete_range exclusive end");
    CHECK(get_eq(db, "keep", "1", 1, meta), "delete_range cf isolated");
    rocksdb_put(db, 0, "dr/x", 4, "old", 3, 0);
    rocksdb_put(db, 0, "dr/y", 4, "old", 3, 0);
    rocksdb_writebatch_delete_range(rb, "dr/", 3, "dr/z", 4);
    rocksdb_write(db, 0, rb, 0);
    CHECK(get_eq(db, "dr/x", 0, 0, 0), "delete_range default cf removed");
    CHECK(get_eq(db, "dr/y", 0, 0, 0), "delete_range default cf removed y");
    rocksdb_flush(db, 0, 0);

    // 落盘后重新打开（open 会 load 同一文件）
    const char* cfs2[2] = {"meta", "objects"};
    void* h2[2] = {0, 0};
    void* db2 = rocksdb_open_column_families(0, path, 2, (void*)cfs2, 0, h2, 0);
    CHECK(get_eq(db2, "plain", "v0", 0, 0), "persist default cf");
    CHECK(get_eq(db2, "schema", "v3", 1, h2[0]), "persist meta cf");
    CHECK(get_eq(db2, "k2", "b", 1, h2[1]), "persist objects cf");
    CHECK(get_eq(db2, "k1", 0, 1, h2[1]), "persist delete");
    CHECK(get_eq(db2, "r/a", "new", 1, h2[1]), "persist delete_range put");
    CHECK(get_eq(db2, "r/b", 0, 1, h2[1]), "persist delete_range removal");
    CHECK(get_eq(db2, "dr/x", 0, 0, 0), "persist default cf delete_range");

    // 两个 DB 实例同时打开（设置库 + 离线缓存预热）：内存表与落盘必须互相隔离
    char pathA[1024], pathB[1024];
    snprintf(pathA, sizeof pathA, "%s/settings", dir);
    snprintf(pathB, sizeof pathB, "%s/cache", dir);
    const char* cfsA[2] = {"meta", "objects"};
    void* hA[2] = {0, 0};
    void* dbA = rocksdb_open_column_families(0, pathA, 2, (void*)cfsA, 0, hA, 0);
    const char* cfsB[2] = {"meta", "objects"};
    void* hB[2] = {0, 0};
    void* dbB = rocksdb_open_column_families(0, pathB, 2, (void*)cfsB, 0, hB, 0);
    CHECK(dbA && dbB && dbA != dbB, "two dbs open");
    rocksdb_put(dbA, 0, "settings", 8, "A", 1, 0);
    rocksdb_put(dbB, 0, "settings", 8, "B", 1, 0);
    CHECK(get_eq(dbA, "settings", "A", 0, 0), "dbA isolated");
    CHECK(get_eq(dbB, "settings", "B", 0, 0), "dbB isolated");
    rocksdb_put_cf(dbA, 0, hA[1], "only-a", 6, "1", 1, 0);
    CHECK(get_eq(dbB, "only-a", 0, 1, hB[1]), "dbB does not see dbA cf write");
    rocksdb_flush(dbA, 0, 0);
    CHECK(get_eq(dbB, "settings", "B", 0, 0), "dbB survives dbA save");
    void* hA2[2] = {0, 0};
    void* dbA2 = rocksdb_open_column_families(0, pathA, 2, (void*)cfsA, 0, hA2, 0);
    void* hB2[2] = {0, 0};
    void* dbB2 = rocksdb_open_column_families(0, pathB, 2, (void*)cfsB, 0, hB2, 0);
    CHECK(get_eq(dbA2, "settings", "A", 0, 0), "dbA persisted");
    CHECK(get_eq(dbA2, "only-a", "1", 1, hA2[1]), "dbA cf persisted");
    CHECK(get_eq(dbB2, "settings", "B", 0, 0), "dbB persisted");
    CHECK(get_eq(dbB2, "only-a", 0, 1, hB2[1]), "dbB cf not polluted");

    if (fails == 0) printf("ok: rocksdb bridge (all checks)\n");
    return fails ? 1 : 0;
}
