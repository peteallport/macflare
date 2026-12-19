---
name: macflare-localization
description: Check or extend the shared Macflare string catalog.
---

# Macflare Localization

Keep technical values such as resource identifiers, API fields, and record types verbatim. Use localizable labels and locale-aware numbers and dates. Include plural variants where required. Review expansion and right-to-left layout in a synthetic scenario.

Build the package, then run `python3 -B script/check-localization.py --build Packages/MacflareKit/.build`. Check format specifiers, missing translations and renamed keys. Check the application bundle and package bundle separately.
