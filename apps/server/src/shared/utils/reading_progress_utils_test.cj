package lanlu.shared.utils

import std.unittest.*
import std.unittest.testmacro.*

@Test
func readingProgressCompletionDerivedFromPageCount(): Unit {
    @Expect(ReadingProgressUtils.isCompleted(0, 10i32), false)
    @Expect(ReadingProgressUtils.isCompleted(9, 10i32), false)
    @Expect(ReadingProgressUtils.isCompleted(10, 10i32), true)
    @Expect(ReadingProgressUtils.isCompleted(11, 10i32), true)
    @Expect(ReadingProgressUtils.isCompleted(5, 0i32), false)
    @Expect(ReadingProgressUtils.isCompleted(5, 0i64), false)
}

@Test
func readingProgressCompletedJsonFlag(): Unit {
    @Expect(ReadingProgressUtils.encodeCompletedJson(true), "true")
    @Expect(ReadingProgressUtils.encodeCompletedJson(false), "false")
}
