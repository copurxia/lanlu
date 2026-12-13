#!/usr/bin/env bash
# 03 - admin: settings, cron, plugins, taskpool, smart_filters, tags import, db explain, assets upload, download_url
source /tmp/lanlu-apitest/api-tests/lib.sh
T=$ADMIN_TOKEN; N=$NORMAL_TOKEN; B=$BASE
ARC=$(curl -s -m 10 "$B/api/search?page=1&pageSize=5" -H "Authorization: Bearer $T" | python3 -c "import sys,json;print(json.load(sys.stdin)['data'][0]['arcid'])")

echo "### system settings"
req GET "/api/admin/system/settings" "$T" "" 200 "settings list"
req GET "/api/admin/system/settings?category=cron" "$T" "" 200 "settings filter category"
req GET "/api/admin/system/settings?category=nosuch" "$T" "" "200|400" "settings bad category"
req PUT "/api/admin/system/settings" "$T" '{"key":"MAX_CONCURRENT_JOBS","value":"8"}' 200 "settings update"
req PUT "/api/admin/system/settings" "$T" '{"key":"","value":"x"}' 400 "settings update empty key"
req PUT "/api/admin/system/settings" "$T" '{}' 400 "settings update empty body"
req PUT "/api/admin/system/settings" "$T" '{"key":"NO_SUCH_KEY","value":"1"}' "200|400|404|500" "settings unknown key"
req PUT "/api/admin/system/settings/batch" "$T" '{"settings":[{"key":"MAX_CONCURRENT_JOBS","value":"8"}]}' "200|400" "settings batch"
req POST "/api/admin/system/settings/reload" "$T" '{}' 200 "settings reload"

echo "### db explain"
req POST "/api/admin/db/explain" "$T" '{"sql":"SELECT 1","analyze":false}' 200 "explain select 1"
req POST "/api/admin/db/explain" "$T" '{"sql":"SELECT * FROM archives","limit":-5}' 200 "explain negative limit"
req POST "/api/admin/db/explain" "$T" '{"sql":"DELETE FROM archives"}' 400 "explain delete blocked"
req POST "/api/admin/db/explain" "$T" '{"sql":"SELECT 1; DROP TABLE x"}' 400 "explain multi-stmt blocked"
req POST "/api/admin/db/explain" "$T" '{}' "400|500" "explain empty sql"
req POST "/api/admin/db/explain" "$T" '{"sql":"SELECT 1","limit":999999}' 200 "explain huge limit clamped"

echo "### cron service + tasks"
req GET "/api/admin/cron/status" "$T" "" 200 "cron status"
req GET "/api/admin/cron/task-types" "$T" "" 200 "cron task types"
req GET "/api/admin/cron/tasks" "$T" "" 200 "cron tasks list"
req POST "/api/admin/cron/validate" "$T" '{"expression":"*/5 * * * *"}' "200|400" "cron validate ok"
req POST "/api/admin/cron/validate" "$T" '{"expression":"not a cron"}' "200|400" "cron validate bad"
req POST "/api/admin/cron/validate" "$T" '{}' "400" "cron validate empty"
req POST "/api/admin/cron/tasks" "$T" '{"name":"apitest-cron","cronExpression":"0 3 * * *","taskType":"clear_cache","enabled":false}' "201|200" "cron create"
CRON_ID=$(python3 -c "
import json
try:
  d=json.load(open('/tmp/lanlu-apitest/api-tests/last.body'))
  print(d.get('task',{}).get('id',''))
except Exception: print('')
")
echo "CRON_ID=$CRON_ID"
req POST "/api/admin/cron/tasks" "$T" '{"cronExpression":"0 3 * * *","taskType":"clear_cache"}' 400 "cron create missing name"
req POST "/api/admin/cron/tasks" "$T" '{"name":"x","taskType":"clear_cache"}' 400 "cron create missing expr"
req POST "/api/admin/cron/tasks" "$T" '{"name":"x","cronExpression":"0 3 * * *"}' 400 "cron create missing type"
req POST "/api/admin/cron/tasks" "$T" '{"name":"x","cronExpression":"bad","taskType":"nope_type"}' "400|500" "cron create bad expr/type"
if [ -n "$CRON_ID" ]; then
  req GET "/api/admin/cron/tasks/$CRON_ID" "$T" "" 200 "cron get"
  req PUT "/api/admin/cron/tasks/$CRON_ID" "$T" '{"name":"apitest-cron2","cronExpression":"0 4 * * *","taskType":"clear_cache","enabled":true}' "200|400" "cron update"
  req POST "/api/admin/cron/tasks/$CRON_ID/enable" "$T" '{}' 200 "cron enable"
  req POST "/api/admin/cron/tasks/$CRON_ID/disable" "$T" '{}' 200 "cron disable"
  req POST "/api/admin/cron/tasks/$CRON_ID/trigger" "$T" '{}' "200|202|409" "cron trigger"
fi
req GET "/api/admin/cron/tasks/999999999" "$T" "" 404 "cron get 404"
req PUT "/api/admin/cron/tasks/999999999" "$T" '{"name":"x"}' 404 "cron update 404"
req DELETE "/api/admin/cron/tasks/999999999" "$T" "" 404 "cron delete 404"
req POST "/api/admin/cron/tasks/999999999/trigger" "$T" '{}' 404 "cron trigger 404"
req POST "/api/admin/cron/stop" "$T" '{}' 200 "cron stop"
req GET "/api/admin/cron/status" "$T" "" 200 "cron status after stop"
req POST "/api/admin/cron/start" "$T" '{}' 200 "cron start"
req GET "/api/admin/cron/status" "$T" "" 200 "cron status after start"

echo "### plugins & source plugins"
req GET "/api/admin/plugins" "$T" "" 200 "plugins list"
req GET "/api/admin/plugins/catalog" "$T" "" "200|400|500" "plugins catalog"
req GET "/api/admin/plugins/nope/config" "$T" "" "404" "plugin config 404"
req PUT "/api/admin/plugins/nope/config" "$T" '{}' "404" "plugin config update 404"
req PUT "/api/admin/plugins/nope/enabled" "$T" '{"enabled":true}' "404" "plugin enable 404"
req POST "/api/admin/plugins/install" "$T" '{}' "400" "plugin install empty"
req POST "/api/admin/source-plugins/nope/action/noop" "$T" '{}' "404|400" "source action 404"
req POST "/api/admin/source-plugins/nope/download" "$T" '{}' "404|400" "source download 404"

echo "### smart filters"
req GET "/api/admin/smart_filters" "$T" "" 200 "smart filters admin list"
req POST "/api/admin/smart_filters" "$T" '{"name":"apitest-sf","filter":"tag:*"}' "200|201|400" "smart filter create"
SF_ID=$(python3 -c "
import json
try:
  d=json.load(open('/tmp/lanlu-apitest/api-tests/last.body'))
  print(d.get('id','') or d.get('data',{}).get('id','') if isinstance(d,dict) else '')
except Exception: print('')
")
echo "SF_ID=$SF_ID"
if [ -n "$SF_ID" ]; then
  req GET "/api/admin/smart_filters/$SF_ID" "$T" "" 200 "smart filter get"
  req PUT "/api/admin/smart_filters/$SF_ID" "$T" '{"name":"apitest-sf2"}' "200|400" "smart filter update"
  req POST "/api/admin/smart_filters/$SF_ID/toggle" "$T" '{}' "200|400" "smart filter toggle"
  req DELETE "/api/admin/smart_filters/$SF_ID" "$T" "" "200|204" "smart filter delete"
fi
req GET "/api/admin/smart_filters/999999999" "$T" "" 404 "smart filter get 404"
req POST "/api/admin/smart_filters/reorder" "$T" '{"ids":[]}' "200|400" "smart filter reorder empty"

echo "### taskpool"
req GET "/api/admin/taskpool/metrics" "$T" "" 200 "taskpool metrics"
req GET "/api/admin/taskpool/999999999" "$T" "" 404 "taskpool task 404"
req POST "/api/admin/taskpool/999999999/cancel" "$T" '{}' 404 "taskpool cancel 404"
req POST "/api/admin/taskpool/999999999/retry" "$T" '{}' 404 "taskpool retry 404"
req POST "/api/admin/taskpool/999999999/rpc/select" "$T" '{}' "404|400" "taskpool rpc 404"
req PUT "/api/admin/taskpool/999999999/progress" "$T" '{"progress":50}' 404 "taskpool progress 404"
req PUT "/api/admin/taskpool/999999999/progress" "$T" '{"progress":-100}' 404 "taskpool progress negative 404"

echo "### assets upload (async multipart flow)"
CAT_ID=$(curl -s -m 10 "$B/api/categories" -H "Authorization: Bearer $T" | python3 -c "import sys,json;d=json.load(sys.stdin);print(d['data'][0]['id'] if d.get('data') else '')")
req POST "/api/assets/upload/init" "$T" "{\"filename\":\"test.bin\",\"filesize\":1024,\"chunk_size\":1024,\"total_chunks\":1,\"category_id\":$CAT_ID}" "200|201" "upload init"
UT=$(python3 -c "
import json
try:
  d=json.load(open('/tmp/lanlu-apitest/api-tests/last.body'))
  print(d.get('taskId','') or d.get('data',{}).get('taskId','') or d.get('uploadId','') if isinstance(d,dict) else '')
except Exception: print('')
")
echo "UT=$UT"
if [ -n "$UT" ]; then req DELETE "/api/assets/upload/$UT" "$T" "" "200|204|404" "upload cancel"; fi
req DELETE "/api/assets/upload/nope" "$T" "" "404|400" "upload cancel unknown"
req GET "/api/assets/999999999" "$T" "" 404 "asset 404"
req GET "/api/assets/0" "$T" "" "404|400" "asset 0"
req GET "/api/assets/-1" "$T" "" "404|400" "asset negative"

echo "### download_url + metadata_plugin (async)"
req POST "/api/download_url" "$T" '{"arcid":"'$ARC'"}' "200|201|400|404" "create download url"
req POST "/api/download_url" "$T" '{}' "400" "download url empty"
req POST "/api/metadata_plugin" "$T" '{"arcid":"'$ARC'","plugin":"nope"}' "200|201|400|404" "metadata plugin unknown"
req POST "/api/metadata_plugin" "$T" '{}' 400 "metadata plugin empty"

summary
