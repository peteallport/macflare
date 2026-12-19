# Run Your Own Macflare

Use macOS with Xcode 27 and a Mac destination. The app supports macOS 14 and later. An Apple Developer account is optional for the demo.

## Explore the Demo

1. Clone the public repository and open its folder in Terminal.
2. Run `bin/macflare build`. A fresh machine uses ad hoc signing. If you already configured development signing, the launcher honors it.
3. Open `build/LocalSigned/Build/Products/Debug/macflare.app` and choose **Explore Demo**.
4. Select a resource to explore its connections, or edit sample tags. Choose **Tunnels** in the sidebar to inspect sample connectors and their routes. Demo mode uses synthetic data and leaves this Mac’s running connectors alone.
5. **Reset Demo** starts over with the selected sample account. **Exit Demo** discards the session.

For Xcode development, open `macflare.xcodeproj`, select **Macflare Community**, and choose **My Mac**. Keep your own signing and OAuth details outside the checkout. For a build without provisioned Apple services, use the launcher above or the explicit ad hoc settings in [Contributing](CONTRIBUTING.md).

## Connect Your Account

1. Create your own OAuth client using the [authentication guide](Docs/authentication.md). Register its exact loopback callback and start with account listing and read access.
2. Duplicate the Xcode scheme, disable sharing for the duplicate, and add `CLOUDFLARE_CLIENT_ID` to the Run environment. Set `CLOUDFLARE_RESOURCE_SCOPES` to the space-separated registered reads you need.
3. For launches outside Xcode, copy [the blank registration](Config/OAuth.example.json) to the owner-only registration file described in the guide. Keep secrets, tokens, and signing values out of this file.
4. Relaunch and choose **Sign In with Cloudflare**. Check **Diagnostics** for configuration status. Live tag saves change Cloudflare resources. Explore the demo first.

## Optional Signing and Sync

| Setting | Default | Personal Configuration |
| --- | --- | --- |
| Bundle ID | Generic example | Choose a unique application identifier that you own. |
| Development team | Empty | Select the team that provisions your identifier. |
| Table preferences | Local | Enable iCloud key-value storage for your App ID and provision it. |
| CloudKit containers | Empty | No container is needed for preferences. Only add one for your own CloudKit implementation. |
| Saved session | Memory only for ad hoc builds | Use a matching signed application identity and Keychain entitlement. |

1. Follow [Development Launcher](CONTRIBUTING.md#development-launcher) to copy [the blank settings](Config/Signing.example.xcconfig) and place signing overrides in your personal Application Support directory. Use a separate identity for each independent installation.
2. Confirm your profile covers the declared capabilities. Keep the key-value store identifier derived from your team prefix and bundle identifier.
3. Run `./script/build_and_run.sh --verify` only when you intend to replace the local development Dock copy. Quit, reopen, and verify your own session and preferences. Sign-out should affect only that registration.

Run `bin/macflare doctor` to check developer tooling. Run `bin/macflare feature DNS` to preview a feature layout. Use `--apply` only when ready. See [Architecture Atlas](Docs/Architecture/README.md) for source and API ownership.
