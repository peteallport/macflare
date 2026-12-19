# Contributing to macflare

Macflare Community is a native macOS app with PKCE sign-in, a resource workspace with tag writes and connection maps, tunnel management, and an isolated offline demo.

## Toolchain and platforms

| Concern | Baseline |
| --- | --- |
| App and test deployment target | macOS 14.0 |
| Supported destination | Mac; no iOS, iPadOS, or Mac Catalyst target |
| Language | Swift 6 with complete strict concurrency checking |
| App build requirement | Xcode 27 for the Icon Composer 2 artwork; Xcode 16 is no longer sufficient |
| Local validation toolchain | Xcode 27.0 (27A266a), Swift 6.4 |
| CI toolchain | Xcode 27.0 (27A266a) on GitHub-hosted `xcode-27` |

The development Mac must meet the chosen Xcode version's host OS requirements. That requirement is separate from the app's macOS 14 deployment target. Builds on a newer host do not establish runtime coverage on macOS 14.

The [Xcode 27 runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md#xcode) lists release Xcode 27.0 (27A266a) at `/Applications/Xcode_27.app`. GitHub currently labels the hosted image as preview; CI selects the release compiler explicitly through `DEVELOPER_DIR` and verifies its version and build number. Update this pin deliberately when the hosted image changes. Local Xcode selection can also be overridden per command without changing the machine's default:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -version
```

## Setup and verification

Install [SwiftFormat 0.64.0](https://github.com/nicklockwood/SwiftFormat/releases/tag/0.64.0) and [SwiftLint 0.65.1](https://github.com/realm/SwiftLint/releases/tag/0.65.1), placing their executables on `PATH`. CI downloads these exact versions and verifies their SHA-256 digests before running them. Update tool versions and checksums together after checking the formatting and lint rules.

Clone the repository, then enable staged validation once per clone:

```bash
git config core.hooksPath .githooks
```

Open `macflare.xcodeproj`, choose the `Macflare Community` scheme and **My Mac**, or check the build without launching it with `./script/build_and_run.sh --build-only`. This uses ad hoc signing when no development identity is configured.

### Development Launcher

For a persistent Dock target, configure the same Apple Development team and development bundle ID across checkouts. Set `MACFLARE_DEVELOPMENT_TEAM` and `MACFLARE_BUNDLE_ID` in your local shell, or use a private `~/Library/Application Support/Macflare/Development/Signing.xcconfig` for Debug signing overrides. Keep OAuth configuration out of this file. Ensure Xcode has provisioned the development app before running the launcher.

From the worktree you want to test, run `./script/build_and_run.sh --verify`. Debug verifies the signature and app identity before replacing `~/Applications/Macflare.app`. Pin this copy once. **Development** shows the branch, commit, worktree and build time. If startup fails, the installer restores the previous bundle. Release builds never replace the Dock app. Use `CONFIGURATION=Release ./script/build_and_run.sh --build-only` for a local Release check.

The launch check verifies process startup only. To exercise replacement and rollback with two distinct signed Debug builds, run `python3 -B script/test-development-install.py FIRST.app SECOND.app`. It uses a temporary destination and simulates launch failure.

For live access, follow the [authentication setup](Docs/authentication.md). Debug and Release builds share the same runtime configuration mechanism. Ad hoc builds use memory-only sessions. Test persistence with a provisioned app using a separate development bundle ID and your own registration.

Use these commands to run the Debug unit/UI tests and build Release with ad-hoc signing. The generated entitlement copies omit only push/iCloud claims that require provisioning, while retaining sandbox, file, network, and configuration-specific hot reload permissions. No Apple Developer account, provisioning profile, or signing certificate is needed for these checks; they do not validate provisioned cloud/push behavior:

```bash
python3 script/prepare_ad_hoc_entitlements.py Debug "$PWD/build/ad-hoc-Debug.entitlements"
xcodebuild test \
  -project macflare.xcodeproj -scheme "Macflare Community" \
  -configuration Debug -destination 'platform=macOS' \
  -parallel-testing-enabled NO \
  -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  MACFLARE_CODE_SIGN_ENTITLEMENTS="$PWD/build/ad-hoc-Debug.entitlements" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES DEVELOPMENT_TEAM=

python3 script/prepare_ad_hoc_entitlements.py Release "$PWD/build/ad-hoc-Release.entitlements"
xcodebuild build \
  -project macflare.xcodeproj -scheme "Macflare Community" \
  -configuration Release -destination 'generic/platform=macOS' \
  -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  MACFLARE_CODE_SIGN_ENTITLEMENTS="$PWD/build/ad-hoc-Release.entitlements" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES DEVELOPMENT_TEAM=

swiftformat macflare macflareTests macflareUITests Packages/MacflareKit/Sources Packages/MacflareKit/Tests --lint --cache ignore
swiftlint rules --config .swiftlint.yml > /dev/null
swiftlint lint --quiet --no-cache
python3 -B -u script/test-pre-commit.py
```

Unit tests use injected authentication dependencies and an in-memory SwiftData store. The welcome-screen UI test disables saved-session restoration in its Debug app process and checks the real sign-in control without opening Cloudflare or accessing the user's credentials. For an offline workspace, use a Debug scheme with environment variable `MACFLARE_UI_TESTING=1` and launch argument `-ResourceFixture`, or open the resource previews. The workspace UI test uses this fixture. The UI test host needs an active macOS graphical session; XCTest may request automation permission on a developer Mac.

The [CI workflow](.github/workflows/macos.yml) runs staged-validation regressions, formatting, lint, and build/test checks in one fresh hosted Mac job. It builds Release for both Apple Silicon and Intel, cancels superseded runs, checks that the dependency lockfile remains unchanged, and keeps raw logs and `.xcresult` bundles off uploaded artifacts. It uses immutable commits for [checkout](https://github.com/actions/checkout/releases/tag/v7.0.1) and [artifact upload](https://github.com/actions/upload-artifact/releases/tag/v7.0.2); the existing Dependabot configuration proposes action updates.

## App icon

[Default.icon](macflare/Default.icon) mirrors the unbadged Icon Composer document in the design collection. Both Debug and Release use this standard icon. Keep both right-hand arcs centered at (733, 609) with radii of 189 and 169 in the 1024-unit source. The app appears as **Macflare** in the Dock and menu bar. About and Diagnostics identify the Community Edition.

Preserve the Default document's material settings, its seven embedded SVGs, and the rear cloud's straight lower edge. The rear cloud uses matching native glass properties and a separate softer Dark/Mono asset. Every group has a watchOS-only translation of 24 points right and 24 points up; these saved design settings do not add a watchOS target or change the macOS composition. The app and tests remain macOS 14.0+ only.

Following [Apple's Icon Composer integration](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer), the asset compiler produces native icon stacks and flattened compatibility images in `Assets.car`, plus `Default.icns` for the Community target. It also supplies `CFBundleIconName` and `CFBundleIconFile`; do not add competing manual Info.plist entries or an empty `AppIcon` asset set. The generated compatibility images provide the fallback for macOS 14 and 15. Their system-rendered margins, shadows, and materials can differ from an Icon Composer preview export.

Use Xcode 27 to build the approved Icon Composer 2 refractivity/specular settings. Supporting design exports are reference previews, not a second runtime icon source. When updating the icon, review the native document and generated fallback, build Debug and Release, and verify the running app's About panel and Dock icon. Inspect the built bundle's icon keys, `.icns`, and `Assets.car` renditions as well. A build on current macOS verifies packaging but does not establish runtime coverage on macOS 14 or 15.

## Dependencies and hot reload

Use Swift Package Manager for third-party dependencies. Commit [`macflare.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`](macflare.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) whenever intentionally changing a package version. Normal builds use the resolved versions and must not silently update them. The current pin is [Inject 1.5.2](https://github.com/krzysztofzablocki/Inject/tree/1.5.2).

For an intentional dependency update, update the package in Xcode, review both the project requirement and lockfile diff, then run Debug tests and the Release build above. Do not delete the lockfile to fix a normal build.

For interactive UI work on Apple silicon, the default Run action and `./script/build_and_run.sh` start [Swapify 0.5.0](https://github.com/tornikegomareli/swapify/releases/tag/v0.5.0). The first run builds the pinned CLI under `build/` with background launch enabled. No global installation or agent hooks are needed. The launcher warms up the app and watches Swift files until you press Control-C. Keep one watcher per worktree.

```sh
./script/build_and_run.sh
```

Save a view to reload it. To relaunch with a watcher already running, use `./script/swapify.sh run`. With the watcher stopped, use `./script/swapify.sh reload Packages/MacflareKit/Sources/MacflareKit/View/Resources/ResourceList.swift` for an explicit reload without snapshots. Rebuild for changes to model classes, startup, dependencies, or signing. Reloading files with class definitions can cause duplicate Objective-C class registrations.

The reloadable app uses sample data and a separate ad hoc identity. Swapify disables App Sandbox and hardened runtime only for its Debug process. Keep the private `.swapify/` directory local. Use the wrapper so Xcode receives the fixture settings and locked packages. Use `./script/build_and_run.sh --verify` for live sign-in, Keychain, iCloud, and Dock testing. Regular Debug and Release builds retain sandboxing and hardened runtime. Release also retains library validation and omits debugger access. The existing Inject integration remains Debug-only.

## Packaging the tunnel connector

The development launcher’s signed build modes run `script/Tunnels/prepare.sh` before Xcode. It downloads the Apache-2.0 license and the macOS arm64 and amd64 archives from the [cloudflared 2026.10.1 release](https://github.com/cloudflare/cloudflared/releases/tag/2026.10.1). It verifies each SHA-256 digest and uses lipo to combine the binaries. Unchanged inputs are cached under `build/connector`. The Xcode packaging phase embeds the license, signs the helper with the build identity and sandbox inheritance, and copies the login agent definition. No binary is tracked in Git.

For a manual Xcode build or the test command above, run `bash script/Tunnels/prepare.sh` and supply both build settings:

```sh
MACFLARE_CONNECTOR_BINARY="$PWD/build/connector/cloudflared" \
MACFLARE_CONNECTOR_LICENSE="$PWD/build/connector/LICENSE"
```

Use a fresh derived-data directory when switching to a build without a helper. Plain Xcode, CI without these settings, and Swapify omit the executable. The signed helper test runs only when the tool is included. It invokes help and offline ingress validation, without publishing a service. Keep connector packaging separate from any future notarization or App Store approval.

## Signing and capabilities

The checked-in project has generic bundle identifiers and empty developer team/signing identity settings. Normal Xcode builds retain the original entitlements and require an appropriate Apple development identity, team, and provisioning configuration for cloud/push capabilities. The commands above and CI explicitly override the app-only `MACFLARE_CODE_SIGN_ENTITLEMENTS` setting with a generated ad-hoc copy; test targets keep their own signing settings. The generator never changes the checked-in entitlement files. This repository does not include a distribution or notarization workflow.

The [JSON project configuration](https://developer.apple.com/documentation/xcode/updating-your-xcode-project-configuration-file-format) in `macflare.xcodeproj/project.xcproj` is the sole source of project settings. Open the same `.xcodeproj` in Xcode 27 or later. Keep Xcode’s trailing commas and review conditional keys such as `[config=Debug]`. Keep a generic bundle identifier on each target.

Periphery 3.8 and CodeQL’s Xcode 26 toolchain need the older project format. `script/analysis-project.sh` converts a temporary copy of the **Git index** with Xcode 27. Stage the changes you intend to check first. The CodeQL copy restores the previous object version and explicit build phase defaults. Its converter verifies that every other field is unchanged. Only the generated project file crosses between CodeQL jobs. The analysis copy expires after one day. Normal builds and tests use the JSON project directly.

Keep personal Xcode signing changes out of commits. Prefer command-line build setting overrides for local signing. If Xcode edits `project.xcproj`, use selective staging to commit the intended shared changes while leaving the existing personal signing edits in the working tree. Avoid restoring the whole project file or staging it wholesale to address a hook failure.

The [pre-commit hook](.githooks/pre-commit) requires Python 3, Gitleaks, and the Swift tools above when staged Swift files need checking. It validates **staged contents only**, including staged formatter/linter configuration, so personal working edits do not affect the result. A staged change to a root or nested `.swiftformat` or `.swiftlint.yml` causes the hook to check all Swift sources in the index, even when no Swift file changed. It rejects signing artifacts and nonempty developer team, provisioning profile, or signing identity settings, including conditional build settings. It also checks project syntax, rejects bundle identifiers other than `com.example.macflare`, `com.example.macflareTests`, and `com.example.macflareUITests` (including conditional settings and variable references), and requires distinct identifiers across targets. Every target configuration must define its generic bundle identifier inline; inheriting it from an `.xcconfig` or project default is rejected. Keep contributor bundle IDs in unstaged local edits or command-line build overrides; selectively stage only the generic repository IDs. These checks never replace your local or staged values.

SwiftFormat checks whitespace without rewriting files; SwiftLint checks a focused set of code issues. Formatting differences and lint errors block the commit; lint warnings remain visible without blocking. The hook never rewrites the working tree, updates the index, or changes bundle identifiers. A rejection leaves both staged and unstaged changes intact so you can correct the staged configuration deliberately. Run `python3 -B -u script/test-pre-commit.py` after changing the hook.

Table preferences use iCloud key-value storage when the signed app has the corresponding entitlement. Provision this capability for the development App ID and keep signing overrides outside the repository. Only the build-variable form of the store identifier belongs in source control. Ad hoc builds restore preferences locally. OAuth tokens remain in the non-synchronizing Keychain on provisioned builds.

Both configurations use App Sandbox, incoming/outgoing networking, and read/write access to user-selected files. App-scoped bookmarks let Macflare reopen selected tunnel folders. The bundled helper retains only the sandbox and inheritance entitlements. The existing CloudKit/iCloud and development push entitlements remain in place. The iCloud container identifier list is empty, and SwiftData retains its default CloudKit selection. These declarations do not establish working sync or push registration. Debug alone disables library validation for injected code. Release retains library validation. Preserve the existing capability settings unless the maintainer requests a change.

## Project structure and conventions

Repository instructions for coding agents live in [AGENTS.md](AGENTS.md).

```text
macflare/                                # Community entry point, artwork, and entitlements
Packages/MacflareKit/Sources/MacflareKit/
├── Model/                               # Domain types, feature clients, and shared Network transport
├── Controller/                          # Feature workflows and observable state
├── View/                                # SwiftUI views and AppKit bridges
├── Previews/                            # Synthetic examples and named previews
├── Resources/                           # Shared string catalog
└── Shared/                              # Host integration and Community scene
Packages/MacflareKit/Tests/               # Package tests and offline render checks
macflareTests/                            # App-hosted tests, including packaged helper checks
macflareUITests/                          # XCTest UI tests
script/                                   # Build, analysis, and validation tools
```

Keep each feature's name consistent across Model, Controller, View, and Previews. After moving files, run `bin/macflare architecture` and review the [Architecture Atlas](Docs/Architecture/README.md). The generated tables stay local.

In the Debug UI Catalog, compare **Resource Map**, **Tunnels**, and **Tunnel Map** in both appearances. **Replay Scenarios** includes **Inspect a Resource Map** and **Browse Tunnels**. Rewind to the unselected table, choose a different tunnel, and check the resulting branch. These examples use synthetic data and never start a connector.

`bin/macflare test full` renders maps offscreen using the opaque fallback. The `-opaque` filenames distinguish these references from native Liquid Glass, which needs a window. Check the glass and its borders in the running fixture.

- Use Swift Testing for new unit tests and XCTest for UI tests.
- Keep UI state on `@MainActor`; use actors for shared mutable state and `Sendable` for values crossing isolation boundaries. Do not disable concurrency checking to silence diagnostics.
- Prefer value types unless reference identity is required, as with SwiftData models. Decode API payloads into typed `Decodable` models when networking is added.
- Write accessible SwiftUI views and use AppKit for macOS integration where needed.
- Keep public API documentation and README behavior accurate. Preserve source creator names and dates.

## Pull requests and license

Include a clear summary, relevant verification results, and screenshots for user-visible changes using the [PR template](.github/pull_request_template.md). Prefer focused changes and open completed work ready for review. Merging requires the maintainer's approval.

This project is licensed under the [MIT License](LICENSE), which permits commercial use, modification, and redistribution. Include the copyright and permission notices in all copies or substantial portions of the software.

## Quality and public-content policy

Work on short-lived branches from `main` and open a pull request back to `main`.
Every contributor change requires approval from `@peteallport`, the sole owner in
[CODEOWNERS](.github/CODEOWNERS). Another contributor's approval does not replace
that approval. This includes changes to workflows and to CODEOWNERS itself; GitHub
uses the ownership rules on the PR's base branch. New reviewable changes dismiss
previous approvals. Required checks must pass, the branch must be current with
`main`, and review conversations must be resolved before a contributor can merge.

Pete retains an administrator exception for ordinary direct pushes and his own
pull requests. GitHub does not allow an author to approve their own pull request.
This exception applies to the PR and quality rules, so owner pushes can reach
`main` before CI finishes; CI still runs afterward. Contributors and GitHub Apps
have no bypass. A separate rule blocks force pushes and deletion of `main` for
everyone, including the owner. Keep the bypass limited to the sole administrator
of this personal repository; reassess it before transferring the repository or
changing administrator access. Coding agents must still pass the required checks and obtain Pete's explicit
approval before merging a PR; the GitHub exception is not merge authorization.

GitHub Actions requires approval before workflows from any external fork
contributor run, including returning contributors. Approving a workflow run is
separate from approving its PR. Actions must use full commit SHA pins. Review any new action and its pinned
source before approving a workflow change. Keep default workflow permissions
read-only and automated PR approvals disabled. Existing PR
jobs receive no repository secrets and run on GitHub-hosted runners.

Install checksum-pinned validation tools in a directory on your PATH:

```bash
python3 script/install-quality-tools.py "$HOME/.local/bin" gitleaks periphery actionlint zizmor
export PATH="$HOME/.local/bin:$PATH"
git config core.hooksPath .githooks
```

The installer supports Apple Silicon macOS for all four tools and Linux x86-64 for
Gitleaks, actionlint, and zizmor. SwiftFormat and SwiftLint use the pins above.
The existing hooks path enables both pre-commit and pre-push; no global Git setting
is needed. Hooks can be bypassed or absent in another clone, so GitHub push
protection and required CI are additional layers, not substitutes.

- **Before commits:** Gitleaks scans the active index, alongside privacy checks for
  local home paths, literal Cloudflare account/zone IDs, private-key headers, signing
  material, private environment/configuration files, hardcoded Keychain services in the app snapshot, and `private/`, `captures/`, or
  `account-exports/` directories. These are explicit patterns, not a guarantee that
  all personal or business information can be recognized. Review the staged diff.
- **Before pushes and in CI:** scan the full ancestry of each pushed ref (CI: the checked-out revision) with
  Gitleaks and the private-content rules, including
  sensitive files added and later removed. All findings block; inline allow comments and
  repository/environment Gitleaks allowlists cannot suppress the scan. Diagnostics
  show file/rule only, never matched values. No blanket secret baseline is allowed.
- **Public information:** preserve creator attribution, intentional public links,
  and generic examples. Use synthetic account data in tests. Keep real OAuth client
  IDs out of the repository and distributed builds.
  Never commit real API responses, account exports, session tokens, private keys,
  provisioning files, screenshots containing private data, or local configuration.
  Images and arbitrary private prose still need human review.
- **Unused Swift:** Periphery 3.8.0 runs strictly against the `Macflare Community` scheme,
  including tests. Remove verified dead code; retain genuine framework entry points
  only with a narrow documented annotation. Do not add a blanket findings baseline.
- **Workflow safety:** actionlint 1.7.12 and zizmor 1.31.1 validate Actions. Actions
  use full commit pins, downloads use SHA-256 checks, and PR jobs receive no repository
  secrets. Gitleaks is pinned to 8.30.1. Update `script/quality-tools.json` deliberately,
  review upstream release notes, and rerun checks when updating any tool.
- **Security analysis:** CodeQL runs on macOS 26 with Xcode 26.6 (17F113),
  separately from the Xcode 27 build/test/Periphery job. GitHub documents an
  [Xcode 27 / Swift 6.4 tracing incompatibility](https://github.com/github/codeql/issues/22742).
  This scans the source using the older supported toolchain; it does not establish
  analysis of an Xcode 27 binary or future Swift 6.4-only source. Its analysis-only
  build excludes the Icon Composer 2 document and clears the app-icon name because
  the artwork requires Xcode 27; the main macOS job still compiles the full icon
  in Debug and Release. Revisit the pin when upstream adds support. CodeQL uses a
  clean, single-architecture Swift build
  with signing and compiler caches disabled. Compilation/extraction failures are
  failures, not clean security results. The security-extended suite reports findings;
  branch protection blocks high/critical security findings and error-level results.
- **Dependencies:** Dependabot updates Actions weekly. This is an Xcode-managed SPM
  project without a `Package.swift`, so do not add an inapplicable Swift Dependabot
  entry. Review Inject releases monthly, update the Xcode requirement and tracked
  lockfile together, and run Debug tests and the universal Release build. Review
  scanner/compiler compatibility at the same time.

Run the checks locally:

```bash
python3 script/check-public-content.py --history
python3 -B -u script/test-public-content.py
.githooks/pre-commit --all
python3 -B -u script/test-pre-commit.py
script/analysis-project.sh periphery
actionlint
zizmor --offline --no-progress .github/workflows
```

If a real credential is exposed, revoke/rotate it first. Do not paste it into a PR,
issue, log, or report. Report only the filename and credential category privately;
history rewriting requires a separately coordinated decision. A deleted file does
not erase earlier commits. Public PR prose and media require the same review as code.

`--history` checks HEAD's complete ancestry by default; `--revision <ref>` selects
another history. Pre-push validates every non-deleted ref supplied by Git, including
branches other than the checked-out branch. `--all-history` is an explicit audit of
all local refs, including retired development branches; those old refs may retain
historical local configuration. Clean promotion preserves final code changes without
importing that ancestry into main. It does not erase old GitHub PRs, forks, or caches.

## Coverage Suites

`bin/macflare test critical` runs package and app-hosted unit tests. `bin/macflare test full` adds offscreen comparisons, timings, catalog validation, and hook fixtures. Hosted CI additionally runs the UI suite, Periphery, and a universal Release build. The full jobs run nightly and on manual dispatch. Inspect synthetic captures in the workflow artifact. Logs and signing configuration stay off the artifact.

Keep accepted sidebar PNGs under `VisualReferences/` only after inspecting the same macOS major version and repeating the render. New images stay advisory until accepted. Check that a real search, selection, or save changes the replay checkpoint expected by its tests. The Debug catalog and replay are excluded from Release.

Run `python3 -B script/performance.py build/VisualReports` on the measuring host. The report identifies the processor and OS family. Once repeated samples under comparable load justify a limit, add a profile to `Config/Performance.json` keyed by the report profile, resource count, and measured operation in milliseconds. Review the change before enabling `--enforce`. A missing profile cannot pass enforcement.

The critical hosted job also renders Welcome and both inspector selection states offscreen. Full runs cover additional widths and appearances. Set `MACFLARE_REQUIRE_BASELINES=1` only after approving the matching reference set for that runtime. A mismatched reference produces a difference image. Store reports separately from baseline images. Do not treat a comparison against a newly generated image as a reviewed baseline.
