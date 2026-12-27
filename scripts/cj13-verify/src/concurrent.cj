package cj13_verify

import std.concurrent.*

func checkConcurrent(): Unit {
    let total = threadScope<Int64, Int64> {
        group =>
        group.launch { 40 }
        group.launch { 2 }
        var sum = 0
        for (v in group) {
            sum += v
        }
        sum
    }
    ensure(total == 42, "concurrent.threadScopeCollect")

    var caught = false
    try {
        threadScope<Unit, Unit> {
            group =>
            group.launch {
                throw Exception("cj13-concurrent-boom")
                ()
            }
            for (_ in group) {}
        }
    } catch (e: Exception) {
        caught = e.message.contains("cj13-concurrent-boom")
    }
    ensure(caught, "concurrent.threadScopeExceptionPropagation")

    let sawCancellation = threadScope<Bool, Bool> {
        group =>
        group.launch {
            var i = 0
            while (i < 2000 && !Thread.currentThread.hasPendingCancellation) {
                sleep(Duration.millisecond * 5)
                i += 1
            }
            Thread.currentThread.hasPendingCancellation
        }
        group.cancelAll()
        var observed = false
        for (v in group) {
            observed = v
        }
        observed
    }
    ensure(sawCancellation, "concurrent.threadGroupCancelAllCooperative")
}
