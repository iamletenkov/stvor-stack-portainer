#!/usr/bin/env bash
set -euo pipefail
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
export DIST="$out" STVOR_STACK=portainer-test
bash scripts/release.sh render
for arch in amd64 arm64; do
    dir="$out/$arch"
    image=$(jq -er --arg arch "$arch" '
        select(.stack == "portainer-test" and .variant == $arch and .compat.arch == $arch)
        | select(.images == [.components[0].image]) | .images[0]' "$dir/release.json")
    for file in compose parameters; do
        digest=$(sha256sum "$dir/$file.yaml" | cut -d' ' -f1)
        jq -e --arg key "$file" --arg digest "sha256:$digest" '.[$key].digest == $digest' "$dir/release.json" >/dev/null
    done
    for port in 9443 19443; do
        STACK_REGISTRY=registry.invalid STACK_SECRETS_DIR="$out" PORTAINER_HTTPS_PORT="$port" \
            docker compose -p check -f "$dir/compose.yaml" config --format json |
            jq -e --arg image "registry.invalid/$image" --arg port "$port" '
                .services.portainer as $p | $p.image == $image and
                ($p.ports | length) == 1 and ($p.ports[0] |
                  .host_ip == "0.0.0.0" and .published == $port and .target == 9443) and
                any($p.volumes[]; .source == "/var/run/docker.sock" and .target == .source) and
                any($p.volumes[]; .type == "volume" and .target == "/data") and
                any($p.secrets[]; .source == "admin_password")' >/dev/null
    done
done
bash stvor-stack-publish.sh --self-test
