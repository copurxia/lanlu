package lanlu_client_next.net

import std.collection.ArrayList
import std.fs.{Directory, Path, copy, exists, remove}

// 递归复制 RocksDB 目录：模拟「进程被 kill 后留下的目录」——不调用 close()，
// 因此 WAL 尚未 checkpoint，重开必须靠 RocksDB 的 recovery 重放。
private func copyDbTree(sourceDir: Path, targetDir: Path): Unit {
    if (!exists(targetDir)) {
        Directory.create(targetDir, recursive: true)
    }
    for (info in Directory.readFrom(sourceDir)) {
        let source = Path(info.path.toString())
        let target = targetDir.join(info.name)
        if (info.isDirectory()) {
            copyDbTree(source, target)
        } else {
            copy(source, to: target, overwrite: true)
        }
    }
}

private func makeSearchItems(): ArrayList<SearchItem> {
    let items = ArrayList<SearchItem>()
    for (i in 0..3) {
        let item = SearchItem()
        item.arcid = "arc:${i}"
        item.title = "标题${i}"
        item.pagecount = 10 + i
        items.add(item)
    }
    items
}

@Test
func offlineCacheRecoversUnclosedResponseAndProgressFromDirectorySnapshot(): Unit {
    let liveDir = testTempDir()
    let cache = OfflineCache.open(liveDir.toString()).getOrThrow()
    let responseBody = "{\"code\":0,\"message\":\"\",\"data\":[{\"id\":1,\"catid\":\"cat1\",\"name\":\"分类一\"}]}"
    cache.storeResponse("srv", "acct", "/api/categories", responseBody)
    cache.enqueueProgress("srv", "acct", "arc:1", 7)
    cache.markProgressFailed("srv", "acct", "arc:1", "connection refused")

    // 关键：不 close。快照里的 WAL 就是「崩溃后重开」需要 recovery 的状态。
    let snapshotDir = testTempDir()
    copyDbTree(liveDir, snapshotDir)
    let recovered = OfflineCache.open(snapshotDir.toString()).getOrThrow()

    @Expect(recovered.getResponse("srv", "acct", "/api/categories").getOrThrow(), responseBody)
    let entries = recovered.listProgressEntries("srv", "acct", limit: 64, includeBackoff: true)
    @Expect(entries.size, 1)
    @Expect(entries[0].arcid, "arc:1")
    @Expect(entries[0].page, 7)
    @Expect(entries[0].retryCount, 1)
    @Expect(entries[0].lastError, "connection refused")
    @Expect(entries[0].nextAttemptAt > 0, true)

    recovered.close()
    cache.close()
    remove(snapshotDir, recursive: true)
    remove(liveDir, recursive: true)
}

@Test
func offlineCacheRecoversUnclosedSearchObjectsFromDirectorySnapshot(): Unit {
    let liveDir = testTempDir()
    let cache = OfflineCache.open(liveDir.toString()).getOrThrow()
    let stored = cache.storeSearchItems("srv", "acct", "search:q1", "zh",
        SearchItemView.memory("search:q1", "zh", makeSearchItems())).getOrThrow()
    @Expect(stored.size, 3)

    let snapshotDir = testTempDir()
    copyDbTree(liveDir, snapshotDir)
    let recovered = OfflineCache.open(snapshotDir.toString()).getOrThrow()
    let view = recovered.openSearchItems("srv", "acct", "search:q1", "zh").getOrThrow()
    @Expect(view.size, 3)
    @Expect(view.itemAt(0).getOrThrow().title, "标题0")
    @Expect(view.itemAt(2).getOrThrow().pagecount, 12)
    // 账号/服务器隔离在恢复后仍然成立。
    @Expect(recovered.openSearchItems("srv", "other", "search:q1", "zh").isNone(), true)
    @Expect(recovered.openSearchItems("other", "acct", "search:q1", "zh").isNone(), true)

    recovered.close()
    cache.close()
    remove(snapshotDir, recursive: true)
    remove(liveDir, recursive: true)
}
