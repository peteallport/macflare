# Cloudflare sign-in

Use a [Cloudflare OAuth client](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/) configured for the authorization code flow with PKCE, refresh tokens, and the loopback callback `http://127.0.0.1:8976/oauth/callback`. Select Account Settings Read.

Set `CLOUDFLARE_CLIENT_ID` in a private, unshared Xcode scheme under **Run → Arguments → Environment Variables**. Keep the value out of source files, shared schemes, build settings, and app bundles. The app reads it at launch. Without it, sign-in is unavailable and Macflare skips session restoration.

Launching from the Dock does not apply an Xcode scheme’s environment. For live verification, launch with the private environment configured.

## Session Storage

Use a distinct bundle ID for each independently signed app. Macflare uses the signed application identifier as its private Data Protection Keychain group. Each OAuth registration has its own item, accessible only while this Mac is unlocked. Sign-out removes only the current item.

Ad hoc builds and builds without a matching application identifier keep tokens in memory until you quit. Earlier Keychain entries are left untouched. Sign in again after switching identities or upgrading from the previous storage format.

## Resource Read Scopes

Set `CLOUDFLARE_RESOURCE_SCOPES` in the same launch environment to request a space-separated list of read scopes approved for your registration. The [allowlist](../macflare/Services/OAuth/CloudflareOAuthConfig.swift) includes the following core examples. Confirm each identifier in your own client before including it. The catalog can show partial coverage when the required read is unavailable.

| Scope | Coverage |
| --- | --- |
| `tag.read` | Resource tags |
| `zone.read` | Domains |
| `dns.read` | DNS records |
| `workers-scripts.read` | Workers and Durable Object namespaces |
| `d1.read` | D1 databases |
| `access-app.read` | Access applications |
| `access-service-token.read` | Access service token metadata |

Sign out and back in after changing permissions. Macflare ignores unsupported scopes and reports unavailable sources in the workspace.

## Verification

Use the [offline fixture](../CONTRIBUTING.md) to inspect the workspace without an account. To check a live session, sign in, verify the expected accounts and authorized resources, then sign out. On a provisioned build, also quit and reopen the app before signing out to check restoration. An ad hoc build should reopen signed out. Keep account data and authorization details out of test reports.
