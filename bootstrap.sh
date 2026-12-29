#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
bash init.sh

# 1. Start core services (Control Plane, Publisher UI, DevPortal v1.1.0-alpha, Redis, mock backend)
docker compose -f compose.yaml up -d cp-platform-api api-control-plane cp-api-portal cp-redis cp-backend

echo "Waiting for cp-platform-api, api-control-plane, and cp-api-portal..."
for i in $(seq 1 45); do
  if curl -fsk https://127.0.0.1:30243/health >/dev/null 2>&1 \
     && curl -fs http://127.0.0.1:19082/healthz >/dev/null 2>&1 \
     && curl -fs https://cp-portal.demo.orb.local/api-portal/default/views/default >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 45 ]; then
    echo "Timed out waiting for core services" >&2
    docker compose -f compose.yaml logs --tail=30 cp-platform-api api-control-plane cp-api-portal >&2
    exit 1
  fi
  sleep 2
done

# 2. Authenticate once against cp-platform-api (same admin identity governs Publisher & DevPortal)
PW="$(sed -n 's/^PORTAL_ADMIN_PASSWORD=//p' state/admin.env | tr -d '\r\n')"
TOK="$(curl -fskS https://127.0.0.1:30243/api/portal/v0.9/auth/login \
  -d username=admin --data-urlencode "password=${PW}" | jq -er .token)"
AUTH="Authorization: Bearer ${TOK}"
CP_API="https://127.0.0.1:30243/api/v0.9"
PORTAL_API="https://cp-portal.demo.orb.local/api-portal/api/v0.9"

# 3. Project: demo-core
if ! curl -fskS -H "$AUTH" "${CP_API}/projects" | jq -e 'any(.list[]?; .id=="demo-core")' >/dev/null; then
  curl -fskS -H "$AUTH" -H 'Content-Type: application/json' "${CP_API}/projects" \
    -d '{"id":"demo-core","displayName":"Demo Core Banking","description":"Unified API Platform evaluation project"}' >/dev/null
  echo "Created project demo-core"
fi

# 4. Gateway: demo-gw-2026 (2026.09.24 behind cp-nginx HA + CORS)
if ! curl -fskS -H "$AUTH" "${CP_API}/gateways" | jq -e 'any(.list[]?; .id=="demo-gw-2026")' >/dev/null; then
  curl -fskS -H "$AUTH" -H 'Content-Type: application/json' "${CP_API}/gateways" \
    -d '{"id":"demo-gw-2026","displayName":"Demo Gateway 2026.09.24","description":"2-node HA gateway behind nginx CORS","endpoints":["https://cp-api.demo.orb.local"],"isCritical":false,"functionalityType":"regular"}' >/dev/null
  echo "Registered gateway demo-gw-2026"
fi

if [ ! -s state/gateway.env ] || [ -z "$(sed -n 's/^APIP_GW_CONTROLLER_CONTROLPLANE_TOKEN=//p' state/gateway.env)" ]; then
  GW_TOK="$(curl -fskS -H "$AUTH" -X POST "${CP_API}/gateways/demo-gw-2026/tokens" | jq -er .token)"
  printf 'APIP_GW_CONTROLLER_CONTROLPLANE_TOKEN=%s\n' "$GW_TOK" > state/gateway.env
  chmod 600 state/gateway.env
  unset GW_TOK
  echo "Issued gateway registration token into state/gateway.env"
fi

docker compose -f compose.yaml --profile gateway up -d cp-gateway-controller cp-gateway-runtime1 cp-gateway-runtime2 cp-nginx

echo "Waiting for gateway demo-gw-2026 to connect over WebSocket..."
for i in $(seq 1 30); do
  if curl -fskS -H "$AUTH" "${CP_API}/gateways/demo-gw-2026" | jq -e '.isActive == true' >/dev/null; then
    echo "Gateway demo-gw-2026 is active"
    break
  fi
  if [ "$i" -eq 30 ]; then
    echo "Timed out waiting for gateway demo-gw-2026" >&2
    docker compose -f compose.yaml --profile gateway logs --tail=40 cp-gateway-controller >&2
    exit 1
  fi
  sleep 2
done

# 5. Register API Portal (v1.1.0-alpha) in cp-platform-api using SharedKey
if ! curl -fskS -H "$AUTH" "${CP_API}/api-portals" | jq -e 'any(.list[]?; .id=="demo-cp-portal")' >/dev/null; then
  SHARED_KEY="$(tr -d '\r\n' < state/portal-shared.key)"
  jq -n --arg sk "$SHARED_KEY" '{
    name: "Demo Bank Portal",
    handle: "demo-cp-portal",
    description: "Unified Demo Bank Developer Portal (v1.1.0-alpha)",
    url: "https://cp-portal.demo.orb.local",
    sharedKey: $sk
  }' | curl -fskS -H "$AUTH" -H 'Content-Type: application/json' "${CP_API}/api-portals" -d @- >/dev/null
  unset SHARED_KEY
  echo "Registered portal demo-cp-portal in cp-platform-api"
fi

# 6. Register native webhook subscriber in cp-api-portal -> cp-platform-api (zero sync.cjs!)
if ! curl -fsS -H "$AUTH" "${PORTAL_API}/webhook-subscribers/platform-api-sync" >/dev/null 2>&1; then
  WH_SECRET="$(tr -d '\r\n' < state/webhook.secret)"
  jq -n --arg sec "$WH_SECRET" '{
    id: "platform-api-sync",
    displayName: "Platform API Native Sync",
    targetUrl: "https://cp-platform-api:9243/api/internal/v0.9/webhook/events",
    secret: $sec,
    events: [
      "apikey.generated",
      "apikey.regenerated",
      "apikey.revoked",
      "subscription.created",
      "subscription.updated",
      "subscription.deleted",
      "subscription.plan_changed",
      "subscription.token_regenerated",
      "application.created",
      "application.updated",
      "application.deleted"
    ]
  }' | curl -fsS -H "$AUTH" -H 'Content-Type: application/json' "${PORTAL_API}/webhook-subscribers" -d @- >/dev/null
  unset WH_SECRET
  echo "Registered native webhook subscriber platform-api-sync"
fi

# 7. Import PocBalance OpenAPI, attach ONLY api-key-auth (v1) so Publisher Test works with Test key alone
if ! curl -fskS -H "$AUTH" "${CP_API}/rest-apis/poc-balance" >/dev/null 2>&1; then
  curl -fskS -H "$AUTH" \
    -F "file=@poc-balance-openapi.yaml" \
    -F "id=poc-balance" \
    -F "displayName=PocBalance" \
    -F "version=1.0" \
    -F "context=/balance/1.0" \
    -F "projectId=demo-core" \
    -F 'upstream={"main":{"url":"http://cp-backend:5000"}}' \
    "${CP_API}/rest-apis/import-openapi" >/dev/null
  echo "Imported PocBalance OpenAPI"
fi

CUR_API="$(curl -fskS -H "$AUTH" "${CP_API}/rest-apis/poc-balance")"
UPDATE_BODY="$(echo "$CUR_API" | jq '{
  id, displayName, context, version, projectId, upstream, operations,
  description: "Demo Bank mock balance inquiry API secured by X-API-Key (no Subscription-Key required).",
  policies: [
    {
      name: "api-key-auth",
      version: "v1",
      params: { key: "X-API-Key", in: "header" }
    }
  ]
}')"
curl -fskS -X PUT -H "$AUTH" -H 'Content-Type: application/json' \
  "${CP_API}/rest-apis/poc-balance" -d "$UPDATE_BODY" >/dev/null
echo "Updated PocBalance with api-key-auth v1 (no Subscription-Key required)"

# 8. Deploy to demo-gw-2026
DEP_ID="$(curl -fskS -X POST -H "$AUTH" -H 'Content-Type: application/json' \
  "${CP_API}/rest-apis/poc-balance/deployments" \
  -d '{"name":"ha-full-features","base":"current","gatewayId":"demo-gw-2026"}' | jq -er .deploymentId)"
for i in $(seq 1 20); do
  ST="$(curl -fskS -H "$AUTH" "${CP_API}/rest-apis/poc-balance/deployments/${DEP_ID}" | jq -r .status)"
  if [ "$ST" = "DEPLOYED" ] || [ "$ST" = "ACTIVE" ]; then
    echo "Deployment ${DEP_ID} status=${ST}"
    break
  fi
  if [ "$ST" = "FAILED" ]; then
    echo "Deployment ${DEP_ID} FAILED" >&2
    docker compose -f compose.yaml --profile gateway logs --tail=30 cp-gateway-controller >&2
    exit 1
  fi
  sleep 1
done

# 9. Save publication draft (+ OpenAPI definition) and publish to demo-cp-portal
curl -fskS -X PUT -H "$AUTH" -H 'Content-Type: application/json' \
  "${CP_API}/api-portals/demo-cp-portal/apis/rest-api/poc-balance/draft" \
  -d '{
    "displayName": "PocBalance",
    "version": "1.0",
    "description": "Demo Bank mock balance inquiry API secured by X-API-Key (no Subscription-Key required).",
    "endpoints": { "productionUrl": "https://cp-api.demo.orb.local/balance/1.0" }
  }' >/dev/null
curl -fskS -X PUT -H "$AUTH" -H 'Content-Type: application/yaml' --data-binary @poc-balance-openapi.yaml \
  "${CP_API}/api-portals/demo-cp-portal/apis/rest-api/poc-balance/draft/definition" >/dev/null
curl -fskS -X POST -H "$AUTH" \
  "${CP_API}/api-portals/demo-cp-portal/apis/rest-api/poc-balance/publish" >/dev/null
echo "Published PocBalance to demo-cp-portal"

unset PW TOK AUTH
echo "Bootstrap complete."
