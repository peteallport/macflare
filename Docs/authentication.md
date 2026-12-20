# Cloudflare sign-in

Use a [Cloudflare OAuth client](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/) configured for the authorization code flow with PKCE, refresh tokens, and the loopback callback `http://127.0.0.1:8976/oauth/callback`. Select Account Settings Read. For the default **Full Access** sign-in, register `argotunnel.read`, `argotunnel.write`, `zone.read`, `dns.read`, `dns.write`, `tag.read`, and `tag.write` along with the inventory reads you use. Mark writes optional so users can decline them on the consent screen.

Set `CLOUDFLARE_CLIENT_ID` in a private, unshared Xcode scheme under **Run → Arguments → Environment Variables**. Keep the value out of source files, shared schemes, build settings, and app bundles. The app reads it at launch. An explicit client ID overrides the entire local registration, including its scopes.

For Dock launches, place an owner-only `macflare/OAuth.local.json` in the app container’s Library/Application Support directory. Use a JSON object with a `clientID` string and an optional `readScopes` array of registered read scope strings. Never include tokens, client secrets or signing information. The app reads this file at startup, so replacing the app with another build using the same container preserves the registration. Keep it outside all checkouts. Missing or invalid configuration disables session restoration. Tests skip this file.

## Session Storage

Use a distinct bundle ID for each independently signed app. Macflare uses the signed application identifier as its private Data Protection Keychain group. Each OAuth registration has its own item, accessible only while this Mac is unlocked. Sign-out removes only the current item.

Ad hoc builds and builds without a matching application identifier keep tokens in memory until you quit. Earlier Keychain entries are left untouched. Sign in again after switching identities or upgrading from the previous storage format.

## Resource Read Scopes

Set `CLOUDFLARE_RESOURCE_SCOPES` in the same launch environment to request a space-separated list of read scopes approved for your registration. The [allowlist](../Packages/MacflareKit/Sources/MacflareKit/Model/Authentication/CloudflareOAuthConfig.swift) includes the following core examples. Confirm each identifier in your own client before including it. The catalog can show partial coverage when the required read is unavailable.

| Scope | Coverage |
| --- | --- |
| `tag.read` | Resource tags |
| `zone.read` | Domains |
| `dns.read` | DNS records |
| `workers-scripts.metadata_read` | Workers and Durable Object namespaces |
| `d1.read` | D1 databases |
| `access-app.read` | Access applications |
| `access-service-token.read` | Access service token metadata |

Use [Cloudflare’s OAuth scope catalog](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/) to check the identifiers in the [inventory read list](../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Network/InventoryPermissions.swift). Include only reads approved for your client. After updating the runtime file, reopen Macflare. **Update Access** in Inventory Coverage requests missing inventory reads while keeping the session’s existing permissions. The existing session stays in place if consent is cancelled. A successful update starts a new scan. Scope suggestions are examples, as the API may also accept other grants. Roles, zone restrictions, plan availability, and endpoints without read-only OAuth access can still limit results.

## Verification

Use the [offline fixture](../CONTRIBUTING.md) to inspect the workspace without an account. To check a live session, sign in, verify the expected accounts and authorized resources, then sign out. On a provisioned build, also quit and reopen the app before signing out to check restoration. An ad hoc build should reopen signed out. Keep account data and authorization details out of test reports.

## Write Access

**Full Access** is selected by default. Macflare requests the configured reads, the three supported writes, and their required reads together. For a restricted client or a narrower grant, open **Full Access** before signing in. Choose **Read Only** to request just the configured reads, or adjust **Manage Tunnels**, **Manage DNS**, and **Manage Tags** individually.

An existing session keeps the permissions Cloudflare granted. Macflare refreshes that session without opening the browser. Choose **Request Full Access** in the account menu to upgrade an older or restricted session in one step. To add only the permissions needed for a specific action, use **Update Access** at that action. Cancelling keeps the current session and draft. After authorization, review and submit the change separately. If Cloudflare rejects a scope, check the [registered permissions](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/#select-scopes).

## Saving Tags

Enable `tag.read` and optional `tag.write` on the registered client. Keep `readScopes` read-only. Account or zone permissions can still limit which resources you can edit.

## Tunnel Access

Local actions work while signed out. Register `argotunnel.read` for account discovery. Enable `argotunnel.write` as an optional scope for named tunnel changes, private routes, and [retrieving a connector token](https://developers.cloudflare.com/api/tunnels/token/methods/get/). DNS previews use `zone.read` and `dns.read`. Saving changes to DNS records also requires `dns.write`. Deleting a tunnel with no matching records requires no DNS write permission. Clear **Include DNS Changes** to leave all records untouched and skip the DNS lookup.

See [Tunnels](tunnels.md) for the distinction between account sessions and connector credentials.
