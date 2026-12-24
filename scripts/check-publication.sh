#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
mkdir -p "$work/repo/scripts" "$work/bin"
cp Makefile CHANGELOG.md stvor-stack-publish.sh "$work/repo/"
cp -R release "$work/repo/"
cp scripts/release.sh "$work/repo/scripts/"
if [[ -f scripts/release-profile.sh ]]; then cp scripts/release-profile.sh "$work/repo/scripts/"; fi
for arch in amd64 arm64; do
    printf '{"fixture":"%s"}' "$arch" >"$work/$arch.manifest"
done
amd=$(sha256sum <"$work/amd64.manifest")
arm=$(sha256sum <"$work/arm64.manifest")
jq --arg amd "sha256:${amd%% *}" --arg arm "sha256:${arm%% *}" \
    '.manifests = {amd64: $amd, arm64: $arm}' "$work/repo/release/upstream.json" >"$work/upstream"
mv "$work/upstream" "$work/repo/release/upstream.json"
cd "$work/repo"
git init -q
git add Makefile CHANGELOG.md stvor-stack-publish.sh release scripts
git -c user.name=Tester -c user.email=tester@example.invalid commit -qm fixture

export DIST="$work/package" STVOR_STACK=portainer-test STVOR_URL=https://stvor.example.invalid
export CALLS="$work/calls" PATH="$work/bin:$PATH"
export FIXTURE_IMAGES="$work"
printf -v STVOR_STACK_KEY 'sck_%032d' 0
export STVOR_STACK_KEY

cat >"$work/bin/skopeo" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'skopeo %s\n' "$1" >>"$CALLS"
case $1 in
    login) [[ "$*" != *"$STVOR_STACK_KEY"* ]]; cat >/dev/null ;;
    copy)
        [[ "$*" == *--preserve-digests* ]]
        [[ "${*: -2:1}" == docker://docker.io/portainer/portainer-ce@sha256:* ]]
        [[ "${*: -1}" == docker://registry.stvor.example.invalid/projects/portainer-test/portainer:1.1.1-* ]]
        ;;
    inspect)
        ref=${*: -1}
        if [[ "${WRONG_DIGEST:-0}" == 1 ]]; then
            printf '{}'
        else
            cat "$FIXTURE_IMAGES/${ref##*-}.manifest"
        fi
        ;;
    *) exit 91 ;;
esac
STUB
cat >"$work/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" != *"$STVOR_STACK_KEY"* ]]
cat >/dev/null
out=
kind=post
while (($#)); do
    case $1 in
        --head) kind=head ;;
        -o) out=$2; shift ;;
    esac
    shift
done
echo "curl $kind" >>"$CALLS"
printf '{}\n' >"$out"
if [[ "$kind" == post && "${FAIL_REGISTER:-0}" == 1 ]]; then exit 7; fi
echo -n 200
STUB
chmod +x "$work/bin/skopeo" "$work/bin/curl"

: >"$CALLS"
make --no-print-directory -s >"$work/help"
grep -q 'make inspect' "$work/help"
grep -q 'make release-inspect' "$work/help"
if make --no-print-directory -s release-check PROFILE=unknown >"$work/error" 2>&1; then
    echo 'FAIL: принят неизвестный профиль' >&2
    exit 1
fi
grep -q 'PROFILE' "$work/error"
if make --no-print-directory -s register >"$work/error" 2>&1; then
    echo 'FAIL: register подготовил отсутствующий пакет' >&2
    exit 1
fi
grep -q 'Нет пакета' "$work/error"
test ! -s "$CALLS"
make --no-print-directory -s release-check release-build
make --no-print-directory -s release-inspect >"$work/inspect"
for expected in portainer-test 1.1.1 amd64 arm64 sha256: PORTAINER_HTTP_PORT PORTAINER_HTTPS_PORT admin_password; do
    grep -q "$expected" "$work/inspect"
done
test ! -s "$CALLS"

make --no-print-directory -s release-push
[[ "$(cat "$CALLS")" == $'skopeo login\nskopeo copy\nskopeo inspect\nskopeo copy\nskopeo inspect' ]]
for arch in amd64 arm64; do
    (cd "$DIST/$arch"; sha256sum --check SHA256SUMS)
    cp "$DIST/$arch/SHA256SUMS" "$work/$arch.sums"
done

: >"$CALLS"
if WRONG_DIGEST=1 make --no-print-directory -s release-publish >"$work/error" 2>&1; then
    echo 'FAIL: принят посторонний digest в реестре' >&2
    exit 1
fi
grep -q 'Digest в реестре' "$work/error"
if grep -q '^curl' "$CALLS"; then exit 1; fi

: >"$CALLS"
if FAIL_REGISTER=1 make --no-print-directory -s release-publish >"$work/error" 2>&1; then
    echo 'FAIL: принят сбой POST' >&2
    exit 1
fi
[[ "$(grep -c 'curl post' "$CALLS")" == 1 ]]
: >"$CALLS"
make --no-print-directory -s release-register
make --no-print-directory -s release-publish
[[ "$(cat "$CALLS")" == $'curl head\ncurl post\ncurl head\ncurl post\nskopeo login\nskopeo copy\nskopeo inspect\nskopeo copy\nskopeo inspect\ncurl head\ncurl post\ncurl head\ncurl post' ]]
for arch in amd64 arm64; do
    cmp "$DIST/$arch/SHA256SUMS" "$work/$arch.sums"
    (cd "$DIST/$arch"; sha256sum --check SHA256SUMS)
done

: >"$CALLS"
if make --no-print-directory -s register STVOR_STACK=other >"$work/error" 2>&1; then
    echo 'FAIL: register принял пакет другого проекта' >&2
    exit 1
fi
grep -q 'манифест' "$work/error"
test ! -s "$CALLS"

echo 'Испорченный файл' >>"$DIST/arm64/CHANGELOG.md"
if make --no-print-directory -s register >"$work/error" 2>&1; then
    echo 'FAIL: register принял испорченный пакет' >&2
    exit 1
fi
grep -q 'контрольные суммы' "$work/error"
test ! -s "$CALLS"
if make --no-print-directory -s push >"$work/error" 2>&1; then
    echo 'FAIL: push принял испорченный пакет' >&2
    exit 1
fi
grep -q 'контрольные суммы' "$work/error"
test ! -s "$CALLS"
if make --no-print-directory -s release-publish >"$work/error" 2>&1; then
    echo 'FAIL: release-publish переписал испорченный пакет' >&2
    exit 1
fi
grep -q 'контрольные суммы' "$work/error"
test ! -s "$CALLS"

make --no-print-directory -s render
git -c user.name=Tester -c user.email=tester@example.invalid commit -qm next --allow-empty
if make --no-print-directory -s release-build >"$work/error" 2>&1; then
    echo 'FAIL: release-build переписал пакет другого коммита' >&2
    exit 1
fi
grep -q 'манифест' "$work/error"
for arch in amd64 arm64; do
    cmp "$DIST/$arch/SHA256SUMS" "$work/$arch.sums"
    (cd "$DIST/$arch"; sha256sum --check SHA256SUMS)
done
if make --no-print-directory -s register >"$work/error" 2>&1; then
    echo 'FAIL: register принял пакет другого коммита' >&2
    exit 1
fi
grep -q 'манифест' "$work/error"
test ! -s "$CALLS"
make --no-print-directory -s publish
[[ "$(cat "$CALLS")" == $'skopeo login\nskopeo copy\nskopeo inspect\nskopeo copy\nskopeo inspect\ncurl head\ncurl post\ncurl head\ncurl post' ]]
echo 'Portainer publication: OK'
