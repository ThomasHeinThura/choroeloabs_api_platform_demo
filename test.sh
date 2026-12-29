#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
bash init.sh
export CURL_CA_BUNDLE="$PWD/state/tls/demo.crt"
ids=$(docker compose --profile gateway ps -q --status running)
docker inspect $ids | jq -e '
  length == 9 and
  all(.[]; .HostConfig.NanoCpus > 0 and .HostConfig.Memory > 0 and (.State.OOMKilled | not)) and
  (map(.HostConfig.NanoCpus) | add) == 2000000000 and
  (map(.HostConfig.Memory) | add) == 2147483648
' >/dev/null || { echo "Expected nine running containers capped at 2 vCPUs and 2 GiB total" >&2; exit 1; }
echo "Live CPU and memory limits passed"
for db in platform portal controller; do
  table=rest_apis
  if [[ "$db" == portal ]]; then table=api_metadata; fi
  rows=$(docker compose exec -T cp-postgres psql -X -U "$db" -d "$db" -Atc "SELECT count(*) FROM $table")
  [[ "$rows" -gt 0 ]] || { echo "Missing API data in $db" >&2; exit 1; }
done
echo "API records present in all three PostgreSQL databases"
PW="$(sed -n 's/^PORTAL_ADMIN_PASSWORD=//p' state/admin.env | tr -d '\r\n')"
TOK="$(curl -fskS https://127.0.0.1:30243/api/portal/v0.9/auth/login \
  -d username=admin --data-urlencode "password=${PW}" | jq -er .token)"
AUTH="Authorization: Bearer ${TOK}"
CP_API="https://127.0.0.1:30243/api/v0.9"
PORTAL_API="https://cp-portal.localhost:8443/api-portal/api/v0.9"
origin=https://cp-portal.localhost:8443
url=https://cp-api.localhost:8443/echo/1.0/ping
curl -fsSL https://control.localhost:8443/ >/dev/null
curl -fsSL "$origin/api-portal/default/views/default/api/echo" >/dev/null
curl -fsS -X OPTIONS -H "Origin: $origin" -H 'Access-Control-Request-Method: GET' -D - -o /dev/null "$url" | tr -d '\r' | grep -Fix "access-control-allow-origin: $origin"
[[ $(curl -sS -o /dev/null -w '%{http_code}' "$url") == 401 ]]
echo 'Portals, CORS and no-key 401 passed'
if [[ ! -s state/test.key ]]; then
  key=$(curl -fsS -H "$AUTH" -H 'Content-Type: application/json' -d '{"id":"demo-smoke"}' "$PORTAL_API/apis/echo/api-keys/generate" | jq -er '.apiKey // .key // .value')
  printf '%s' "$key" > state/test.key
fi
for i in {1..30}; do
  if curl -fs -H "X-API-Key: $(cat state/test.key)" "$url" | jq -e '.backend=="echo" and .path=="/ping"' >/dev/null; then
    echo 'DevPortal key alone reached echo endpoint'
    exit 0
  fi
  sleep 1
done
echo 'Gateway did not return expected mock response' >&2
exit 1
