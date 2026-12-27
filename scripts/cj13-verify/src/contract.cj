package cj13_verify

import stdx.contract.macros.*
import stdx.contract.runtime.*

@Contract[
    requires x > 0
    ensures r: r == x * 2
]
func contractDouble(x: Int64): Int64 {
    x * 2
}

@Contract[
    variable stored: Int64 = 0
    on_public invariant stored >= 0
]
class ContractBox {
    private var actual: Int64 = 0

    @Contract[
        get ensures r: r == actual
        set requires value >= 0
    ]
    public mut prop value: Int64 {
        get() {
            actual
        }
        set(v) {
            actual = v
            @ghost(stored = v)
        }
    }

    @Contract
    public func dec(): Unit {
        actual -= 1
        @ghost(stored = stored - 1)
    }

    public func current(): Int64 {
        actual
    }
}

@Contract
func contractAssertPositive(x: Int64): Unit {
    @contractAssert(x > 0)
}

@Contract[
    requires n >= 0
    ensures r: r == n
]
func contractAccumulate(n: Int64): Int64 {
    var i = 0
    var sum = 0
    @loopInvariant[i >= 0 && i <= n](while (i < n) {
        i += 1
        sum += i
        @contractAssert(sum > 0)
    })
    i
}

func checkContracts(): Unit {
    ensure(contractDouble(21) == 42 && contractAccumulate(5) == 5, "contract.requiresEnsuresLoopInvariant")

    var requiresCaught = false
    try {
        contractDouble(-1)
    } catch (e: ContractCheckRequiresException) {
        requiresCaught = e.message.contains("requires x > 0")
    }
    ensure(requiresCaught, "contract.requiresViolation")

    let box = ContractBox()
    box.value = 5
    ensure(box.value == 5 && box.current() == 5, "contract.propertyPass")

    var propertyCaught = false
    try {
        box.value = -1
    } catch (e: ContractCheckRequiresException) {
        propertyCaught = true
    }
    ensure(propertyCaught, "contract.propertyRequiresViolation")

    var invariantCaught = false
    for (_ in 0..6) {
        try {
            box.dec()
        } catch (e: ContractCheckInvariantException) {
            invariantCaught = true
            break
        }
    }
    ensure(invariantCaught, "contract.classInvariantViolation")

    var assertCaught = false
    try {
        contractAssertPositive(-1)
    } catch (e: ContractCheckAssertException) {
        assertCaught = true
    }
    ensure(assertCaught, "contract.contractAssertViolation")
}
