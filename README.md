# API Platform demo

Independent Apache 2.0 evaluation project. One Compose project runs nine services. The two web apps share authentication through Platform API. No standalone portal, external identity provider or custom key sync process is required.

```mermaid
flowchart LR
  Publisher --> PlatformAPI
  DevPortal -->|login and key webhooks| PlatformAPI
  PlatformAPI -->|publish| DevPortal
  Controller <-->|WebSocket| PlatformAPI
  Controller --> R1
  Controller --> R2
  Browser --> Nginx
  Nginx --> R1 & R2
  R1 & R2 --> MockBackend & Redis
```

## Run on macOS with OrbStack

Enable OrbStack HTTPS and trust its local CA. Install Docker Compose with raw env-file support, bash, jq, curl, OpenSSL and htpasswd with bcrypt support. The image targets are Linux ARM64 and AMD64. Plain Docker hosts need equivalent trusted HTTPS routing for the three names below. OrbStack supplies that routing on Mac.

```sh
git clone https://github.com/ThomasHeinThura/choroeloabs_api_platform_demo.git
cd choroeloabs_api_platform_demo
bash bootstrap.sh
bash test.sh
```

Bootstrap generates local credentials, starts the core services, registers the gateway, starts both runtimes and publishes PocBalance. Running it again reapplies the demo API configuration. Use admin and the password in state/admin.env.

| Service | URL | Host port behind HTTPS |
|---|---|---|
| Publisher | https://control.demo.orb.local | 19082 |
| Developer Portal | https://cp-portal.demo.orb.local/api-portal/default/views/default/api/poc-balance | 30543 |
| Gateway | https://cp-api.demo.orb.local/balance/1.0/accounts | 29080 |

In Publisher open Demo Core Banking → PocBalance → Test. Wait for the test key and send GET /accounts. In Developer Portal use the X-API-Key from state/test.key after the test. This API requires no subscription. The test checks web responses, CORS, 401 without a key and the mock account response with a DevPortal key. It reuses that key on later runs.

## Images and sources

The manual Build demo images workflow builds Publisher and Platform API from [WSO2 API Platform](https://github.com/wso2/api-platform/tree/3d63a211238e407e26bdf31052d8e98ec48b09aa) and checks both registry manifests. The role mapping comes from that revision. TOML settings are adapted for this lab. See LICENSE for Apache 2.0. Third-party images retain their own licenses.

The default registry prefix is ghcr.io/thomasheinthura/choroeloabs_api_platform_demo. Private packages require GHCR login with package read access. For local OCI archives run BUILDX_BUILDER=multi bash build.sh with a docker-container Buildx builder named multi and cross-platform emulation. The build prints the output directory. Archives must be imported before using IMAGE_PREFIX=demo-local. The other images come directly from upstream registries.

## Operations and limits

Use `docker compose --profile gateway ps` and `docker compose --profile gateway logs --tail 50` locally. Keep logs private. Stop with `docker compose --profile gateway down` and restart with `docker compose --profile gateway up -d`. Keep state/ and all three named volumes together. Stop services before backing up those volumes and state/ to encrypted storage. Restore them together. Redis is ephemeral. A lost gateway token or encryption key may require fresh registration or a fresh lab.

Only the runtime tier has two replicas. Nginx retries eligible upstream failures. The controller, portals, SQLite databases, Redis and host remain single points of failure. This prerelease lab uses self-signed internal TLS with verification disabled, local authentication and an empty model pricing file. Keep it isolated. No billing, SSO, production security, load or disaster recovery validation is included. Local runs use host resources. Registry and CI usage depend on account limits.
