#!/bin/sh
set -eu

case ${PROFILE:-portainer} in
    portainer) exec bash "$(dirname -- "$0")/release.sh" "workflow-$1" ;;
    *) printf 'PROFILE: в этом репозитории доступен portainer\n' >&2; exit 2 ;;
esac
