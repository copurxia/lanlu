package lanlu_client_next

import lanlu_client_next.app.*
import lanlu_client_next.testing.*

import std.convert.Parsable
import std.env.{getCommandLine, getVariable}

// 快照装置命令行入口：数据播种已收敛到 lanlu_client_next.testing.fixtures（与页面级
// UI 自动化共用同一份 fixture）；这里只负责解析 --seed-* / 视图态开关并转调 fixture。

public func harnessSeedMode(): String {
    let envMode = getVariable("LANLU_SEED") ?? ""
    if (envMode.size > 0) {
        return envMode
    }
    for (a in getCommandLine()) {
        if (a == "--seed-browse") { return "browse" }
        if (a == "--seed-search") { return "search" }
        if (a == "--seed-shelf") { return "shelf" }
        if (a == "--seed-detail") { return "detail" }
        if (a == "--seed-metadata") { return "metadata" }
        if (a == "--seed-tank") { return "tank" }
        if (a == "--seed-settings") { return "settings" }
        if (a == "--seed-reader") { return "reader" }
    }
    ""
}

public func harnessWindowWidth(): Int32 {
    let args = getCommandLine()
    var i = 0
    while (i + 1 < args.size) {
        if (args[i] == "--width") {
            return Int32(Int64.parse(args[i + 1]))
        }
        i++
    }
    1440
}

public func harnessWindowHeight(): Int32 {
    let args = getCommandLine()
    var i = 0
    while (i + 1 < args.size) {
        if (args[i] == "--height") {
            return Int32(Int64.parse(args[i + 1]))
        }
        i++
    }
    900
}

public func harnessHasArg(flag: String): Bool {
    for (a in getCommandLine()) {
        if (a == flag) { return true }
    }
    false
}

private func snapshotFixtureOptions(): FixtureOptions {
    let options = FixtureOptions()
    if (harnessHasArg("--pv-list")) { options.pageViewIndex = 1 }
    if (harnessHasArg("--pv-tree")) { options.pageViewIndex = 2 }
    if (harnessHasArg("--mb-list")) { options.tankMemberViewIndex = 1 }
    options.shelfHistory = harnessHasArg("--shelf-history")
    options.readerEnd = harnessHasArg("--reader-end")
    options.readerNoChrome = harnessHasArg("--reader-nochrome")
    options.readerSettingsOpen = harnessHasArg("--reader-settings")
    options.readerSidebarOpen = harnessHasArg("--reader-sidebar")
    options.readerAudio = harnessHasArg("--reader-audio")
    options.readerHtml = harnessHasArg("--reader-html")
    options.readerDouble = harnessHasArg("--reader-double")
    options.readerRtl = harnessHasArg("--reader-rtl")
    options
}

public func seedLibrarySnapshot(model: AppModel, mode: String): Unit {
    let options = snapshotFixtureOptions()
    if (mode == "metadata") {
        if (harnessHasArg("--metadata-tank")) {
            seedTankDetail(model, options: options)
            model.openTankMetadataEditor("TANK_1")
        } else {
            seedArchiveDetail(model, options: options)
            model.openArchiveMetadataEditor("ARC_D1")
            if (harnessHasArg("--metadata-page")) {
                model.editMetadataPage(4)
            }
        }
        return
    }
    if (mode == "detail") {
        seedArchiveDetail(model, options: options)
        return
    }
    if (mode == "tank") {
        seedTankDetail(model, options: options)
        return
    }
    if (mode == "settings") {
        seedSettings(model)
        return
    }
    if (mode == "reader") {
        seedReader(model, options: options)
        return
    }
    if (mode == "shelf") {
        seedShelf(model, options: options)
        return
    }
    if (mode == "search") {
        seedSearch(model)
        return
    }
    seedBrowse(model)
}
