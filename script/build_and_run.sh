#!/usr/bin/env bash
# Created by Peter C. Allport on 10/16/26.
set -euo pipefail

mode="${1:-run}"
case "$mode" in
  run|--build-only|--debug|--logs|--telemetry|--verify) ;;
  *) echo "Usage: $0 [run|--build-only|--debug|--logs|--telemetry|--verify] [xcodebuild arguments...]" >&2; exit 2 ;;
esac

launcher="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
shared="$HOME/Library/Application Support/Macflare/Development"
if [[ "$launcher" == "$shared" ]]; then
  repo_root="$(git rev-parse --show-toplevel)"
else
  repo_root="$(cd "$launcher/.." && pwd)"
fi
cd "$repo_root"
test -d macflare.xcodeproj || { echo "Run from a Macflare checkout." >&2; exit 1; }
configuration="${CONFIGURATION:-Debug}"
if [[ $# == 0 && "$configuration" == Debug && "$launcher" != "$shared" ]]; then
  ./script/swapify.sh run
  exec ./script/swapify.sh watch
fi
case "$configuration" in
  Debug|Release) ;;
  *) echo "CONFIGURATION must be Debug or Release." >&2; exit 2 ;;
esac
derived_data="${MACFLARE_DERIVED_DATA:-$repo_root/build/LocalSigned}"
derived_data="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve())' "$derived_data")"
app_bundle="$derived_data/Build/Products/$configuration/macflare.app"
app_binary="$app_bundle/Contents/MacOS/macflare"
# Leave OAuth settings out of the build environment, arguments and bundle.
mkdir -p "$derived_data"
signing_arguments=(CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES)
# Build the signed app with a checksum-pinned, universal connector. The
# fixture-only Swapify process above never receives the executable.
bash "$repo_root/script/Tunnels/prepare.sh"
signing_arguments+=("MACFLARE_CONNECTOR_BINARY=$repo_root/build/connector/cloudflared"
                    "MACFLARE_CONNECTOR_LICENSE=$repo_root/build/connector/LICENSE")
if [[ "$configuration" == Debug && -f "$shared/Signing.xcconfig" ]]; then
  signing_arguments+=(-xcconfig "$shared/Signing.xcconfig")
elif [[ -n "${MACFLARE_DEVELOPMENT_TEAM:-}" && -n "${MACFLARE_BUNDLE_ID:-}" ]]; then
  signing_arguments+=("CODE_SIGN_IDENTITY=Apple Development"
    "DEVELOPMENT_TEAM=$MACFLARE_DEVELOPMENT_TEAM" "PRODUCT_BUNDLE_IDENTIFIER=$MACFLARE_BUNDLE_ID")
elif [[ "$mode" == --build-only || "$configuration" == Release ]]; then
  entitlements="$derived_data/ad-hoc-$configuration.entitlements"
  python3 script/prepare_ad_hoc_entitlements.py "$configuration" "$entitlements"
  signing_arguments+=(CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= "MACFLARE_CODE_SIGN_ENTITLEMENTS=$entitlements")
else
  echo "Configure development signing per CONTRIBUTING.md or use --build-only." >&2
  exit 1
fi
if [[ "$configuration" == Debug ]]; then
  revision="$(git rev-parse --short HEAD)"
  if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
    revision="$revision (modified)"
  fi
  branch="$(git branch --show-current)"
  signing_arguments+=("MACFLARE_BRANCH=${branch:-Detached HEAD}"
    "MACFLARE_REVISION=$revision" "MACFLARE_WORKTREE=$(basename "$(dirname "$repo_root")")/$(basename "$repo_root")"
    "MACFLARE_BUILT_AT=$(date '+%Y-%m-%d %H:%M:%S %Z')")
fi

# Stop only the app built by this worktree, leaving other checkouts alone.
app_pids() {
  local pid
  for pid in $(pgrep -x macflare || true); do
    if [[ "$(ps -p "$pid" -o comm=)" == "$app_binary" ]]; then
      printf '%s\n' "$pid"
    fi
  done
}
env -u CLOUDFLARE_CLIENT_ID -u CLOUDFLARE_RESOURCE_SCOPES xcodebuild -project "$repo_root/macflare.xcodeproj" -scheme "Macflare Community" \
  -configuration "$configuration" -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$derived_data" -clonedSourcePackagesDirPath "$repo_root/build/SourcePackages" \
  -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  "${signing_arguments[@]}" "${@:2}" build

if [[ "$mode" == --build-only ]]; then
  codesign --verify --strict --deep "$app_bundle"
  exit 0
fi
if [[ "$configuration" == Debug ]]; then
  python3 "$launcher/install_development.py" "$app_bundle" "$mode"
  app_bundle="$HOME/Applications/Macflare.app"
  app_binary="$app_bundle/Contents/MacOS/macflare"
  echo "Installed $revision from ${branch:-Detached HEAD} at $app_bundle"
else
  # Never close a working session if rebuilding or provisioning failed.
  for pid in $(app_pids); do
    kill "$pid"
  done
  if [[ "$mode" != --debug ]]; then open -n "$app_bundle"; fi
fi

case "$mode" in
  --debug)
    xcrun lldb -- "$app_binary"
    ;;
  --logs)
    /usr/bin/log stream --info --style compact --predicate 'process == "macflare"'
    ;;
  --telemetry)
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$(plutil -extract CFBundleIdentifier raw "$app_bundle/Contents/Info.plist")\""
    ;;
  --verify)
    sleep 2
    if [[ -z "$(app_pids)" ]]; then
      echo "Macflare did not remain running after launch." >&2
      exit 1
    fi
    echo "Macflare is running from $app_bundle"
    ;;
  run) ;;
esac
