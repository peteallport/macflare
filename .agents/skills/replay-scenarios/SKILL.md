---
name: replay-scenarios
description: Record, branch, or repair an isolated Macflare replay scenario.
---

# Replay Scenarios

Inspect ResourceReplay and its tests first. Recreate the visible state and its synthetic inventory together. Capture the intent that produced each checkpoint. Ensure rewind discards work from the abandoned branch and delayed responses cannot update the new session.

Replay against DemoEnvironment. Check empty, partial, and failed responses, repeated seeks, and a divergent edit. Exclude Keychain, iCloud, external browser sessions, clipboard side effects, and live network clients.
