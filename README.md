# macflare

Power tools for Cloudflare natively on macOS. Coming very soon!

Macflare is open source and currently in active development. [View the roadmap](https://github.com/users/peteallport/projects/6/views/3)

## 🚀 Getting started

- The app and tests target **macOS 14.0+** on Mac. iOS and iPadOS are possible future work, not supported build destinations.
- Use **Xcode 27.0 (27A266a)**, matching the native Icon Composer 2 artwork, development validation, and CI; see [toolchain details](CONTRIBUTING.md#toolchain-and-platforms).
- Local ad-hoc builds and tests do not require an Apple Developer account.

```bash
git clone https://github.com/peteallport/macflare.git
cd macflare
git config core.hooksPath .githooks
./script/build_and_run.sh --build-only
```

This builds Debug without installing it. With [development signing](CONTRIBUTING.md#development-launcher) configured, run `./script/build_and_run.sh --verify` to update and launch the shared Dock app. You can also open `macflare.xcodeproj` in Xcode and select the `macflare` scheme on **My Mac**. See [CONTRIBUTING.md](CONTRIBUTING.md) for test commands, Release builds, signing, and [Swapify UI development](CONTRIBUTING.md#dependencies-and-hot-reload). The default `./script/build_and_run.sh` starts a separate fixture-only hot reload session on Apple silicon.

## 🛠️ Engineering baseline

- Swift 6 language mode and complete strict concurrency checking for the app and tests.
- The updated Default app icon uses native Icon Composer artwork and Xcode-generated compatibility images for older supported macOS releases. See [app icon maintenance](CONTRIBUTING.md#app-icon).
- Swift Package Manager with a tracked [`Package.resolved`](macflare.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved); Inject 1.5.2 is the sole third-party dependency and its integration is Debug-only.
- In-memory SwiftData unit tests, a welcome-screen UI test, and regression tests for staged signing, SwiftFormat, and SwiftLint validation.
- The [macOS workflow](.github/workflows/macos.yml) runs Debug tests, a universal Release build, and Periphery. [Public-content checks](.github/workflows/quality.yml) and [CodeQL](.github/workflows/codeql.yml) run on pull requests and `main`.
- App Sandbox with incoming/outgoing network access and user-selected read-only file access. Existing CloudKit and push notification entitlements are retained, but their application features are not implemented. Hot reload permissions are limited to Debug.

Use short-lived feature branches and pull requests into `main`; there is no separate integration branch. See [quality and public-content policy](CONTRIBUTING.md#quality-and-public-content-policy).

## Cloudflare sign-in

[Configure Cloudflare sign-in](Docs/authentication.md) to load accounts and use the read-only workspace. Macflare uses PKCE. Provisioned builds save sessions in Keychain. Ad hoc builds keep them in memory until you quit.

## Resource Workspace

Choose an account and optionally a domain in the toolbar. The sidebar shows all known resources, tag status and clickable key counts for the account. Filter by name (⌘F), type, key, value or an exact pair such as `env=prod`. Grouping shows a resource under each of its keys. The footer counts distinct matches. Select a row and press ⌥⌘I for its ID and tags.

Macflare joins [Resource Tagging](https://developers.cloudflare.com/resource-tagging/) with account and zone listings, including Workers, D1, R2, KV, Queues, Access, DNS and Pages. Open **Inventory Coverage** from the footer to see type counts, filter the list or check missing permissions. Coverage depends on the [catalog](macflare/Services/API/ProductCatalog.swift), plan and granted reads. A missing tag permission leaves tag status unknown. A type outside the tagging catalog appears under **Not Taggable**.

Select one or more resources, open the inspector and choose **Manage Tags** to preview adding, changing or removing a key. Previews stay in memory. **Discard Preview** clears them. A refresh discards conflicting proposals. Macflare sends no tag writes.

For D1, Macflare requests database UUIDs and names only. Within each account it matches the UUID to the tag resource ID, even after a rename. A database without a matching row appears as untagged only after the tag cursor ends successfully. Incomplete reads leave tag status unknown or the previous snapshot stale. **Tag Listing Only** marks entries without a matching inventory row.

Each window keeps snapshots in memory by account until sign-out or window closure. The last selected domain ID persists per account. Macflare refreshes on account selection, foreground activation and ⌘R. While open it normally refreshes every five minutes, doubling the delay up to an hour for failures or partial responses. Offline or server failures leave the previous result marked stale.

See [resource read scopes](Docs/authentication.md#resource-read-scopes) to configure access. In Debug, open **Settings** to switch between Live and Fixture data or hide sidebar sections.

## ❤️ Support macflare

- App Store distribution is planned.
- A project by [Peter C. Allport](https://peteallport.com), feel free to reach out!
- Consider [sponsoring macflare](https://github.com/sponsors/peteallport).

## 📄 License

This project is licensed under the [MIT License](LICENSE).

You’re free to use, modify, distribute, and sell the software, including for commercial purposes, provided you include the copyright and permission notices in all copies or substantial portions of the software.
