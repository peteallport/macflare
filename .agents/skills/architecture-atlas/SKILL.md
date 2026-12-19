---
name: architecture-atlas
description: Refresh Macflare ownership, API, symbol, and view inventories.
---

# Architecture Atlas

Run `bin/macflare architecture` and inspect the local tables in `.build/architecture/`. Review changes to `Docs/Architecture/README.md` and run `bin/macflare architecture --check`. Keep the generated tables out of Git. Trace changed endpoints back to their scope declarations. Check a renamed feature for stale links and imports.

The lexical call index can conflate overloads or miss indirect dispatch. Confirm callers with Find References before deleting code. Treat preview markers as file-level hints, not proof of visual coverage.
