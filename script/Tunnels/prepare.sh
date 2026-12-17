#!/bin/bash
# Created by Peter C. Allport on 12/17/26.
# Fetch only at build time. Never download executable code from the app.
set -euo pipefail
cd "$(dirname "$0")/../.."
version=2026.10.1
output="$PWD/build/connector"
mkdir -p "$output"
cd "$output"
verify() { [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$2" ]]; }
fetch() {
    if [[ -f "$1" ]] && verify "$1" "$3"; then return; fi
    local pending
    pending=$(mktemp "$output/download.XXXXXXXX")
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 2 "$2" -o "$pending"
    verify "$pending" "$3" || { echo "Unexpected cloudflared artifact digest." >&2; exit 1; }
    mv "$pending" "$1"
}
fetch LICENSE "https://raw.githubusercontent.com/cloudflare/cloudflared/$version/LICENSE" 58d1e17ffe5109a7ae296caafcadfdbe6a7d176f0bc4ab01e12a689b0499d8bd
for arch in arm64 amd64; do
    case $arch in
        arm64) digest=647615df99d49cd179ea5e13ef760b9bbfb33630f6ae62f87e33dfadda60adcc ;;
        amd64) digest=3b0dbaf378337e9d7fb6cd235a76d1d6a7dee434c2d8edf9281164fb6a3837ab ;;
    esac
    file="cloudflared-darwin-$arch.tgz"
    fetch "$file" "https://github.com/cloudflare/cloudflared/releases/download/$version/$file" "$digest"
    tar -xOf "$file" cloudflared > "cloudflared-$arch"
    test -s "cloudflared-$arch"
done
lipo -create cloudflared-arm64 cloudflared-amd64 -output cloudflared
lipo -verify_arch arm64 cloudflared
lipo -verify_arch x86_64 cloudflared
chmod 755 cloudflared
