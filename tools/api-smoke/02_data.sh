#!/usr/bin/env bash
# 02 - archives / search / tags / tankoubon / recommendation / user stats
source /tmp/lanlu-apitest/api-tests/lib.sh
T=$ADMIN_TOKEN; N=$NORMAL_TOKEN
B=$BASE

ARC=$(curl -s -m 10 "$B/api/search?page=1&pageSize=5" -H "Authorization: Bearer $T" | python3 -c "import sys,json;print(json.load(sys.stdin)['data'][0]['arcid'])")
echo "ARC=$ARC"

echo "### archive metadata & files"
req GET "/api/archives/$ARC/metadata" "$T" "" 200 "archive metadata"
req GET "/api/archives/$ARC/files" "$T" "" 200 "archive files"
req GET "/api/archives/$ARC/tankoubons" "$T" "" 200 "archive tankoubons"
req GET "/api/archives/$ARC/metadata" "$N" "" 200 "archive metadata as normal user"
req GET "/api/archives/NOPE/metadata" "$T" "" 404 "archive metadata 404"
req GET "/api/archives/NOPE/files" "$T" "" 404 "archive files 404"
req GET "/api/archives//metadata" "$T" "" "404|400|405" "archive metadata empty id"

echo "### archive state toggles"
req PUT "/api/archives/$ARC/isnew" "$T" '{"isnew":true}' "200|204" "set isnew true"
req DELETE "/api/archives/$ARC/isnew" "$T" "" "200|204" "clear isnew"
req PUT "/api/archives/$ARC/favorite" "$T" '{}' "200|204" "favorite add"
req DELETE "/api/archives/$ARC/favorite" "$T" "" "200|204" "favorite remove"
req PUT "/api/archives/$ARC/progress/1" "$T" '{}' "200|204" "progress p1"
req PUT "/api/archives/$ARC/progress/999999" "$T" '{}' "200|400|404|422" "progress beyond pagecount"
req PUT "/api/archives/$ARC/progress/-1" "$T" '{}' "400|404|422" "progress negative"
req PUT "/api/archives/$ARC/progress/abc" "$T" '{}' "400|404|422" "progress non-numeric"

echo "### archive page/cover/download"
req GET "/api/archives/$ARC/page?page=1" "$T" "" 200 "page 1"
req GET "/api/archives/$ARC/page?page=0" "$T" "" "400|404|416|422" "page 0"
req GET "/api/archives/$ARC/page?page=99999" "$T" "" "400|404|416|422" "page out of range"
req GET "/api/archives/$ARC/page?page=abc" "$T" "" "400|422" "page non-numeric"
req GET "/api/archives/$ARC/cover" "$T" "" "200|404" "cover"
req GET "/api/archives/$ARC/download/parts" "$T" "" 200 "download parts"
PART=$(head -c 2000 "$LAST_BODY" | python3 -c "import sys,json;d=json.load(sys.stdin);print(d['parts'][0]['part'] if isinstance(d,dict) and d.get('parts') else '')" 2>/dev/null)
[ -n "$PART" ] && req GET "/api/archives/$ARC/download?part=$PART" "$T" "" "200|206" "download part $PART"
req HEAD "/api/archives/$ARC/page?page=1" "$T" "" 200 "head page 1"

echo "### archive metadata update"
req PUT "/api/archives/$ARC/metadata" "$T" '{"title":"T1","tags":"tagA, tagB","description":"d"}' "200|204" "update metadata"
req GET "/api/archives/$ARC/metadata" "$T" "" 200 "metadata reflects update"
grep -q '"title":"T1"' "$LAST_BODY" && echo "  ok: title updated" || echo "  NOTE: title not T1 -> $(head -c 200 "$LAST_BODY")"

echo "### search parameter fuzz"
req GET "/api/search?filter=tagA&page=1&pageSize=10" "$T" "" 200 "search filter"
req GET "/api/search?page=0" "$T" "" "200|400" "search page 0"
req GET "/api/search?page=-1" "$T" "" "200|400" "search page -1"
req GET "/api/search?pageSize=0" "$T" "" "200|400" "search pageSize 0"
req GET "/api/search?pageSize=100000" "$T" "" "200|400" "search pageSize huge"
req GET "/api/search?pageSize=abc" "$T" "" "200|400" "search pageSize abc"
req GET "/api/search?sortby=nope&order=sideways" "$T" "" "200|400" "search bad sort"
req GET "/api/search?newonly=maybe" "$T" "" "200|400" "search bool fuzz"
req GET "/api/search?date_from=2026-13-99&date_to=abc" "$T" "" "200|400" "search bad dates"
req GET "/api/search?category=NOPE" "$T" "" "200|400|404" "search bad category"
req GET "/api/search?groupby_tanks=true" "$T" "" 200 "search groupby tanks"
req GET "/api/search?favoriteonly=true" "$T" "" 200 "search favorites only"
req GET "/api/search?untaggedonly=true" "$T" "" 200 "search untagged only"
req GET "/api/search?cursor=zzz" "$T" "" "200|400" "search bad cursor"

echo "### tags"
req GET "/api/tags" "$T" "" 200 "tags list"
req GET "/api/tags/namespaces" "$T" "" 200 "tag namespaces"
req GET "/api/tags/translations" "$T" "" 200 "tag translations"
req GET "/api/tags/cloud" "$T" "" 200 "tag cloud"
req GET "/api/tags/autocomplete?term=tag" "$T" "" 200 "tag autocomplete"
req GET "/api/tags/autocomplete" "$T" "" "200|400" "tag autocomplete no term"
req GET "/api/tags/by-name?name=tagA" "$T" "" "200|404" "tag by-name"
req GET "/api/tags/by-name?name=" "$T" "" "200|400|404" "tag by-name empty"
req GET "/api/tags/999999999" "$T" "" 404 "tag by id 404"
TID=$(curl -s -m 10 "$B/api/tags" -H "Authorization: Bearer $T" | python3 -c "import sys,json;d=json.load(sys.stdin);x=d.get('data',d);print(x[0]['id'] if isinstance(x,list) and x else (x.get('data',[{}])[0].get('id','') if isinstance(x,dict) else ''))" 2>/dev/null)
[ -n "$TID" ] && req GET "/api/tags/$TID" "$T" "" 200 "tag by id $TID"
TAG_NAME="admintag_$(date +%s)_$RANDOM"
req POST "/api/admin/tags" "$T" "{\"name\":\"$TAG_NAME\"}" "200|201" "admin create tag"
req POST "/api/admin/tags" "$T" '{}' "400" "admin create tag no name"
req GET "/api/admin/tags/names" "$T" "" 200 "admin tag names"
req GET "/api/admin/tags/export" "$T" "" 200 "admin tag export"

echo "### tankoubons"
req GET /api/tankoubons "$T" "" 200 "tankoubon list"
req GET /api/tankoubons "$N" "" 200 "tankoubon list normal"
req GET /api/tankoubons/999999999/metadata "$T" "" 404 "tankoubon metadata 404"
req PUT /api/tankoubons "$T" '{"name":"Tank1"}' "200|201" "tankoubon create"
TANK=$(curl -s -m 10 "$B/api/tankoubons" -H "Authorization: Bearer $T" | python3 -c "import sys,json;d=json.load(sys.stdin);r=d.get('result',d.get('data',[]));m=[x for x in r if x.get('title')=='Tank1'];print((m or r)[0]['tankoubon_id'] if (m or r) else '')")
echo "TANK=$TANK"
if [ -n "$TANK" ]; then
  req PUT "/api/tankoubons/$TANK/metadata" "$T" '{"name":"Tank1b"}' "200|204" "tankoubon update"
  req PUT "/api/tankoubons/$TANK/$ARC" "$T" '{}' "200|201|204" "tankoubon add archive"
  req GET "/api/tankoubons/$TANK/metadata" "$T" "" 200 "tankoubon metadata after add"
  req PUT "/api/tankoubons/$TANK/favorite" "$T" '{}' "200|204" "tankoubon favorite"
  req DELETE "/api/tankoubons/$TANK/favorite" "$T" "" "200|204" "tankoubon unfavorite"
  req DELETE "/api/tankoubons/$TANK/$ARC" "$T" "" "200|204" "tankoubon remove archive"
fi
req PUT /api/tankoubons "$T" '{}' "400" "tankoubon create no name"
req PUT /api/tankoubons/999999999/metadata "$T" '{"name":"x"}' "404" "tankoubon update 404"

echo "### recommendations & user stats"
req GET /api/recommendations "$T" "" 200 "recommendations"
req POST /api/recommendations/interactions "$T" '{"type":"view","archiveId":"'$ARC'"}' "200|201|204|400" "record interaction"
req POST /api/recommendations/interactions "$T" 'not-json' "400" "record interaction bad json"
req GET /api/user/stats "$T" "" 200 "user stats"
req GET /api/user/trend "$T" "" 200 "user trend"
req GET "/api/user/trend?days=0" "$T" "" "200|400" "user trend days 0"
req GET "/api/user/trend?days=abc" "$T" "" "200|400" "user trend days abc"

summary
