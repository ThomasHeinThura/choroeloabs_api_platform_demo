# API Platform demo

Independent Apache 2.0 evaluation project. One Compose project runs nine services. The two web apps share authentication through Platform API. No standalone portal, external identity provider or custom key sync process is required.

```mermaid
flowchart LR
  Publisher --> PlatformAPI
  DevPortal -->|login and key webhooks| PlatformAPI
  PlatformAPI -->|publish| DevPortal
  Controller <-->|WebSocket| PlatformAPI
  PlatformAPI & DevPortal & Controller --> PostgreSQL
  Controller --> Runtime
  Browser --> Nginx
  Nginx --> Runtime
  Runtime --> MockBackend & Redis
```

## Run locally

Use Docker Compose with raw env-file support, Bash, jq, curl 7.78+, OpenSSL with `-addext` support and htpasswd with bcrypt support. On Windows run the scripts in WSL with Docker integration. The container targets are Linux ARM64 and AMD64.

Nginx listens on 127.0.0.1:8443. Use a browser that resolves *.localhost to loopback. If needed, map control.localhost, cp-portal.localhost and cp-api.localhost to 127.0.0.1 in the hosts file. Bootstrap generates a self-signed certificate. The scripts trust it locally. For browser testing, accept the local certificate on all three origins or supply a locally trusted certificate covering all three names in state/tls/demo.crt and state/tls/demo.key before startup. Keep the private key local.

```sh
git clone https://github.com/ThomasHeinThura/choroeloabs_api_platform_demo.git
cd choroeloabs_api_platform_demo
bash bootstrap.sh
bash test.sh
```

Compose builds the Go Echo backend locally from `backend/`. Run `docker compose build cp-backend` after changing its source. Bootstrap generates local credentials, starts the core services, registers the gateway, starts one runtime and publishes both Echo APIs. Running it again resets both demo APIs to the policies below. Use admin and the password in state/admin.env.

| Service | URL | HTTPS port |
|---|---|---|
| Publisher | https://control.localhost:8443 | 8443 |
| Developer Portal | https://cp-portal.localhost:8443/api-portal/default/views/default/api/echo | 8443 |
| Gateway | https://cp-api.localhost:8443/echo/1.0/ping | 8443 |

### Test the two APIs

| API | GET path | Required headers | Local test files |
|---|---|---|---|
| Echo | `/echo/1.0/ping` | X-API-Key | `state/test.key` |
| [Echo Subscription](https://cp-portal.localhost:8443/api-portal/default/views/default/api/echo-subscription) | `/echo-subscription/1.0/ping` | X-API-Key and Subscription-Key | `state/subscription.key` and `state/unlimited.token` |

In Publisher open Demo Project → Echo → Test. Wait for the automatic Test key and send GET /ping. No subscription is required. DevPortal keys for Echo also work.

For Echo Subscription, subscribe to Unlimited and generate an API key in Developer Portal, or use the credentials created by `bash test.sh`. Keep the keys separate. The test checks both success responses, 401 without credentials and 403 with a missing or invalid subscription token.

The pinned gateway requires subscription-validation v1. Publisher may select v2 when editing usage plans. Keep Echo free of plans and rerun `bash bootstrap.sh` to restore the two demo configurations if needed. Back up any manual edits first.

## PostgreSQL

One internal PostgreSQL 18 instance has three databases and separate owners. Publisher uses Platform API (`platform`), Developer Portal uses `portal`, and the gateway controller uses `controller`. Redis handles rate limits. Echo stays stateless. Database connections use the private Compose network without TLS. No PostgreSQL port is published.

Bootstrap initializes a new lab. It does not import SQLite records. Before upgrading, stop the previous stack and back up state/ and all volumes. Keep the SQLite volumes for rollback. The new lab needs new API keys. Avoid `down -v` unless discarding the data intentionally.

## Images and sources

The manual Build demo images workflow builds Publisher and Platform API from [upstream API Platform](https://github.com/wso2/api-platform/tree/3d63a211238e407e26bdf31052d8e98ec48b09aa) and checks both registry manifests. The role mapping comes from that revision. TOML settings are adapted for this lab. See LICENSE for Apache 2.0. Third-party images retain their own licenses.

The default registry prefix is ghcr.io/thomasheinthura/choroeloabs_api_platform_demo. Private packages require GHCR login with package read access. For local OCI archives run BUILDX_BUILDER=multi bash build.sh with a docker-container Buildx builder named multi and cross-platform emulation. The build prints the output directory. Archives must be imported before using IMAGE_PREFIX=demo-local. The other images come directly from upstream registries.

## Operations and limits

| Service | vCPU | RAM (MiB) |
|---|---:|---:|
| cp-platform-api | 0.30 | 512 |
| api-control-plane | 0.10 | 256 |
| cp-api-portal | 0.75 | 512 |
| cp-redis | 0.10 | 128 |
| cp-postgres | 0.40 | 768 |
| cp-backend | 0.20 | 128 |
| cp-gateway-controller | 0.20 | 512 |
| cp-gateway-runtime1 | 1.45 | 1024 |
| cp-nginx | 0.50 | 256 |
| **Total** | **4.00** | **4096** |

Use `docker compose --profile gateway ps` and `docker compose --profile gateway logs --tail 50` locally. Keep logs private. Stop with `docker compose --profile gateway down` and restart with `docker compose --profile gateway up -d`. Keep state/ and all four named volumes together. Stop services before backing up those volumes and state/ to encrypted storage. Restore them together. Redis is ephemeral. A lost gateway token or encryption key may require fresh registration or a fresh lab.

One gateway runtime handles all requests. Restarting it interrupts API traffic. The nine container limits total 4 vCPUs and 4 GiB of RAM. These are ceilings. Docker and host overhead need additional memory. Check usage with `docker compose --profile gateway stats --no-stream`. The controller, portals, PostgreSQL server, Redis and host remain single points of failure. This prerelease lab uses self-signed internal TLS with verification disabled, local authentication and an empty model pricing file. Keep it isolated. Billing, SSO, production security and disaster recovery remain unverified. Registry and CI usage depend on account limits.

## Local Echo benchmark (29 December 2026)

After `bash test.sh` passes, run `bash load-test.sh 1000 60` with Go 1.21+ on the host. The arguments are requests per second (1-2000) and seconds (1-900). In another terminal, run `docker compose --profile gateway stats` to monitor CPU and memory.

The client uses the local test key and certificate, up to 100 connections and a three-second timeout. It checks HTTP 200 and the Echo JSON. Failures return a nonzero exit code (status 0 means a client error, -1 means invalid content). Latencies cover successful calls. TPS counts only valid responses completed inside the requested window.

On ARM64 OrbStack with PostgreSQL, nginx HTTP/2, upstream keepalive and router access logs only at the gateway, all 60,000 requests succeeded. 59,994 completed in 60 seconds (999.90 TPS). Median latency was 9.94 ms, p95 48.68 ms and p99 118.06 ms. The nine containers averaged 1.545 vCPUs and 282.8 MiB, with sampled peaks of 1.794 vCPUs and 286.7 MiB. This excludes the host client. Echo does not query PostgreSQL on each request. This single run does not establish production capacity.

## Previous SQLite configuration load test (29 December 2026)

On ARM64 OrbStack, a host-side client scheduled 1,000 authenticated HTTPS GET requests per second to `/echo/1.0/ping` for 60 seconds with a three-second timeout. All 60,000 returned HTTP 200 and the expected Echo JSON. Median latency was 0.76 ms, p95 was 2.30 ms and p99 was 4.86 ms.

Across eight containers, Docker stats averaged 0.73 vCPU and 190.6 MiB of RAM. Sampled peaks were 1.07 vCPUs and 195.7 MiB. No containers restarted or reported an OOM kill. This short run excludes the host load generator and measures a local Echo response without a database or external service.
