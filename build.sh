#!/usr/bin/env bash
set -euo pipefail
revision=3d63a211238e407e26bdf31052d8e98ec48b09aa
src=$(mktemp -d)
git -C "$src" init -q
git -C "$src" fetch -q --depth=1 https://github.com/wso2/api-platform.git "$revision"
git -C "$src" checkout -q --detach "$revision"
cd "$src"
target=(--platform linux/amd64,linux/arm64)
output=(--output "type=oci,dest=$src/publisher.tar")
if [[ ${1:-} == push ]]; then
  output=(--push)
fi
prefix=${IMAGE_PREFIX:-demo-local}
label=org.opencontainers.image.source=https://github.com/ThomasHeinThura/choroeloabs_api_platform_demo
docker buildx build "${target[@]}" --build-context httpkit=./httpkit --label "$label" -t "$prefix/api-control-plane:poc-20261229" "${output[@]}" portals/api-control-plane
docker buildx build "${target[@]}" --build-context httpkit=./httpkit --build-context common=./common --build-arg VERSION=0.17.0-SNAPSHOT --build-arg GIT_COMMIT="$revision" -f platform-api/Dockerfile.build --output type=local,dest=platform-api/bin,platform-split=false platform-api
if [[ ${1:-} != push ]]; then output=(--output "type=oci,dest=$src/platform.tar"); fi
docker buildx build "${target[@]}" --label "$label" -t "$prefix/platform-api:poc-20261229" "${output[@]}" -f platform-api/Dockerfile .
echo "Build directory: $src"
