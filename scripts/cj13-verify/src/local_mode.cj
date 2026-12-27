package cj13_verify

import std.runtime.getAllocatedLocalObjectSize

struct LocalPoint <: Copyable {
    var x: Int64
    var y: Int64
    init(x: Int64, y: Int64) {
        this.x = x
        this.y = y
    }
}

func makeSquares(n: Int64): Array<Int64> @ local! {
    exclave {
        Array<Int64>(n, { i =>
            (i + 1) * (i + 1)
        }) @ local!
    }
}

func copyPoint(p: LocalPoint @ local?): LocalPoint {
    p
}

func checkLocalMode(): Unit {
    let squares = makeSquares(10)
    ensure(squares.size == 10 && squares[0] == 1 && squares[9] == 100, "local_mode.exclaveArray")

    let p: LocalPoint @ local! = LocalPoint(3, 4)
    let plain: LocalPoint = copyPoint(p)
    ensure(plain.x == 3 && plain.y == 4, "local_mode.copyableDemote")

    let localArr: Array<Int64> @ local! = Array<Int64>(1024, { i => Int64(i) }) @ local!
    ensure(getAllocatedLocalObjectSize() > 0 && localArr[0] == 0, "local_mode.regionAllocation")
}
