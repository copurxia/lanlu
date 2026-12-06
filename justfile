python3 := "python3"

# 统一入口（testing-roadmap §8）：justfile 保持薄入口，逻辑在 tools/xtask。
# 目标清单见 issue #32 / roadmap §8.2。

doctor:
    {{python3}} -m tools.xtask doctor --json

setup *args:
    {{python3}} -m tools.xtask setup {{args}}

plan base="HEAD" *args:
    {{python3}} -m tools.xtask plan --github-matrix --base {{base}} {{args}}

test *args:
    {{python3}} -m tools.xtask test --changed {{args}}

lint *args:
    {{python3}} -m tools.xtask lint {{args}}

contract *args:
    {{python3}} -m tools.xtask contract check {{args}}

coverage *args:
    {{python3}} -m tools.xtask coverage --ratchet {{args}}

nightly *args:
    {{python3}} -m tools.xtask nightly {{args}}

ci:
    {{python3}} -m tools.xtask doctor
    {{python3}} -m tools.xtask test --changed
    {{python3}} -m tools.xtask gate-result --summary target/test-results/summary.json
