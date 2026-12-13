#!/usr/bin/env bash
# shared helpers for lanlu API tests
BASE=${BASE:-http://127.0.0.1:8091}
TOKENS=/tmp/lanlu-apitest/tokens.env
ADMIN_TOKEN=$(grep '^ADMIN_TOKEN=' "$TOKENS" | cut -d= -f2-)
NORMAL_TOKEN=$(grep '^NORMAL_TOKEN=' "$TOKENS" | cut -d= -f2-)
REQ_N=0
PASS_N=0
FAIL_N=0
declare -a FAILS
RES_FILE=${RES_FILE:-/tmp/lanlu-apitest/api-tests/results.tsv}
: > "$RES_FILE"
LAST_BODY=/tmp/lanlu-apitest/api-tests/last.body

# req METHOD PATH TOKEN DATA EXPECT_STATUS LABEL
req() {
  local m=$1 p=$2 tok=$3 data=$4 exp=$5 label=$6
  REQ_N=$((REQ_N+1))
  local args=(-s -m "${LATENCY_TIMEOUT:-30}" -o "$LAST_BODY" -w '%{http_code} %{time_total}' -X "$m" "$BASE$p")
  [ -n "$tok" ] && args+=(-H "Authorization: Bearer $tok")
  if [ -n "$data" ]; then args+=(-H 'Content-Type: application/json' --data-binary "$data"); fi
  local out; out=$(curl "${args[@]}")
  local code=${out%% *}; local t=${out##* }
  local body; body=$(head -c 240 "$LAST_BODY" | tr '\t\n' '  ')
  local verdict=OK
  if [ -n "$exp" ]; then
    local ok=0
    if [[ "$exp" == *"|"* ]]; then for e in ${exp//|/ }; do [ "$code" = "$e" ] && ok=1; done
    else [ "$code" = "$exp" ] && ok=1; fi
    [ $ok = 1 ] || verdict=FAIL
  fi
  if [ "$verdict" = OK ]; then PASS_N=$((PASS_N+1)); else FAIL_N=$((FAIL_N+1)); FAILS+=("$label"); fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$verdict" "$m" "$p" "$code" "$exp" "$t" "$label" >> "$RES_FILE"
  if [ "$verdict" = FAIL ]; then
    echo "FAIL [$label] $m $p -> $code (exp $exp) ${t}s"
    echo "     body: $body"
  fi
  LAST_CODE=$code
}

summary() {
  echo "-----"
  echo "total=$REQ_N pass=$PASS_N fail=$FAIL_N"
  for f in "${FAILS[@]}"; do echo "  FAILED: $f"; done
}
