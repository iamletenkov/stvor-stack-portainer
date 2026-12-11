#!/usr/bin/env bash
# Один каталог релиза на архитектуру. Повтор из того же коммита даёт те же файлы.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.0.0
counter=1
stack=${STVOR_STACK:-portainer}
dist=${DIST:-dist}
source_repo=https://github.com/iamletenkov/stvor-stack-portainer
upstream=release/upstream.json
arches=(amd64 arm64)

fail() { echo "$*" >&2; exit 2; }
[[ $stack =~ ^[a-z0-9][a-z0-9-]{1,39}$ ]] || fail 'Недопустимый слаг STVOR_STACK'

render() {
    local commit created arch dir digest image compose_sum params_sum
    commit=$(git rev-parse HEAD)
    created=$(date -u -d "@$(git log -1 --format=%ct)" +%FT%TZ)
    for arch in "${arches[@]}"; do
        dir="$dist/$arch"
        digest=$(jq -er --arg arch "$arch" '.manifests[$arch]' "$upstream")
        [[ $digest =~ ^sha256:[a-f0-9]{64}$ ]] || fail "Неверный digest для $arch"
        image="projects/$stack/portainer:$version-$arch@$digest"
        mkdir -p "$dir"
        sed "s|__IMAGE__|$image|" release/compose.release.yaml >"$dir/compose.yaml"
        cp release/parameters.yaml CHANGELOG.md "$dir/"
        compose_sum=$(sha256sum <"$dir/compose.yaml")
        params_sum=$(sha256sum <"$dir/parameters.yaml")
        jq --arg stack "$stack" --arg arch "$arch" --arg version "$version" --argjson counter "$counter" \
           --arg repo "$source_repo" --arg commit "$commit" --arg created "$created" --arg image "$image" \
           --arg compose "sha256:${compose_sum%% *}" --arg params "sha256:${params_sum%% *}" '
           {
             schema: 2, stack: $stack, variant: $arch, version: $version,
             release_counter: $counter, created_at: $created,
             source: {repo: $repo, commit: $commit, pipeline: null},
             components: [{name: "portainer", repo, commit, version, image: $image}],
             images: [$image],
             compose: {file: "compose.yaml", digest: $compose},
             parameters: {file: "parameters.yaml", digest: $params},
             compat: {arch: $arch, min_agent: "5.13.0", os: null, l4t: null},
             flags: {security: false, lte_allowed: false},
             health: {window_seconds: 120}
           }' "$upstream" >"$dir/release.json"
    done
}

publish() {
    local url host registry arch ref tag upstream_image
    url=${STVOR_URL%/}
    [[ $url =~ ^https://[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*(:[0-9]{1,5})?$ ]] || fail 'STVOR_URL должен быть HTTPS-адресом портала без пути'
    [[ ${STVOR_STACK_KEY:-} =~ ^sck_[a-zA-Z0-9_-]{16,128}={0,2}$ ]] || fail 'Укажите ключ проекта в STVOR_STACK_KEY'
    command -v skopeo >/dev/null || fail 'Установите skopeo для копирования образов'
    git diff --quiet HEAD -- || fail 'Зафиксируйте изменения перед публикацией'
    render
    host=${url#https://}
    registry="registry.$host"
    auth_dir=$(mktemp -d)
    trap 'rm -r "$auth_dir"' EXIT
    printf '%s' "$STVOR_STACK_KEY" | skopeo login --authfile "$auth_dir/auth.json" \
        --username ci --password-stdin "$registry"
    upstream_image=$(jq -er '.image' "$upstream")
    for arch in "${arches[@]}"; do
        ref=$(jq -er '.images[0]' "$dist/$arch/release.json")
        tag=${ref%@*}
        skopeo copy --preserve-digests --authfile "$auth_dir/auth.json" \
            "docker://$upstream_image@${ref##*@}" "docker://$registry/$tag"
    done
    for arch in "${arches[@]}"; do
        bash stvor-stack-publish.sh --url "$url" --stack "$stack" --version "$version" \
            --variant "$arch" --dir "$dist/$arch"
    done
}

case ${1:-} in
    render) render ;;
    publish) : "${STVOR_URL:?Укажите адрес портала}"; publish ;;
    *) fail 'Использование: release.sh render | publish' ;;
esac
