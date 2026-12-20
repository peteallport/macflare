# macflare

Macflare is a native macOS workspace for browsing Cloudflare resources, exploring their connections, managing tags, and running tunnels.

[Run your own copy](GETTING_STARTED.md) · [Architecture Atlas](Docs/Architecture/README.md) · [Contributor Guide](CONTRIBUTING.md)

Macflare is open source and currently in active development. [View the roadmap](https://github.com/users/peteallport/projects/6/views/3)

## 🚀 Getting started

- The app and tests target **macOS 14.0+** on Mac. iOS and iPadOS are possible future work, not supported build destinations.
- Use **Xcode 27.0 (27A266a)**, matching the native Icon Composer 2 artwork, development validation, and CI; see [toolchain details](CONTRIBUTING.md#toolchain-and-platforms).
- Local ad-hoc builds and tests do not require an Apple Developer account.

```bash
git clone https://github.com/peteallport/macflare.git
cd macflare
git config core.hooksPath .githooks
bin/macflare build
```

This builds Debug without installing it. With [development signing](CONTRIBUTING.md#development-launcher) configured, run `./script/build_and_run.sh --verify` to update and launch the shared Dock app. You can also open `macflare.xcodeproj` in Xcode and select the `Macflare Community` scheme on **My Mac**. See [CONTRIBUTING.md](CONTRIBUTING.md) for test commands, Release builds, signing, and [Swapify UI development](CONTRIBUTING.md#dependencies-and-hot-reload). The default `./script/build_and_run.sh` starts a separate fixture-only hot reload session on Apple silicon.

## 🛠️ Engineering baseline

- Swift 6 language mode and complete strict concurrency checking for the app and tests.
- The updated Default app icon uses native Icon Composer artwork and Xcode-generated compatibility images for older supported macOS releases. See [app icon maintenance](CONTRIBUTING.md#app-icon).
- Swift Package Manager with a tracked [`Package.resolved`](macflare.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved); Inject 1.5.2 is the sole Swift package dependency and its integration is Debug-only.
- In-memory SwiftData unit tests, a welcome-screen UI test, and regression tests for staged signing, SwiftFormat, and SwiftLint validation.
- The [macOS workflow](.github/workflows/macos.yml) runs Debug tests, a universal Release build, and Periphery. [Public-content checks](.github/workflows/quality.yml) and [CodeQL](.github/workflows/codeql.yml) run on pull requests and `main`.
- App Sandbox with incoming/outgoing network access and read/write access to user-selected files. Existing CloudKit and push notification entitlements are retained, but their application features are not implemented. Hot reload permissions are limited to Debug.

Use short-lived feature branches and pull requests into `main`; there is no separate integration branch. See [quality and public-content policy](CONTRIBUTING.md#quality-and-public-content-policy).

## Cloudflare sign-in

[Configure Cloudflare sign-in](Docs/authentication.md) to load accounts and browse resources. **Full Access** requests the configured reads and permission to manage tunnels, DNS, and tags in one sign-in. Choose **Read Only** or turn off individual features before signing in to limit access. For an existing session, choose **Request Full Access** in the account menu or **Update Access** on a specific action. Provisioned builds save sessions in Keychain. Ad hoc builds keep them in memory until you quit.

## Tunnels

Choose **Tunnels** in the sidebar. **All** combines the selected Cloudflare account and tunnels discovered on this Mac. **Selected Account** and **This Mac** narrow the list. A healthy tunnel can have a stopped local connector if another machine is connected.

![Tunnels table and inspector with sample data](Docs/Tunnels.png)

- Without signing in, use **New Tunnel → Quick Tunnel** for a local HTTP service, or select an existing local configuration. Choose the audience explicitly. Public links let anyone with the URL reach the service. Restricted links use email verification.
- **Grant Access** lets you select a configuration folder. **Partial Coverage** means discovery was incomplete. For a custom loopback metrics port, use **Check Local Metrics Port**. For processes started by another tool, Macflare displays available diagnostics and leaves stopping to that tool when ownership cannot be verified.
- Sign in to create or delete named tunnels, change remote settings, or manage private routes. Review public hostname and DNS changes together before saving. Stopping or removing a local connector leaves the Cloudflare tunnel intact. Account deletion requires typing the tunnel name.

Use the [packaged build](CONTRIBUTING.md#packaging-the-tunnel-connector) to run connectors. See [setup and limitations](Docs/tunnels.md) for local credentials, login, and administrator-assisted boot setup.

## Resource Map

Choose **Resources** in the sidebar. Select a row to explore its connections on the map above the table. Drag the divider to resize the map, or use **View Options → Show Resource Map** to hide or restore it. Select a card and choose **Focus** to follow its resource in the table. The map shows configured relationships. Lines do not indicate traffic or health.

Drag a card to bring it to the front, or drag the dotted canvas to pan. Hover temporarily raises a card and traces its path. Click to keep the path highlighted. Moving cards changes only the current view. Choose **Reset Layout** to restore the original positions and stacking order.

Pinch or hold Command while scrolling to zoom continuously around the pointer up to 300%. The map settles on the nearest 25% increment when you stop. Use **−** and **+** to move one step at a time. Choose **Fit to View** to see all connections, or click the percentage to return to 100%.

![Sample Worker with a custom domain, a route, and four bindings](Docs/ResourceMap.png)

Opening a Worker or Pages project reads its bindings. **Filters → Find Connections** checks Workers and production Pages configurations across the account so you can trace a database, namespace, bucket, or queue back to its callers. You can stop the scan. Missing permissions and incomplete listings can leave connections unknown. Choose **Refresh Resources** in the toolbar to reload the inventory.

In **Tunnels**, select a row and turn on **Connection Map** in the toolbar. Hover over a hostname or select it to trace its ingress rule to the corresponding origin. Private routes terminate at the tunnel. Local maps work while signed out. See [Live Service Map #15](https://github.com/peteallport/macflare/issues/15) for planned activity and management features.

![Sample tunnel with public rules and a private network](Docs/TunnelMap.png)

## Resource Workspace

Choose an account and optionally a domain in the toolbar. The **Tags** sidebar starts with no selection and shows all resources matching your other filters. Select one or more tag values to match any of them. **All Tags** clears tag value and key filters while keeping other search criteria. Select it again to clear its highlight. Choose **Filters → Tag Status** to show tagged, untagged, unknown, or unsupported resources. Press ⌘F to search names, IDs and tags. Combine terms such as `router env=prod`, `type:worker`, `domain:example.com` or `tag:team`. Choose **Filters** to add type or tag tokens. Multiple types match any selected type. Every selected tag key must be present. In **View Options**, choose **Group by Environment** or another tag to separate resources by value. **Group by Tag Key** shows a resource under each of its keys. Alternating rows are on by default. The footer counts distinct matches. Select a row to show its inspector, or press ⌥⌘I to toggle it. Click a tag to edit its key and value in **Manage Tags**, or click **Add Tag** to start with empty fields. Use ⇧⌘C to copy rows. Click headers to sort, drag to resize or reorder optional columns, and use **View Options** to change columns, density, striping or sidebar sections.

Macflare joins [Resource Tagging](https://developers.cloudflare.com/resource-tagging/) with account and zone listings, including Workers, D1, R2, KV, Queues, Access, DNS, and Pages. Choose **Coverage** or **Partial Coverage** in the footer to see counts and listing limits. **Update Access** appears there when a requested read permission is missing. Coverage depends on the [catalog](Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Network/ProductCatalog.swift), plan, and granted reads. A missing tag permission leaves tag status unknown. A type outside the tagging catalog appears under **Not Taggable**.

Select one or more resources and use **Actions** or the row context menu to edit names, manage tags, copy rows, or preview deletion. Each resource counts once across tag groups. For deletion, type the exact phrase shown (for example, `delete 3 records`) to enable **Preview** and **Save on This Mac**. **Preview** keeps changes in the current window. Filters match both the original and previewed rows. **Discard Changes** drops unsaved edits.

In Live mode, **Save** sends tag changes to Cloudflare with Tag Write access. Macflare checks current tags before writing and stops a bulk save at the first failure. Confirmed changes remain on Cloudflare. **Preview Earlier Tags** lets you review matching edits from older builds before sending them. Sample data supports previews only for tags.

Renaming and hiding resources with **Save on This Mac** affects this Mac only. **Restore Cloudflare Data** clears those changes and any earlier saved previews. It cannot undo Cloudflare writes.

For D1, Macflare requests database UUIDs and names only. Within each account it matches the UUID to the tag resource ID, even after a rename. A database without a matching row appears as untagged only after the tag cursor ends successfully. Incomplete reads leave tag status unknown or the previous snapshot stale. **Tag Listing Only** marks entries without a matching inventory row.

Macflare remembers native column customization, row appearance, sidebar width, and inspector visibility and width. It restores grouping and selected rows separately for each Cloudflare account as matching resources load. With iCloud key-value storage provisioned, these preferences sync between Macs using the same iCloud account. Resource selections use account-scoped hashes. Selection data over 64 KiB stays local. Credentials, resource contents, and search terms are excluded.

Each window keeps snapshots in memory by account until sign-out or window closure. The last selected domain ID persists per account. Macflare refreshes on account selection, foreground activation and ⌘R. While open it normally refreshes every five minutes, doubling the delay up to an hour for failures or partial responses. Offline or server failures leave the previous result marked stale.

See [resource read scopes](Docs/authentication.md#resource-read-scopes) to configure access. In Debug, open **Settings** to switch between Live and Fixture data or hide sidebar sections.

## ❤️ Support macflare

- App Store distribution is planned.
- A project by [Peter C. Allport](https://peteallport.com), feel free to reach out!
- Consider [sponsoring macflare](https://github.com/sponsors/peteallport).

## 📄 License

This project is licensed under the [MIT License](LICENSE).

You’re free to use, modify, distribute, and sell the software, including for commercial purposes, provided you include the copyright and permission notices in all copies or substantial portions of the software.
