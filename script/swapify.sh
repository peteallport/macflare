#!/usr/bin/env bash
# Created by Peter C. Allport on 12/15/26.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${CONFIGURATION:-Debug}" == Debug ]] || { echo "Swapify is Debug only." >&2; exit 2; }
tool="$PWD/build/swapify-0.5.0/bin/swapify"
if [[ ! -x "$tool" ]]; then
  ./script/install_swapify.sh
fi
unset CLOUDFLARE_CLIENT_ID CLOUDFLARE_RESOURCE_SCOPES XCODE_XCCONFIG_FILE MACFLARE_DEVELOPMENT_TEAM MACFLARE_BUNDLE_ID
umask 077
case "${1:-run}" in
  run) PATH="$PWD/script/swapify-bin:$PATH" exec "$tool" run --mac ;;
  reload) shift; exec "$tool" reload --no-snapshot "$@" ;;
  watch) exec "$tool" watch ;;
  *) echo "Usage: $0 [run|reload FILE...|watch]" >&2; exit 2 ;;
esac
