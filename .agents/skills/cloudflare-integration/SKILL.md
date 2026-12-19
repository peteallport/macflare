---
name: cloudflare-integration
description: Implement a resource or permission change in the Cloudflare inventory.
---

# Cloudflare Integration

Trace [the declared reads](../../../Docs/Architecture/endpoints.tsv) to ProductCatalog and InventoryPermissions. Verify the actual response envelope, pagination, read scope, and account or zone path against provider documentation. Preserve partial results when permission is missing.

Inject responses in tests. Cover stale completions after account switching, restricted access, cancellation, rate limits, and partial failure. Preserve the preview and confirmation boundary for writes. Never use customer identifiers in samples or log request bodies.
