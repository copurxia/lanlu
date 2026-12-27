#!/usr/bin/env bash
# 验证 Cangjie 1.3 nightly 特性：local mode / std.concurrent / stdx.contract / cjcompat。
# 该目录刻意不提交 cjpm.toml，避免被 1.2.0 的 xtask 包图发现并尝试用 1.2 构建。
# 用法（任意已安装 cjv 的 shell）：
#   bash scripts/cj13-verify/verify.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 如果当前 cjc 不是 1.3 nightly，则自动切到 cjv 的 nightly 工具链重入。
if ! command -v cjc >/dev/null 2>&1 || ! cjc --version 2>/dev/null | head -1 | grep -q '1\.3'; then
  if command -v cjv >/dev/null 2>&1; then
    exec cjv run nightly bash "${BASH_SOURCE[0]}" "$@"
  fi
  echo "ERROR: Cangjie 1.3 nightly toolchain is required (run with: cjv run nightly bash scripts/cj13-verify/verify.sh)" >&2
  exit 1
fi

if [[ -z "${CANGJIE_STDX_PATH:-}" ]]; then
  export CANGJIE_STDX_PATH="${CANGJIE_STDX_PATH_STATIC:?}/stdx"
fi
CJCOMPAT="${CANGJIE_HOME:?}/tools/bin/cjcompat"

echo "== toolchain =="
cjc --version | head -1
cjpm --version | head -1

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "== build + run 1.3 feature checks =="
cp -R "${SCRIPT_DIR}/src" "${TMP_DIR}/src"
cat > "${TMP_DIR}/cjpm.toml" <<EOF
[package]
  cjc-version = "1.2.0"
  name = "cj13_verify"
  version = "0.1.0"
  src-dir = "src"
  output-type = "executable"
  compile-option = "--experimental --enable-local-mode --mock=off"
  link-option = "-L${CANGJIE_STDX_PATH} -lstdx.contract.runtime"

[dependencies]

[target.x86_64-unknown-linux-gnu]
  [target.x86_64-unknown-linux-gnu.bin-dependencies]
    path-option = [ "${CANGJIE_STDX_PATH}" ]

[profile.test]
  parallel = false
EOF
(cd "${TMP_DIR}" && cjpm run)

echo "== negative check: local mode requires --enable-local-mode =="
cat > "${TMP_DIR}/neg_local.cj" <<'EOF'
main() {
    let x: String @ local! = "x"
    println(x)
}
EOF
if cjc --experimental "${TMP_DIR}/neg_local.cj" -o "${TMP_DIR}/neg_local" >"${TMP_DIR}/neg_local.log" 2>&1; then
  echo "ERROR: local mode syntax unexpectedly compiled without --enable-local-mode" >&2
  exit 1
fi
grep -q "local mode is disabled" "${TMP_DIR}/neg_local.log"
echo "ok local_mode.requiresEnableFlag"

echo "== cjcompat API/ABI check =="
mkdir -p "${TMP_DIR}/old" "${TMP_DIR}/compatible" "${TMP_DIR}/incompatible"
cat > "${TMP_DIR}/old/a.cj" <<'EOF'
package A
public func f(x: Int64): Int64 { x + 1 }
public var y: Int64 = 2
EOF
cp "${TMP_DIR}/old/a.cj" "${TMP_DIR}/compatible/a.cj"
cat > "${TMP_DIR}/incompatible/a.cj" <<'EOF'
package A
public func f(x: Int64): Int64 { x + 1 }
EOF
(cd "${TMP_DIR}/old" && cjc --output-type=staticlib a.cj -o libA.a >/dev/null)
(cd "${TMP_DIR}/compatible" && cjc --output-type=staticlib a.cj -o libA.a >/dev/null)
(cd "${TMP_DIR}/incompatible" && cjc --output-type=staticlib a.cj -o libA.a >/dev/null)
COMPAT_OUT="$("${CJCOMPAT}" --old "${TMP_DIR}/old/A.cjo" --new "${TMP_DIR}/compatible/A.cjo")"
grep -q "Compatible!" <<<"${COMPAT_OUT}"
INCOMPAT_OUT="$("${CJCOMPAT}" --old "${TMP_DIR}/old/A.cjo" --new "${TMP_DIR}/incompatible/A.cjo" 2>&1 || true)"
grep -q "Incompatible!" <<<"${INCOMPAT_OUT}"
grep -q "Variable declaration visible outside the module deleted or made private" <<<"${INCOMPAT_OUT}"
echo "ok cjcompat.apiAviCompatibility"

echo "ALL CANGJIE 1.3 VERIFICATION CHECKS PASSED"
