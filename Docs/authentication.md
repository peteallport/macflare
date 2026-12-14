# Cloudflare sign-in

Use a [Cloudflare OAuth client](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/) configured for the authorization code flow with PKCE, refresh tokens, and the loopback callback `http://127.0.0.1:8976/oauth/callback`. Select Account Settings Read.

Set `CLOUDFLARE_CLIENT_ID` in a private, unshared Xcode scheme under **Run → Arguments → Environment Variables**. Keep the value out of source files, shared schemes, build settings, and app bundles. The app reads it at launch. Without it, sign-in is unavailable and Macflare skips session restoration.

## Resource Read Scopes

Set `CLOUDFLARE_RESOURCE_SCOPES` in the same launch environment to request a space-separated subset of the following scopes approved for your registration.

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

Use the [offline fixture](../CONTRIBUTING.md) to inspect the workspace without an account. To check a live session, sign in, verify the expected accounts and authorized resources, reopen the app to check restoration, then sign out. Keep account data and authorization details out of test reports.
