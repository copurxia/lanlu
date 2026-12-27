package cj13_verify

import std.runtime.*

func ensure(condition: Bool, name: String): Unit {
    if (!condition) {
        throw Exception("CJ13 CHECK FAILED: ${name}")
    }
    println("ok ${name}")
}

main(): Int64 {
    println("Cangjie 1.3 feature verification")
    checkLocalMode()
    checkConcurrent()
    checkContracts()
    gc(heavy: true)
    ensure(getAllocatedHeapSize() >= 0, "runtime.heapStats")
    println("ALL CANGJIE 1.3 VERIFICATION CHECKS PASSED")
    0
}
