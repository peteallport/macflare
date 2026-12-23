# macflare

Macflare is a native macOS app for browsing Cloudflare resources and managing tags. See [authentication setup](Docs/authentication.md).

## Community Workflow

- Start with the [roadmap](https://github.com/users/peteallport/projects/6) and the current code on `main`. Reuse an existing issue when it covers the work. Prefer one focused pull request per change.
- Implement reusable behavior, UI, localization, and tests once in MacflareKit. Keep app startup and packaging in the app target. Express differences through available capabilities and test both supported and unavailable states.
- Keep the app independently buildable from a clean clone. When changing a public API, prefer an additive change and verify existing callers before removing the old interface.
- Track feature status and release dates on the roadmap. Verify the issue's full scope before marking it ready. Mark work released only after it ships.
- Treat every branch, commit, issue, pull request, attachment, and CI artifact as public. Review the full diff, history, prose, links, and media before publishing. Use only public references and synthetic examples. Exclude personal paths, account data, credentials, and unpublished project details.

## Launching Macflare

For UI work on Apple silicon, run `./script/build_and_run.sh`. Keep the fixture-only Swapify watcher running across view edits. Rebuild for model classes, signing, startup, or project changes. Keep live credentials out of previews and retain sandboxing and hardened runtime in Release.

Use `./script/build_and_run.sh --verify` for the single signed Debug copy in `~/Applications` and `--build-only` for checks. Reuse the signing identity across worktrees and keep overrides outside Git. Supply OAuth settings at runtime.

Before marking UI work complete, identify the preview or signed build and use it to visually compare the changed state with adjacent unaffected states.

## Development baseline

- Read `CONTRIBUTING.md` for toolchain, build/test commands, signing, and dependency updates.
- Target macOS 14.0+ only. iOS and iPadOS are possible future work, not current supported destinations. Preserve existing capability declarations unless the maintainer requests changes, and distinguish declared permissions from implemented features.
- Use Swift 6 with complete strict concurrency checking for the app and tests. Keep UI state on `@MainActor`, use actors for shared mutable state, and pass `Sendable` values across isolation boundaries. Do not bypass diagnostics without a documented safety invariant.
- The app uses only the local MacflareKit package, which has no package dependencies. Keep Swapify in the development launcher and out of app targets, views, and CI builds.
- Use Swift Testing for unit tests and XCTest for UI tests. SwiftData tests use in-memory stores. Verify Debug tests, Release, and hooks. Guard new SDK APIs for CodeQL’s older Xcode toolchain.
- Keep personal signing edits intact and unstaged. The pre-commit hook validates the index without modifying files or staging changes; never assume it scrubs signing values.
- Run SwiftFormat in lint mode and SwiftLint with the checked-in configuration. Keep the hook read-only: never autoformat, auto-fix, or stage files during a commit. See `CONTRIBUTING.md` for tool versions and full checks.
- Preserve human source creators and actual dates. New source files use `Created by Peter C. Allport`.

- Base feature branches on `main`. Run public-content checks before committing and pushing; never print matched secrets or add blanket scanner exemptions. See `CONTRIBUTING.md` for scanner versions and required checks.

## Implementation

- Preview stages changes. Save writes tags to Cloudflare. Label Mac-only actions explicitly and require typed confirmation for destructive bulk actions.
- Use Cloudflare orange in both appearances. Show expected listing limits as **Partial Coverage** without a warning icon.
- Prefer structs for value types; use reference types where identity is required, including SwiftData models.
- Use typed `Decodable` models for API payloads. Add `Hashable` when equality and collection semantics require it.
- Prefer accessible SwiftUI views. Use AppKit for missing macOS integration and wrap it narrowly for SwiftUI.
- Follow Apple's Human Interface Guidelines and Swift API Design Guidelines. Use clear names, focused functions, and documentation comments for public APIs or non-obvious behavior.
- Keep the README and contributor guide aligned with actual behavior. Distinguish provisioned capabilities from working features.
- Never log credentials or sensitive user data. Use the app’s own Data Protection Keychain group for saved sessions. Keep ad hoc sessions in memory.
- Enable iCloud key-value sync for table preferences and hashed, account-scoped selections only in builds provisioned with the iCloud key-value store entitlement. Keep preferences local in ad hoc builds and builds without that entitlement. Never sync credentials, resource contents, or search terms through iCloud.
- Use Context7 for current library/API documentation and primary-source web documentation when needed.

## License

Created by Peter C. Allport. Licensed under the [MIT License](LICENSE), which permits commercial use, modification, and redistribution. Preserve the copyright and permission notices in all copies or substantial portions of the software.

## Shared Development

Use the project skills in `.agents/skills` for development, MVC(N) feature creation, Cloudflare integration, UI Catalog and replay scenarios, visual regression, localization, and the Architecture Atlas. Keep matching feature names in physical Model, View, Controller, and Previews folders under Packages/MacflareKit/Sources/MacflareKit. Put reusable HTTP transport in Model/Network. See [the Atlas](Docs/Architecture/README.md).

Keep the Community app runnable from this repository alone. Run `bin/macflare architecture` and review generated changes after moving code. Use synthetic data for demonstrations, previews, captures, and tests. Keep the Debug catalog, developer settings, and replay out of Release.
