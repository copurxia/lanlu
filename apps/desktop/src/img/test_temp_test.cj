package lanlu_client_next.img

import std.env.getVariable
import std.fs.{Directory, Path, exists}

// 测试临时目录：TMPDIR/TEMP/HOME → 都没有时直接失败，绝不回退到仓库工作目录。
// 替代历史上的 `Directory.createTemp(Path("."))`（会把 tmpDir*/cover.img 写进 cwd，
// 并行执行时污染工作目录，见 issue #26）。
func testTempDir(): Path {
    for (name in ["TMPDIR", "TEMP", "TMP", "HOME"]) {
        match (getVariable(name)) {
            case Some(value) =>
                if (value.size > 0 && exists(Path(value))) {
                    try {
                        return Directory.createTemp(Path(value))
                    } catch (_: Exception) {
                        ()
                    }
                }
            case None => ()
        }
    }
    throw Exception("no writable temp base (TMPDIR/TEMP/TMP/HOME are all unset)")
}
