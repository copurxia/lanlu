import std.env.getVariable
import std.collection.ArrayList
import std.process.{execute, executeWithOutput, ProcessRedirect}

private let SOURCE = "native/lanlu_ass_bridge.c"
private let OBJECT = "native/lanlu_ass_bridge.o"
private let LIBRARY = "native/liblanlu_ass_bridge.a"

// Ubuntu 把 freetype 头文件放在 /usr/include/freetype2，桥里的 `#include <ft2build.h>`
// 需要额外的 -I；路径随发行版与 pkg-config 前缀而变，不能硬编码。取不到时返回空
// 数组，让编译以原始的 "ft2build.h: No such file" 失败，而不是掩盖成别的问题。
@When[os != "Windows"]
private func freetypeCflags(): Array<String> {
    try {
        let (code, out, _) = executeWithOutput("pkg-config", ["--cflags", "freetype2"])
        if (code != 0) {
            return Array<String>()
        }
        let flags = ArrayList<String>()
        for (part in String.fromUtf8(out).trimAscii().split(" ")) {
            if (part.size > 0) {
                flags.add(part)
            }
        }
        return flags.toArray()
    } catch (e: Exception) {
        return Array<String>()
    }
}

// Windows（MSYS2 UCRT64）：freetype 头装在 <prefix>/include/freetype2，桥里的
// `#include <ft2build.h>` 需要显式 -I。<prefix> 由 MINGW_LIBRARY_PATH（<prefix>/lib）
// 反推；也可用 MINGW_FREETYPE_INCLUDE_DIR 直接指定。取不到时返回空数组，让编译以
// 原始的 "ft2build.h: No such file" 失败，而不是掩盖成别的问题。
// 实测：GitHub run 47446736252「Build on Windows」第 12 步——apps/desktop 的同类
// 问题修掉后，本包级 pre-build 以同样的 ft2build.h 报错接棒。
@When[os == "Windows"]
private func freetypeCflags(): Array<String> {
    var dir = getVariable("MINGW_FREETYPE_INCLUDE_DIR") ?? ""
    if (dir.size == 0) {
        let libDir = getVariable("MINGW_LIBRARY_PATH") ?? ""
        if (libDir.size == 0 || !libDir.endsWith("/lib")) {
            return Array<String>()
        }
        dir = libDir[0..libDir.size - 4] + "/include/freetype2"
    }
    return ["-I" + dir]
}

@When[os == "Windows"]
private func compileBridge(): Int64 {
    let args = ["-std=c11", "-Wall", "-Wextra", "-Werror", "-O2"]
        .concat(freetypeCflags())
        .concat(["-c", SOURCE, "-o", OBJECT])
    let compileStatus = execute("x86_64-w64-mingw32-gcc", args, stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (compileStatus != 0) {
        return compileStatus
    }
    execute("ar", ["rcs", LIBRARY, OBJECT], stdOut: ProcessRedirect.Inherit, stdErr: ProcessRedirect.Inherit)
}

@When[os != "Windows"]
private func compileBridge(): Int64 {
    let args = ["-std=c11", "-Wall", "-Wextra", "-Werror", "-O2", "-fPIC"]
        .concat(freetypeCflags())
        .concat(["-c", SOURCE, "-o", OBJECT])
    let compileStatus = execute("cc", args, stdOut: ProcessRedirect.Inherit, stdErr: ProcessRedirect.Inherit)
    if (compileStatus != 0) {
        return compileStatus
    }
    execute("ar", ["rcs", LIBRARY, OBJECT], stdOut: ProcessRedirect.Inherit, stdErr: ProcessRedirect.Inherit)
}

main(args: Array<String>): Int64 {
    if (args.size == 0) {
        return 0
    }
    match (args[0]) {
        case "pre-build" | "pre-test" | "pre-run" => compileBridge()
        case _ => 0
    }
}
