---
name: visual-regression
description: Diagnose Macflare render differences and performance samples.
---

# Visual Regression

Run `bin/macflare test full` with a fresh MACFLARE_REPORT_DIR and the selected MACFLARE_BASELINE_DIR. Compare only matching OS, width, appearance, and scenario. Inspect actual and expected PNGs, repeat the render, and record the commit and macOS version. Review timing against comparable hardware and load.

Missing references are pending review. Never copy new images over baselines just to pass. Separate synthetic screenshots from live account data and keep raw build logs private.
