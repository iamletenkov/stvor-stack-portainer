#!/usr/bin/env bash
# Один каталог релиза на архитектуру. Повтор из того же коммита даёт те же файлы.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.1.1
counter=3
stack=${STVOR_STACK:-portainer}
dist=${DIST:-dist}
source_repo=https://github.com/iamletenkov/stvor-stack-portainer
upstream=release/upstream.json
arches=(amd64 arm64)
files=(release.json compose.yaml parameters.yaml CHANGELOG.md)

fail() { echo "$*" >&2; exit 2; }
[[ $stack =~ ^[a-z0-9][a-z0-9-]{1,39}$ ]] || fail 'Недопустимый слаг STVOR_STACK'

image_ref() {
    local digest
    digest=$(jq -er --arg arch "$1" '.manifests[$arch]' "$upstream")
    [[ $digest =~ ^sha256:[a-f0-9]{64}$ ]] || fail "Неверный digest для $1"
    printf 'projects/%s/portainer:%s-%s@%s\n' "$stack" "$version" "$1" "$digest"
}

render_manifest() {
    local arch=$1 dir=$2 commit created image compose_sum params_sum
    commit=$(git rev-parse HEAD)
    created=$(date -u -d "@$(git log -1 --format=%ct)" +%FT%TZ)
    image=$(image_ref "$arch")
    compose_sum=$(sha256sum <"$dir/compose.yaml")
    params_sum=$(sha256sum <"$dir/parameters.yaml")
    jq --arg stack "$stack" --arg arch "$arch" --arg version "$version" --argjson counter "$counter" \
       --arg repo "$source_repo" --arg commit "$commit" --arg created "$created" --arg image "$image" \
       --arg compose "sha256:${compose_sum%% *}" --arg params "sha256:${params_sum%% *}" '
           . as $upstream |
           {
             schema: 2, stack: $stack, variant: $arch, version: $version,
             release_counter: $counter, created_at: $created,
             source: {repo: $repo, commit: $commit, pipeline: null},
             components: [{name: "portainer", repo: $upstream.repo, commit: $upstream.commit,
                           version: $upstream.version, image: $image}],
             images: [$image],
             compose: {file: "compose.yaml", digest: $compose},
             parameters: {file: "parameters.yaml", digest: $params},
             compat: {arch: $arch, min_agent: "5.13.0", os: null, l4t: null},
             flags: {security: false, lte_allowed: false},
             health: {window_seconds: 120}
           }' "$upstream"
}

check_paths() {
    local dir=$1 file
    [[ ! -L "$dir" && ! -e "$dir/changes.json" && ! -L "$dir/changes.json" ]] ||
        fail "Нужен обычный каталог пакета без changes.json: $dir"
    for file in "${files[@]}" SHA256SUMS; do
        [[ ! -L "$dir/$file" && ( ! -e "$dir/$file" || -f "$dir/$file" ) ]] ||
            fail "Нужен обычный файл: $dir/$file"
    done
}

render() {
    local arch dir image
    for arch in "${arches[@]}"; do
        dir="$dist/$arch"
        image=$(image_ref "$arch")
        check_paths "$dir"
        mkdir -p "$dir"
        sed "s|__IMAGE__|$image|" release/compose.release.yaml >"$dir/compose.yaml"
        cp release/parameters.yaml CHANGELOG.md "$dir/"
        render_manifest "$arch" "$dir" >"$dir/release.json"
        (cd "$dir" && sha256sum -- "${files[@]}" >SHA256SUMS)
        printf 'Подготовлен %s\n' "$dir"
    done
}

verify_packages() {
    local arch dir image
    for arch in "${arches[@]}"; do
        dir="$dist/$arch"
        check_paths "$dir"
        [[ -s "$dir/SHA256SUMS" ]] || fail "Нет пакета $dir. Выполните make render"
        cmp -s "$dir/SHA256SUMS" <(cd "$dir" && sha256sum -- "${files[@]}") ||
            fail "Не сходятся контрольные суммы: $dir"
        cmp -s "$dir/release.json" <(render_manifest "$arch" "$dir") ||
            fail "Проверьте манифест $dir. Он должен соответствовать слагу, коммиту и версии из checkout"
        image=$(image_ref "$arch")
        if ! cmp -s "$dir/compose.yaml" <(sed "s|__IMAGE__|$image|" release/compose.release.yaml) ||
            ! cmp -s "$dir/parameters.yaml" release/parameters.yaml ||
            ! cmp -s "$dir/CHANGELOG.md" CHANGELOG.md; then
            fail "Файлы $dir отличаются от шаблонов этого checkout"
        fi
    done
}

inspect() {
    local arch
    for arch in "${arches[@]}"; do
        jq -r '[
            "Проект \(.stack) · выпуск \(.version) (№ \(.release_counter)) · linux/\(.compat.arch)",
            "Пакет из \(.source.repo) @ \(.source.commit)",
            (.components[] | "\(.name) \(.version) · \(.repo) @ \(.commit)\n\(.image)")
        ] | .[]' "$dist/$arch/release.json"
    done
    printf '\nПараметры и секреты, заданные при назначении (parameters.yaml)\n'
    awk '
        /^parameters:/ { kind = "Параметр" }
        /^secrets:/ { kind = "Секрет" }
        /^  - name: / { print kind " " $3 }
    ' "$dist/amd64/parameters.yaml"
}

publication_target() {
    local status
    url=${STVOR_URL:-}
    url=${url%/}
    [[ $url =~ ^https://[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*(:[0-9]{1,5})?$ ]] || fail 'STVOR_URL должен быть HTTPS-адресом портала без пути'
    [[ ${STVOR_STACK_KEY:-} =~ ^sck_[a-zA-Z0-9_-]{16,128}={0,2}$ ]] || fail 'Укажите ключ проекта в STVOR_STACK_KEY'
    status=$(git status --porcelain --untracked-files=normal)
    [[ -z "$status" ]] ||
        fail 'Зафиксируйте изменения перед публикацией'
    registry="registry.${url#https://}"
}

push_images() {
    local arch ref tag upstream_image
    command -v skopeo >/dev/null || fail 'Установите skopeo для копирования образов'
    auth_dir=$(mktemp -d)
    trap 'rm -f -- "$auth_dir/auth.json"; rmdir -- "$auth_dir"' EXIT
    printf '%s' "$STVOR_STACK_KEY" | skopeo login --authfile "$auth_dir/auth.json" \
        --username ci --password-stdin "$registry"
    upstream_image=$(jq -er '.image' "$upstream")
    printf 'Образы будут скопированы в %s/projects/%s\n' "$registry" "$stack"
    for arch in "${arches[@]}"; do
        ref=$(jq -er '.images[0]' "$dist/$arch/release.json")
        tag=${ref%@*}
        skopeo copy --preserve-digests --authfile "$auth_dir/auth.json" \
            "docker://$upstream_image@${ref##*@}" "docker://$registry/$tag"
    done
}

register() {
    local arch
    printf 'Регистрация подготовленных пакетов проекта %s в %s\n' "$stack" "$url"
    for arch in "${arches[@]}"; do
        bash stvor-stack-publish.sh --url "$url" --stack "$stack" --version "$version" \
            --variant "$arch" --dir "$dist/$arch"
    done
}

case ${1:-} in
    render) render ;;
    inspect) verify_packages; inspect ;;
    push) publication_target; verify_packages; push_images ;;
    register) publication_target; verify_packages; register ;;
    publish) publication_target; render; verify_packages; push_images; register ;;
    *) fail 'Использование: release.sh render | inspect | push | register | publish' ;;
esac
