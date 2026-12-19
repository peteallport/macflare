# Tunnels

## Local discovery

Macflare reads its own configuration directory, selected folders, and accessible standard cloudflared folders. Choose the folder containing the YAML file with **Grant Access**. In the folder picker, press Shift-Command-period to show hidden folders. Macflare retains a local security-scoped bookmark. It does not request Full Disk Access at launch. No tested operation has established a need for Full Disk Access.

For a locally managed tunnel, keep the credential JSON alongside the YAML or grant access to its folder too. Relative credential paths start in the configuration folder. If the path is omitted, Macflare looks for `<tunnel-uuid>.json` there. When you start the connector, Macflare checks the credential and passes the configuration through an open file descriptor. The original files stay in place. This grant does not give the connector general access to external paths such as custom CA pools.

The app checks cloudflared diagnostics on loopback ports 20241 through 20245, ports assigned to its own connectors, and any port you specify while the workspace is open. Missing diagnostics do not prove a process has stopped. A connector launched outside Macflare has no verified local stop handle. Use its original service manager or Terminal session to stop it.

## Named tunnels

Choose **New Tunnel → Named Tunnel** and choose where to keep its configuration. Creating a named tunnel registers it in the selected Cloudflare account. Starting a connector is a separate action. For an existing remotely managed tunnel, choose **New Tunnel → Connect With Token** even when signed out. Review the tunnel ID before starting. Only use a token from a trusted source. The tunnel owner controls which local services become reachable. The preview checks the token format locally. Authentication happens when the connector runs.

Remotely managed connector tokens use the app’s non-synchronizing Data Protection Keychain in provisioned builds and memory in ad hoc builds. Locally managed tunnels use cloudflared’s credential JSON alongside the YAML in the app’s private support directory. Protect these files as secrets. Removing a configuration does not delete external credentials or shared files.

The settings form and raw editor share a draft. Native YAML edits regenerate formatting and can drop comments. Review the complete output before saving. The local parser supports block mappings, sequences, and JSON flow values. Unsupported syntax such as anchors, multiline scalars, and embedded token configurations can cause partial coverage. Local ingress validation uses the packaged helper. Restart a running connector to apply local configuration edits.

The editor compares the original, edited, and latest configuration. It preserves independent changes and asks you to resolve overlaps before writing. Cloudflare replaces remote configuration as a whole. A concurrent edit between the final read and the write remains possible.

Public routes can include matching DNS changes in the preview. Local DNS management needs a signed-in account matching an adjacent UUID credential file. Only accessible zones can be checked. If a DNS write fails after saving the tunnel, review the remaining changes and use **Retry DNS**. Existing records pointing elsewhere are left alone. Private routes are scoped to the selected tunnel and virtual network. A saved route does not verify DNS resolution or client network policy.

## Quick Tunnels

Use a loopback HTTP or HTTPS origin. Choose public access, individual email addresses, or domains. The latter two require email verification. To change access, stop the tunnel and create another one. Each session gets a new URL. [Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/) are intended for development.

## Startup and removal

- **Manual** launches a background process. Reopen Macflare to stop a process it can still identify. The manual mode does not register a login item.
- **Start at Login** registers the bundled agent with macOS. Approve the login item in System Settings if requested. Remote connectors need a saved credential.
- **Start at Boot** exports a launch daemon for administrator installation. It requires a standalone cloudflared executable and a UUID configuration or a matching, owner-only token file. Select Manual and stop the local connector first. Review the generated service and installation instructions. The service runs as your user. Files must be accessible before login. Macflare does not automatically elevate privileges, install this daemon, or report that an export is a running service. Unload the daemon and disable its registration before removing its files.

**Stop on This Mac** leaves configuration intact. **Remove From This Mac** moves the selected configuration to Trash and removes its app-managed login entry and saved token. **Delete From Cloudflare** affects all machines. Stop active connectors first and review the routes and optional DNS changes. Type the exact tunnel name to proceed.

## Verification boundaries

A signed local build and offline fixtures can check parsing, authorization requests, and helper packaging. Live OAuth grants, end-to-end traffic, system login and boot, and store acceptance need separate verification. If store restrictions prevent the planned controls, support a separate signed direct download alongside the store build.
