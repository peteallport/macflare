---
name: macflare-development
description: Build or troubleshoot Macflare Community on macOS.
---

# Macflare Development

Use `bin/macflare doctor` and [the guide](../../../CONTRIBUTING.md). A local package change affects the app through MacflareKit. Use `bin/macflare build` for a build without installing. The launcher honors personal signing. For isolated checks, use the ad hoc commands in the guide.

Use `bin/macflare run` for a requested interactive Swapify session. Reload view edits with `bin/macflare reload FILE`. Rebuild when changing models, startup, build settings, or signing. Use synthetic data. A live tag save changes Cloudflare.

Run `bin/macflare test critical` for package and app-hosted tests. Use the full suite for the regression fixtures. Report UI, runtime, and provisioning coverage separately.
