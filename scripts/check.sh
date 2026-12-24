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
        | select(.version == "1.1.1" and .release_counter == 3)
        | select(.images == [.components[0].image] and .components[0].version == "2.45.5")
        | .images[0]' "$dir/release.json")
    for file in compose parameters; do
        digest=$(sha256sum "$dir/$file.yaml" | cut -d' ' -f1)
        jq -e --arg key "$file" --arg digest "sha256:$digest" '.[$key].digest == $digest' "$dir/release.json" >/dev/null
    done
    for pair in '9000 9443' '19000 19443'; do
        read -r http_port https_port <<<"$pair"
        STACK_REGISTRY=registry.invalid STACK_SECRETS_DIR="$out" \
            PORTAINER_HTTP_PORT="$http_port" PORTAINER_HTTPS_PORT="$https_port" \
            docker compose --env-file /dev/null -p check -f "$dir/compose.yaml" config --format json |
            jq -e --arg image "registry.invalid/$image" --arg http "$http_port" --arg https "$https_port" '
                .services.portainer as $p | $p.image == $image and
                ($p.ports | length) == 2 and
                any($p.ports[]; .host_ip == "0.0.0.0" and .published == $http and .target == 9000) and
                any($p.ports[]; .host_ip == "0.0.0.0" and .published == $https and .target == 9443) and
                ($p.command | index("--http-enabled")) != null and
                ($p.command | index("--http-disabled")) == null and
                $p.healthcheck.test == ["CMD", "/bin/busybox", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:9000/api/system/status"] and
                $p.healthcheck.interval == "5s" and $p.healthcheck.timeout == "3s" and
                $p.healthcheck.retries == 3 and $p.healthcheck.start_period == "15s" and
                any($p.volumes[]; .source == "/var/run/docker.sock" and .target == .source) and
                any($p.volumes[]; .type == "volume" and .target == "/data") and
                any($p.secrets[]; .source == "admin_password")' >/dev/null
    done
done
bash stvor-stack-publish.sh --self-test
bash scripts/check-publication.sh
