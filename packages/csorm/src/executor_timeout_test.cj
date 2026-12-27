package csorm

import std.time.*

// 超时看门狗改用 std.sync.Timer 后的行为回归：快查询不误取消，慢查询仍会取消，
// 非正超时值不启用看门狗。

@Test
func withTimeoutFastBodyDoesNotCancelTest() {
    let mock = MockDatabase()
    let db = Database(mock)
    let r = db.withTimeout<Int64>(30, { => 42 })
    @Expect(r, 42)
    // 等过原超时窗口，确认已取消的 Timer 不会在之后触发。
    sleep(Duration.millisecond * 90)
    @Expect(mock.cancelCalls(), 0)
}

@Test
func withTimeoutSlowBodyTriggersCancelTest() {
    let mock = MockDatabase()
    let db = Database(mock)
    let r = db.withTimeout<Int64>(30, { =>
        sleep(Duration.millisecond * 150)
        7
    })
    @Expect(r, 7)
    @Expect(mock.cancelCalls() >= 1, true)
}

@Test
func withTimeoutNonPositiveSkipsWatchdogTest() {
    let mock = MockDatabase()
    let db = Database(mock)
    let r = db.withTimeout<Int64>(0, { => 9 })
    @Expect(r, 9)
    @Expect(mock.cancelCalls(), 0)
}
