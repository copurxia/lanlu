import std.env.getVariable
import std.fs.{copy, Directory, exists, File, Path}
import std.collection.ArrayList
import std.process.{execute, executeWithOutput, ProcessRedirect}

private let LOGO_SOURCE = Path("assets/lanlu_logo_gold.png")
private let EMBEDDED_LOGO_OUTPUT = Path("src/ui/embedded_logo.cj")

// 将 logo PNG 字节内嵌为源码（EMBEDDED_LOGO_PNG），发布产物不再附带 PNG 文件。
// 生成内容与既有文件一致时跳过重写，避免每次构建都触发 ui 包重编译。
private func generateEmbeddedLogo(): Unit {
    let bytes = File.readFrom(LOGO_SOURCE)
    let builder = StringBuilder()
    builder.append("// 本文件由 build.cj 根据 assets/lanlu_logo_gold.png 自动生成，请勿手工修改。\n")
    builder.append("package lanlu_client_next.ui\n\n")
    builder.append("public let EMBEDDED_LOGO_PNG: Array<UInt8> = [\n")
    for (i in 0..bytes.size) {
        if (i % 16 == 0) {
            builder.append("    ")
        }
        builder.append(hexByte(bytes[i]))
        builder.append(",")
        if (i % 16 == 15) {
            builder.append("\n")
        } else {
            builder.append(" ")
        }
    }
    if (bytes.size % 16 != 0) {
        builder.append("\n")
    }
    builder.append("]\n")
    let generated = builder.toString()
    if (exists(EMBEDDED_LOGO_OUTPUT) && String.fromUtf8(File.readFrom(EMBEDDED_LOGO_OUTPUT)) == generated) {
        return
    }
    File.writeTo(EMBEDDED_LOGO_OUTPUT, generated.toArray())
}

private let HEX_CHARS = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F"]

private func hexByte(b: UInt8): String {
    "0x${HEX_CHARS[Int64(b) / 16]}${HEX_CHARS[Int64(b) % 16]}u8"
}

// fontkit native 静态库需与 cjpm 目标链接器匹配：
// - Linux：cargo 默认 target 与 cjpm 目标（x86_64-unknown-linux-gnu）一致，产物 libfontkit_native.a 可直接链接。
// - Windows：cargo 默认 host 为 MSVC，产物是 fontkit_native.lib，而 cjpm 的 x86_64-w64-mingw32 目标用
//   MinGW 链接器，需要以 GNU target 构建 libfontkit_native.a 并拷贝到 ffi.c 指向的 target/release 目录。
@When[os == "Windows"]
private func buildFontkitNative(): Int64 {
    let exitCode = execute("cargo",
        ["build", "--release", "--target", "x86_64-pc-windows-gnu", "--manifest-path",
            "../../packages/fontkit_ffi/native/Cargo.toml"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (exitCode != 0) {
        return exitCode
    }
    let built = Path("../../packages/fontkit_ffi/native/target/x86_64-pc-windows-gnu/release/libfontkit_native.a")
    let stagedDir = Path("../../packages/fontkit_ffi/native/target/release")
    if (!exists(stagedDir)) {
        Directory.create(stagedDir, recursive: true)
    }
    copy(built, to: stagedDir.join("libfontkit_native.a"), overwrite: true)
    0
}

@When[os != "Windows"]
private func buildFontkitNative(): Int64 {
    execute("cargo", ["build", "--release", "--manifest-path", "../../packages/fontkit_ffi/native/Cargo.toml"],
        stdOut: ProcessRedirect.Inherit, stdErr: ProcessRedirect.Inherit)
}

// webview native 与 fontkit native 遵循同一套 FFI 产物约定：Windows 下必须生成
// GNU 格式静态库，并暂存到 packages/webview/cjpm.toml 的 ffi.c 搜索目录。
@When[os == "Windows"]
private func buildWebviewNative(): Int64 {
    let exitCode = execute("cargo",
        ["build", "--release", "--target", "x86_64-pc-windows-gnu", "--manifest-path",
            "../../packages/webview/native/Cargo.toml"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (exitCode != 0) {
        return exitCode
    }
    let built = Path("../../packages/webview/native/target/x86_64-pc-windows-gnu/release/libwebview_native.a")
    let stagedDir = Path("../../packages/webview/native/target/release")
    if (!exists(stagedDir)) {
        Directory.create(stagedDir, recursive: true)
    }
    copy(built, to: stagedDir.join("libwebview_native.a"), overwrite: true)
    0
}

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
// `#include <ft2build.h>` 同样需要显式 -I（UCRT64 gcc 默认只搜 <prefix>/include）。
// <prefix> 由 MINGW_LIBRARY_PATH（<prefix>/lib）反推；也可用 MINGW_FREETYPE_INCLUDE_DIR
// 直接指定。取不到时返回空数组，让编译以原始的 "ft2build.h: No such file" 失败，
// 而不是掩盖成别的问题（与 Linux 侧 pkg-config 版同样的取舍）。
// 实测：GitHub run 47385264269「Build on Windows」第 12 步即
// "../../packages/libass_ffi/native/lanlu_ass_bridge.c:19:10: fatal error:
// ft2build.h: No such file or directory"。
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
private func buildSubtitleNative(): Int64 {
    let avStatus = execute("x86_64-w64-mingw32-gcc",
        ["-std=c11", "-Wall", "-Wextra", "-Werror", "-O2", "-c",
            "../../packages/libavformat_ffi/native/lanlu_avformat_bridge.c", "-o",
            "../../packages/libavformat_ffi/native/lanlu_avformat_bridge.o"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (avStatus != 0) {
        return avStatus
    }
    let avArchive = execute("ar",
        ["rcs", "../../packages/libavformat_ffi/native/liblanlu_avformat_bridge.a",
            "../../packages/libavformat_ffi/native/lanlu_avformat_bridge.o"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (avArchive != 0) {
        return avArchive
    }
    let assArgs = ["-std=c11", "-Wall", "-Wextra", "-Werror", "-O2"]
        .concat(freetypeCflags())
        .concat(
            ["-c", "../../packages/libass_ffi/native/lanlu_ass_bridge.c", "-o",
                "../../packages/libass_ffi/native/lanlu_ass_bridge.o"])
    let assStatus = execute("x86_64-w64-mingw32-gcc", assArgs, stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (assStatus != 0) {
        return assStatus
    }
    execute("ar",
        ["rcs", "../../packages/libass_ffi/native/liblanlu_ass_bridge.a",
            "../../packages/libass_ffi/native/lanlu_ass_bridge.o"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
}

@When[os != "Windows"]
private func buildSubtitleNative(): Int64 {
    let avStatus = execute("cc",
        ["-std=c11", "-Wall", "-Wextra", "-Werror", "-O2", "-fPIC", "-c",
            "../../packages/libavformat_ffi/native/lanlu_avformat_bridge.c", "-o",
            "../../packages/libavformat_ffi/native/lanlu_avformat_bridge.o"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (avStatus != 0) {
        return avStatus
    }
    let avArchive = execute("ar",
        ["rcs", "../../packages/libavformat_ffi/native/liblanlu_avformat_bridge.a",
            "../../packages/libavformat_ffi/native/lanlu_avformat_bridge.o"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
    if (avArchive != 0) {
        return avArchive
    }
    let assArgs = ["-std=c11", "-Wall", "-Wextra", "-Werror", "-O2", "-fPIC"]
        .concat(freetypeCflags())
        .concat(
            ["-c", "../../packages/libass_ffi/native/lanlu_ass_bridge.c", "-o",
                "../../packages/libass_ffi/native/lanlu_ass_bridge.o"])
    let assStatus = execute("cc", assArgs, stdOut: ProcessRedirect.Inherit, stdErr: ProcessRedirect.Inherit)
    if (assStatus != 0) {
        return assStatus
    }
    execute("ar",
        ["rcs", "../../packages/libass_ffi/native/liblanlu_ass_bridge.a",
            "../../packages/libass_ffi/native/lanlu_ass_bridge.o"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
}

@When[os != "Windows"]
private func buildWebviewNative(): Int64 {
    execute("cargo", ["build", "--release", "--manifest-path", "../../packages/webview/native/Cargo.toml"],
        stdOut: ProcessRedirect.Inherit, stdErr: ProcessRedirect.Inherit)
}

@When[os != "Windows"]
private func buildLwpNative(): Int64 {
    // 引擎最终可执行文件引用 lwp_*（lwp_trace_open/replay 等由 C 侧提供）；
    // liblwp_native.so 必须先于链接产出（CI 的测试步骤原本才构建它，顺序太晚）。
    execute("bash", ["../../packages/lwp/native/build.sh"], stdOut: ProcessRedirect.Inherit,
        stdErr: ProcessRedirect.Inherit)
}

@When[os == "Windows"]
private func buildLwpNative(): Int64 {
    // Windows 目标不链接 lwp 原生库：apps/desktop 的 x86_64-w64-mingw32 link-option
    // 没有 -llwp_native，packages/lwp 的 [ffi.c] 也是空的（cjpm 不会校验该库存在）。
    // 此前只有非 Windows 变体，而 main() 无条件调用，Windows 上编译 build.cj 直接报
    // "undeclared identifier 'buildLwpNative'"（GitHub windows-build 长期红，
    // run 46370469996 / 46447230540 实测）。这里补一个 no-op 变体让脚本可编译。
    0
}

// pre-test 只在原生产物缺失时补建（例如直接执行 cjpm test 而未先 build）。
// CI 的 Build client-next（pre-build）已生成这些产物；pre-test 再跑一遍 cargo
// 构建会在 runner 缓存脏时静默挂死（run 1875 与 1877 各 30–40 分钟，2400s
// 看门狗也救不了），且重复构建本身没有收益。
private func preTestArtifactsReady(): Bool {
    if (!exists(Path("../../packages/lwp/lib/liblwp_native.so"))) {
        return false
    }
    if (!exists(Path("../../packages/fontkit_ffi/native/target/release/libfontkit_native.a"))) {
        return false
    }
    if (!exists(Path("../../packages/webview/native/target/release/libwebview_native.a"))) {
        return false
    }
    if (!exists(Path("../../packages/libavformat_ffi/native/liblanlu_avformat_bridge.a"))) {
        return false
    }
    if (!exists(Path("../../packages/libass_ffi/native/liblanlu_ass_bridge.a"))) {
        return false
    }
    if (!exists(Path("src/ui/embedded_logo.cj"))) {
        return false
    }
    return true
}

private func buildNativeArtifacts(): Int64 {
    let lwpExitCode = buildLwpNative()
    if (lwpExitCode != 0) {
        return lwpExitCode
    }
    let exitCode = buildFontkitNative()
    if (exitCode != 0) {
        return exitCode
    }
    let webviewExitCode = buildWebviewNative()
    if (webviewExitCode != 0) {
        return webviewExitCode
    }
    let subtitleExitCode = buildSubtitleNative()
    if (subtitleExitCode != 0) {
        return subtitleExitCode
    }
    // logo 字节内嵌为源码；源资源缺失或生成失败都属于打包错误，直接让构建失败。
    generateEmbeddedLogo()
    0
}

main(args: Array<String>): Int64 {
    if (args.size == 0) {
        return 0
    }
    match (args[0]) {
        case "pre-build" | "pre-run" => buildNativeArtifacts()
        case "pre-test" =>
            if (preTestArtifactsReady()) {
                0
            } else {
                buildNativeArtifacts()
            }
        case _ => 0
    }
}
