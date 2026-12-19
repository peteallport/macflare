#!/bin/bash
# Created by Peter C. Allport on 12/17/26.
# Only embed an explicitly supplied binary from a trusted build input.
set -euo pipefail
helpers="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
agents="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Library/LaunchAgents"
license="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/cloudflared-LICENSE.txt"
mkdir -p "$helpers" "$agents"
cp -fX "$SRCROOT/script/Tunnels/Login.plist" "$agents/com.macflare.tunnels.login.plist"
if [[ "$MACFLARE_CONNECTOR_BINARY" == "$SRCROOT/script/Tunnels/embed.sh" ]]; then
    if [[ -f "$helpers/cloudflared" ]]; then
        echo 'error: Clean this build directory before switching to a connector-free build.'
        exit 1
    fi
    exit 0
fi
test -x "$MACFLARE_CONNECTOR_BINARY"
test -s "$MACFLARE_CONNECTOR_LICENSE"
cp -fX "$MACFLARE_CONNECTOR_LICENSE" "$license"
tmp="$TEMP_DIR/macflare-cloudflared"
cp -fX "$MACFLARE_CONNECTOR_BINARY" "$tmp"
chmod 755 "$tmp"
if [[ "$CODE_SIGNING_ALLOWED" == YES ]]; then
    /usr/bin/codesign --force --options runtime --timestamp=none --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" \
      --entitlements "$SRCROOT/script/Tunnels/Inherit.plist" "$tmp"
fi
cp -fX "$tmp" "$helpers/cloudflared"
