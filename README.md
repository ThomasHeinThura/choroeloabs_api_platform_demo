# API Platform demo

Independent Apache 2.0 evaluation project. One Compose project runs eight services. The two web apps share authentication through Platform API. No standalone portal, external identity provider or custom key sync process is required.

```mermaid
flowchart LR
  Publisher --> PlatformAPI
  DevPortal -->|login and key webhooks| PlatformAPI
  PlatformAPI -->|publish| DevPortal
  Controller <-->|WebSocket| PlatformAPI
  Controller --> Runtime
  Browser --> Nginx
  Nginx --> Runtime
  Runtime --> MockBackend & Redis
```

## Run on macOS with OrbStack

Enable OrbStack HTTPS and trust its local CA. Install Docker Compose with raw env-file support, bash, jq, curl, OpenSSL and htpasswd with bcrypt support. The image targets are Linux ARM64 and AMD64. Plain Docker hosts need equivalent trusted HTTPS routing for the three names below. OrbStack supplies that routing on Mac.

```sh
git clone https://github.com/ThomasHeinThura/choroeloabs_api_platform_demo.git
cd choroeloabs_api_platform_demo
bash bootstrap.sh
bash test.sh
```

Compose builds the Go Echo backend locally from `backend/`. Run `docker compose build cp-backend` after changing its source. Bootstrap generates local credentials, starts the core services, registers the gateway, starts one runtime and publishes Echo. Running it again reapplies the demo API configuration. Use admin and the password in state/admin.env.

| Service | URL | Host port behind HTTPS |
|---|---|---|
| Publisher | https://control.demo.orb.local | 19082 |
| Developer Portal | https://cp-portal.demo.orb.local/api-portal/default/views/default/api/echo | 30543 |
| Gateway | https://cp-api.demo.orb.local/echo/1.0/ping | 29080 |

In Publisher open Demo Project → Echo → Test. Wait for the test key and send GET /ping. In Developer Portal use the X-API-Key from state/test.key after the test. This API requires no subscription. The test checks web responses, CORS, 401 without a key and the echo response with a DevPortal key. It reuses that key on later runs.

## Images and sources

The manual Build demo images workflow builds Publisher and Platform API from [upstream API Platform](https://github.com/wso2/api-platform/tree/3d63a211238e407e26bdf31052d8e98ec48b09aa) and checks both registry manifests. The role mapping comes from that revision. TOML settings are adapted for this lab. See LICENSE for Apache 2.0. Third-party images retain their own licenses.

The default registry prefix is ghcr.io/thomasheinthura/choroeloabs_api_platform_demo. Private packages require GHCR login with package read access. For local OCI archives run BUILDX_BUILDER=multi bash build.sh with a docker-container Buildx builder named multi and cross-platform emulation. The build prints the output directory. Archives must be imported before using IMAGE_PREFIX=demo-local. The other images come directly from upstream registries.

## Operations and limits

| Service | vCPU | RAM (MiB) |
|---|---:|---:|
| cp-platform-api | 0.15 | 384 |
| api-control-plane | 0.05 | 128 |
| cp-api-portal | 0.10 | 384 |
| cp-redis | 0.05 | 128 |
| cp-backend | 0.35 | 64 |
| cp-gateway-controller | 0.10 | 320 |
| cp-gateway-runtime1 | 0.90 | 512 |
| cp-nginx | 0.30 | 128 |
| **Total** | **2.00** | **2048** |

Use `docker compose --profile gateway ps` and `docker compose --profile gateway logs --tail 50` locally. Keep logs private. Stop with `docker compose --profile gateway down` and restart with `docker compose --profile gateway up -d`. Keep state/ and all three named volumes together. Stop services before backing up those volumes and state/ to encrypted storage. Restore them together. Redis is ephemeral. A lost gateway token or encryption key may require fresh registration or a fresh lab.

One gateway runtime handles all requests. Restarting it interrupts API traffic. The eight container limits total 2 vCPUs and 2 GiB of RAM. These are ceilings. Docker and host overhead need additional memory. Check usage with `docker compose --profile gateway stats --no-stream`. The controller, portals, SQLite databases, Redis and host remain single points of failure. This prerelease lab uses self-signed internal TLS with verification disabled, local authentication and an empty model pricing file. Keep it isolated. Billing, SSO, production security and disaster recovery remain unverified. Registry and CI usage depend on account limits.

## Local load test (29 December 2026)

On ARM64 OrbStack, a host-side client scheduled 1,000 authenticated HTTPS GET requests per second to `/echo/1.0/ping` for 60 seconds with a three-second timeout. All 60,000 returned HTTP 200 and the expected Echo JSON. Median latency was 0.76 ms, p95 was 2.30 ms and p99 was 4.86 ms.

Across eight containers, Docker stats averaged 0.73 vCPU and 190.6 MiB of RAM. Sampled peaks were 1.07 vCPUs and 195.7 MiB. No containers restarted or reported an OOM kill. This short run excludes the host load generator and measures a local Echo response without a database or external service.
