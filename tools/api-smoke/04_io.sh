#!/usr/bin/env bash
# 04 - assets upload, download/range/HEAD, compression, rate limit, step-up
source /tmp/lanlu-apitest/api-tests/lib.sh
T=$ADMIN_TOKEN; N=$NORMAL_TOKEN; B=$BASE
ARC=$(curl -s -m 10 "$B/api/search?page=1&pageSize=3" -H "Authorization: Bearer $T" | python3 -c "import sys,json;print(json.load(sys.stdin)['data'][0]['arcid'])")

echo "### asset upload: init"
req POST "/api/assets/upload/init" "$T" '{"filename":"probe.txt","size":11,"chunkSize":1024}' "200|201|400" "upload init small"
head -c 300 "$LAST_BODY"; echo
UT=$(python3 -c "
import json
d=json.load(open('/tmp/lanlu-apitest/api-tests/last.body'))
print(d.get('uploadId') or d.get('taskId') or (d.get('data') or {}).get('uploadId') or (d.get('data') or {}).get('taskId') or '')
" 2>/dev/null)
echo "UT=$UT"
req POST "/api/assets/upload/init" "$T" '{}' "400|422|500" "upload init missing fields"
req POST "/api/assets/upload/init" "$T" '{"filename":"","size":0,"chunkSize":0}' "400|422|500" "upload init zero values"
req POST "/api/assets/upload/init" "$T" '{"filename":"x.bin","size":-5,"chunkSize":-1}' "400|422|500" "upload init negative size"

echo "### asset upload: chunk (multipart)"
python3 -c "open('/tmp/chunk_payload.bin','wb').write(b'hello world')"
curl -s -o /tmp/o -w '%{http_code}\n' -X PUT "$B/api/assets/upload/chunk" -H "Authorization: Bearer $T" -F "uploadId=${UT:-nope}" -F "index=0" -F "chunk=@/tmp/chunk_payload.bin" > /tmp/code
echo "chunk(no upload id) -> $(cat /tmp/code) $(head -c 160 /tmp/o)"
if [ -n "$UT" ]; then
  curl -s -o /tmp/o -w '%{http_code}\n' -X PUT "$B/api/assets/upload/chunk" -H "Authorization: Bearer $T" -F "uploadId=$UT" -F "index=0" -F "chunk=@/tmp/chunk_payload.bin" > /tmp/code
  echo "chunk(valid id) -> $(cat /tmp/code) $(head -c 200 /tmp/o)"
  curl -s -o /tmp/o -w '%{http_code}\n' -X PUT "$B/api/assets/upload/chunk" -H "Authorization: Bearer $T" -F "uploadId=$UT" -F "index=99" -F "chunk=@/tmp/chunk_payload.bin" > /tmp/code
  echo "chunk(out-of-range index) -> $(cat /tmp/code) $(head -c 200 /tmp/o)"
  req DELETE "/api/assets/upload/$UT" "$T" "" "200|204|400|404" "upload cancel"
fi

echo "### download: parts, range, HEAD"
req GET "/api/archives/$ARC/download/parts" "$T" "" 200 "download parts"
NPARTS=$(python3 -c "import json;d=json.load(open('/tmp/lanlu-apitest/api-tests/last.body'));print(len(d.get('parts',[])))" 2>/dev/null)
echo "parts=$NPARTS"
code=$(curl -s -o /tmp/dl -w '%{http_code} %{size_download}' -m 120 "$B/api/archives/$ARC/download" -H "Authorization: Bearer $T")
echo "full download -> $code"
code=$(curl -s -o /tmp/dl2 -D /tmp/h2 -w '%{http_code} %{size_download}' -m 60 -H "Range: bytes=0-1023" "$B/api/archives/$ARC/download" -H "Authorization: Bearer $T")
echo "range download -> $code"; grep -i "content-range\|accept-ranges\|content-length" /tmp/h2 | head -3
code=$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -m 60 -I "$B/api/archives/$ARC/download" -H "Authorization: Bearer $T")
echo "HEAD download -> $code"
code=$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -m 60 -I "$B/api/assets/1" -H "Authorization: Bearer $T")
echo "HEAD asset -> $code"

echo "### compression + cache headers"
curl -s -D /tmp/h3 -o /dev/null -m 30 -H 'Accept-Encoding: gzip, br' "$B/api/search?pageSize=50" -H "Authorization: Bearer $T"
grep -i "content-encoding\|vary\|cache-control\|etag" /tmp/h3 | head -5
echo "-- asset headers"
curl -s -D /tmp/h4 -o /dev/null -m 30 "$B/api/assets/1" -H "Authorization: Bearer $T"
grep -i "cache-control\|etag\|content-type\|content-encoding" /tmp/h4 | head -5

echo "### request-id presence"
curl -s -D /tmp/h5 -o /dev/null -m 10 "$B/api/info"; grep -i "x-request-id" /tmp/h5 | head -2
curl -s -D /tmp/h6 -o /dev/null -m 10 "$B/api/nope"; grep -i "x-request-id\|content-type" /tmp/h6 | head -3

echo "### login rate limiting (10 bad attempts)"
for i in $(seq 1 10); do
  c=$(curl -s -o /tmp/o -w '%{http_code}' -m 10 -X POST "$B/api/auth/login" -H 'Content-Type: application/json' -d '{"username":"admin","password":"badpassword"}')
  printf '%s ' "$c"
done
echo
curl -s -i -m 10 -X POST "$B/api/auth/login" -H 'Content-Type: application/json' -d '{"username":"admin","password":"badpassword"}' | grep -i "^HTTP\|retry-after\|rate" | head -5

echo "### step-up gate"
req GET "/api/auth/step-up/options" "$T" "" 200 "step-up options"
req POST "/api/auth/step-up/totp" "$T" '{"code":"000000"}' "400|401|404|428" "step-up totp without enrollment"
curl -s -i -m 10 -X POST "$B/api/auth/admin/users/2/reset-password" -H "Authorization: Bearer $N" -H 'Content-Type: application/json' -d '{"newPassword":"x"}' | head -6

echo "### password/username change validation"
req POST "/api/auth/password" "$N" '{"oldPassword":"NormalPass1!","newPassword":""}' "400|422" "change password empty new"
req POST "/api/auth/password" "$N" '{"oldPassword":"wrong","newPassword":"ItPassw0rdUser"}' "400|401|422|428" "change password wrong old"
req POST "/api/auth/username" "$N" '{"username":""}' "400|422" "change username empty"
req POST "/api/auth/username" "$N" '{"username":"admin"}' "400|409|422" "change username taken"
req POST "/api/auth/username" "$N" '{"username":"a"}' "200|400|422" "change username too short"
# 空 name 走默认名 token（有意保留的产品行为，不视为缺陷）
req POST "/api/auth/tokens" "$N" '{"name":""}' "201|400" "create token empty name"
req POST "/api/auth/tokens" "$N" '{"name":"probe-token"}' "200|201" "create token"
req DELETE "/api/auth/tokens/999999999" "$N" "" 404 "revoke unknown token"
req DELETE "/api/auth/sessions/999999999" "$N" "" 404 "revoke unknown session"
req POST "/api/auth/sessions/revoke-others" "$N" '{}' "200" "revoke other sessions"

summary