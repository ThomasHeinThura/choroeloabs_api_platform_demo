#!/usr/bin/env bash
set -euo pipefail
umask 077
if [ ! -f state/ready ]; then
  mkdir state
  mkdir state/{keys,certificates,listener-certs,trust}
  pw=$(openssl rand -hex 20)
  hash=$(printf '%s\n' "$pw" | htpasswd -niBC 10 admin | cut -d: -f2 | sed 's/^\$2y/\$2a/')
  printf 'PORTAL_ADMIN_PASSWORD=%s\n' "$pw" > state/admin.env
  printf 'APIP_CP_ADMIN_USERNAME=admin\nAPIP_CP_ADMIN_PASSWORD_HASH=%s\n' "$hash" > state/api-platform.env
  printf 'APIP_GW_CONTROLLER_AUTH_BASIC_ADMIN_USERNAME=admin\nAPIP_GW_CONTROLLER_AUTH_BASIC_ADMIN_PASSWORD_HASH=%s\n' "$hash" > state/standalone.env
  printf 'REDIS_PASSWORD=%s\n' "$(openssl rand -hex 32)" > state/redis.env
  touch state/gateway.env
  for f in keys/{encryption.key,api-portal-encryption.key,api-portal-session-secret} portal-shared.key webhook.secret; do
    openssl rand -hex 32 > "state/$f"
  done
  openssl rand 32 > state/aesgcm.bin
  openssl genrsa -out state/keys/jwt_private.pem 2048
  openssl rsa -in state/keys/jwt_private.pem -pubout -out state/keys/jwt_public.pem
  openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=cp-platform-api -keyout state/certificates/key.pem -out state/certificates/cert.pem
  openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=cp-api.localhost -keyout state/listener-certs/default-listener.key -out state/listener-certs/default-listener.crt
  cp state/listener-certs/default-listener.crt state/trust/
  touch state/ready
fi
if [ ! -f state/postgres.env ]; then
  for role in platform portal controller; do
    printf '%s_DB_PASSWORD=%s\n' "$(echo "$role" | tr a-z A-Z)" "$(openssl rand -hex 32)" > "state/$role.env"
  done
  printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 32)" > state/postgres.env
fi
if [ ! -s state/tls/demo.crt ]; then
  mkdir -p state/tls
  openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=control.localhost \
    -addext 'subjectAltName=DNS:control.localhost,DNS:cp-portal.localhost,DNS:cp-api.localhost' \
    -keyout state/tls/demo.key -out state/tls/demo.crt
fi
digest=$(tr -d '\r\n' < state/portal-shared.key | openssl dgst -sha256 | awk '{print $NF}')
sed "s/@HASH@/$digest/" api-portal.toml.in > state/api-portal.toml
