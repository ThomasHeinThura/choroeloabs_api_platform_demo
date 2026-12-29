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
  (map(.HostConfig.NanoCpus) | add) == 4000000000 and
  (map(.HostConfig.Memory) | add) == 4294967296
' >/dev/null || { echo "Expected nine running containers capped at 4 vCPUs and 4 GiB total" >&2; exit 1; }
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
check_echo() {
  local id=$1 file=$2 key token
  local endpoint="https://cp-api.localhost:8443/$id/1.0/ping"
  if [[ ! -s "$file" ]]; then
    key=$(curl -fsS -H "$AUTH" -H 'Content-Type: application/json' -d '{"id":"demo-smoke"}' \
      "$PORTAL_API/apis/$id/api-keys/generate" | jq -er .key)
    printf '%s' "$key" > "$file"
  fi
  key=$(cat "$file")
  local headers=(-H "X-API-Key: $key")
  if [[ "$id" == echo-subscription ]]; then
    if [[ ! -s state/unlimited.token ]]; then
      token=$(curl -fsS -H "$AUTH" -H 'Content-Type: application/json' \
        -d '{"artifactId":"echo-subscription","subscriptionPlanId":"unlimited"}' \
        "$PORTAL_API/subscriptions" | jq -er .subscriptionToken)
      printf '%s' "$token" > state/unlimited.token
    fi
    headers+=(-H "Subscription-Key: $(cat state/unlimited.token)")
  fi
  for i in {1..30}; do
    if curl -fs "${headers[@]}" "$endpoint" | jq -e '.backend=="echo" and .path=="/ping"' >/dev/null; then
      echo "$id returned the expected Echo response"
      return 0
    fi
    sleep 1
  done
  echo "$id did not return expected response" >&2
  exit 1
}
check_echo echo state/test.key
check_echo echo-subscription state/subscription.key
url=https://cp-api.localhost:8443/echo-subscription/1.0/ping
[[ $(curl -sS -o /dev/null -w '%{http_code}' "$url") == 401 ]]
for token in "" invalid; do
  [[ $(curl -sS -o /dev/null -w '%{http_code}' -H "X-API-Key: $(cat state/subscription.key)" -H "Subscription-Key: $token" "$url") == 403 ]]
done
echo 'Subscription API rejected missing credentials, missing token and invalid token'
