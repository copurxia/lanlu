#!/usr/bin/env bash
# 01 - auth + unauthenticated access boundary + input validation
source /tmp/lanlu-apitest/api-tests/lib.sh
T=$ADMIN_TOKEN

echo "### 1. Unauthenticated boundary (expect 401)"
for p in /api/archives/x/metadata /api/archives/x/files /api/archives/x/tankoubons /api/archives/x/download \
  /api/archives/x/page /api/archives/x/cover /api/assets/1 /api/categories /api/admin/categories \
  /api/tags /api/tags/namespaces /api/tags/autocomplete?q=a /api/tags/cloud /api/tags/by-name?name=a \
  /api/tankoubons /api/search /api/recommendations /api/smart_filters /api/user/stats /api/user/trend \
  /api/auth/me /api/auth/tokens /api/auth/sessions /api/auth/totp/status /api/auth/webauthn/credentials \
  /api/admin/system/settings /api/admin/system/settings/categories /api/admin/cron/status /api/admin/cron/tasks \
  /api/admin/cron/task-types /api/admin/plugins /api/admin/plugins/catalog /api/admin/source-plugins \
  /api/admin/taskpool/tasks /api/admin/taskpool/metrics /api/admin/tags/names /api/admin/tags/export \
  /api/admin/smart_filters; do
  req GET "$p" "" "" 401 "unauth $p"
done

echo "### 2. Non-admin boundary (expect 403) - create normal user first"
NU=$NORMAL_TOKEN
for p in /api/admin/categories /api/admin/system/settings /api/admin/cron/status /api/admin/cron/tasks \
  /api/admin/plugins /api/admin/source-plugins /api/admin/taskpool/tasks /api/admin/taskpool/metrics \
  /api/admin/tags/names /api/admin/tags/export /api/admin/smart_filters /api/auth/admin/users; do
  req GET "$p" "$NU" "" 403 "nonadmin $p"
done
for p in /api/admin/system/settings /api/admin/cron/tasks /api/admin/plugins; do
  # 未注册的方法由路由层先拒（405 Method Not Allowed），语义正确；已注册方法返回 403。
  req POST "$p" "$NU" '{}' "403|405" "nonadmin write $p"
done

echo "### 3. Login validation"
req POST /api/auth/login "" '{"username":"admin","password":"wrong-password"}' "400|401" "login wrong password"
req POST /api/auth/login "" '{"username":"nosuchuser_zz","password":"x"}' "400|401" "login unknown user"
req POST /api/auth/login "" '{"username":"","password":""}' "400|401" "login empty"
req POST /api/auth/login "" 'not-json' "400|401|415|422" "login malformed json"
req POST /api/auth/login "" '{"username":"admin"}' "400|401" "login missing password"
req POST /api/auth/login/totp/verify "" '{}' "400|401" "totp verify empty"

echo "### 4. Me / sessions / tokens"
req GET /api/auth/me "$T" "" 200 "auth me"
req GET /api/auth/tokens "$T" "" 200 "list tokens"
req GET /api/auth/sessions "$T" "" 200 "list sessions"
req GET /api/auth/totp/status "$T" "" 200 "totp status"
req GET /api/auth/webauthn/credentials "$T" "" 200 "webauthn creds"
req GET /api/auth/step-up/options "$T" "" 200 "step-up options"
req GET "/api/auth/avatar/admin" "" "" "200|404" "avatar by username"
req GET "/api/auth/avatar/nosuchuser_zz" "" "" 404 "avatar unknown user"

echo "### 5. Logout + invalid token"
req GET /api/auth/me "invalid.token.value" "" 401 "invalid bearer"
req GET /api/auth/me "" "" 401 "no bearer"

summary
