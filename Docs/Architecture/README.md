# Architecture Atlas

Run `bin/macflare architecture` to refresh this page and generate local tables in `.build/architecture/`.
Run `bin/macflare architecture --check` to regenerate and validate the tables without editing this page.
CI checks that this page is current and the tables stay out of Git.

- `declarations.tsv` lists Swift declarations with their source files and line numbers.
- `calls.tsv` lists possible calls by name. Verify overloads, closures, and dynamic dispatch in the source.
- `view-coverage.tsv` reports whether each view’s file contains a `#Preview` marker. A marker may belong to another view.
- `endpoints.tsv` maps literal `ProductSource` paths to declared read permissions. Check live permission handling in the client.

~~~mermaid
flowchart LR
  Host --> MacflareKit
  MacflareKit --> View
  View --> Controller
  Controller --> Model
  Model --> Network
  Model --> Security
~~~

## Accounts

- [AccountsView](../../Packages/MacflareKit/Sources/MacflareKit/View/Accounts/AccountsView.swift)

## App

- [RootView](../../Packages/MacflareKit/Sources/MacflareKit/View/App/RootView.swift)
- [macflareApp](../../macflare/macflareApp.swift)

## Authentication

- [CloudflareAuthManager](../../Packages/MacflareKit/Sources/MacflareKit/Controller/Authentication/CloudflareAuthManager.swift)
- [AuthState](../../Packages/MacflareKit/Sources/MacflareKit/Model/Authentication/AuthState.swift)
- [AuthToken](../../Packages/MacflareKit/Sources/MacflareKit/Model/Authentication/AuthToken.swift)
- [CloudflareOAuthConfig](../../Packages/MacflareKit/Sources/MacflareKit/Model/Authentication/CloudflareOAuthConfig.swift)
- [OAuthWebSession](../../Packages/MacflareKit/Sources/MacflareKit/Model/Authentication/Network/OAuthWebSession.swift)
- [PKCE](../../Packages/MacflareKit/Sources/MacflareKit/Model/Authentication/PKCE.swift)
- [WelcomeView](../../Packages/MacflareKit/Sources/MacflareKit/View/Authentication/WelcomeView.swift)

## CommunityScene.swift

- [CommunityScene](../../Packages/MacflareKit/Sources/MacflareKit/Shared/CommunityScene.swift)

## Components

- [InspectorHeader](../../Packages/MacflareKit/Sources/MacflareKit/View/Components/Inspectors/InspectorHeader.swift)

## Demo

- [DemoConnections](../../Packages/MacflareKit/Sources/MacflareKit/Model/Demo/DemoConnections.swift)
- [DemoEnvironment](../../Packages/MacflareKit/Sources/MacflareKit/Model/Demo/DemoEnvironment.swift)
- [DemoInspectorSelection](../../Packages/MacflareKit/Sources/MacflareKit/View/Demo/DemoInspectorSelection.swift)
- [DemoWorkspace](../../Packages/MacflareKit/Sources/MacflareKit/View/Demo/DemoWorkspace.swift)

## Diagnostics

- [DiagnosticsCatalog](../../Packages/MacflareKit/Sources/MacflareKit/View/Diagnostics/DiagnosticsCatalog.swift)
- [DiagnosticsCenter](../../Packages/MacflareKit/Sources/MacflareKit/View/Diagnostics/DiagnosticsCenter.swift)
- [MacflareTools](../../Packages/MacflareKit/Sources/MacflareKit/View/Diagnostics/MacflareTools.swift)
- [ResourceReplay](../../Packages/MacflareKit/Sources/MacflareKit/View/Diagnostics/ResourceReplay.swift)

## MacflareRootView.swift

- [MacflareRootView](../../Packages/MacflareKit/Sources/MacflareKit/Shared/MacflareRootView.swift)

## Network

- [CloudflareAPIClient](../../Packages/MacflareKit/Sources/MacflareKit/Model/Network/CloudflareAPIClient.swift)
- [RequestHistory](../../Packages/MacflareKit/Sources/MacflareKit/Model/Network/RequestHistory.swift)

## ResourceMap

- [ResourceMapController](../../Packages/MacflareKit/Sources/MacflareKit/Controller/ResourceMap/ResourceMapController.swift)
- [MapBindings](../../Packages/MacflareKit/Sources/MacflareKit/Model/ResourceMap/Network/MapBindings.swift)
- [ResourceMap](../../Packages/MacflareKit/Sources/MacflareKit/Model/ResourceMap/ResourceMap.swift)
- [ResourceMapPreview](../../Packages/MacflareKit/Sources/MacflareKit/Previews/ResourceMap/ResourceMapPreview.swift)
- [ConnectionDiagram](../../Packages/MacflareKit/Sources/MacflareKit/View/ResourceMap/ConnectionDiagram.swift)
- [DiagramLayout](../../Packages/MacflareKit/Sources/MacflareKit/View/ResourceMap/DiagramLayout.swift)
- [DiagramWires](../../Packages/MacflareKit/Sources/MacflareKit/View/ResourceMap/DiagramWires.swift)
- [ResourceMapView](../../Packages/MacflareKit/Sources/MacflareKit/View/ResourceMap/ResourceMapView.swift)

## Resources

- [ResourceStore](../../Packages/MacflareKit/Sources/MacflareKit/Controller/Resources/ResourceStore.swift)
- [Item](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Item.swift)
- [LocalResourceChanges](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/LocalResourceChanges.swift)
- [InventoryPermissions](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Network/InventoryPermissions.swift)
- [ProductCatalog](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Network/ProductCatalog.swift)
- [ResourceInventory](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Network/ResourceInventory.swift)
- [TagWriter](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Network/TagWriter.swift)
- [Resource](../../Packages/MacflareKit/Sources/MacflareKit/Model/Resources/Resource.swift)
- [ResourceFixture](../../Packages/MacflareKit/Sources/MacflareKit/Previews/Resources/ResourceFixture.swift)
- [ResourceBulkActions](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/ResourceBulkActions.swift)
- [ResourceHeader](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/ResourceHeader.swift)
- [ResourceList](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/ResourceList.swift)
- [ResourceToolbar](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/ResourceToolbar.swift)
- [ResourceWorkspace](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/ResourceWorkspace.swift)
- [SidebarTags](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/SidebarTags.swift)
- [TablePreferences](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/TablePreferences.swift)
- [TagEditor](../../Packages/MacflareKit/Sources/MacflareKit/View/Resources/TagEditor.swift)

## Security

- [KeychainStore](../../Packages/MacflareKit/Sources/MacflareKit/Model/Security/KeychainStore.swift)
- [SessionStorageMonitor](../../Packages/MacflareKit/Sources/MacflareKit/Model/Security/SessionStorageMonitor.swift)

## Support

- [DebugSettings](../../Packages/MacflareKit/Sources/MacflareKit/Previews/Support/DebugSettings.swift)

## TunnelLogin.swift

- [TunnelLogin](../../Packages/MacflareKit/Sources/MacflareKit/Shared/TunnelLogin.swift)

## Tunnels

- [TunnelSheetController](../../Packages/MacflareKit/Sources/MacflareKit/Controller/Tunnels/TunnelSheetController.swift)
- [TunnelsController](../../Packages/MacflareKit/Sources/MacflareKit/Controller/Tunnels/TunnelsController.swift)
- [ConnectorRunner](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/ConnectorRunner.swift)
- [ConnectorSetup](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/ConnectorSetup.swift)
- [LocalTunnels](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/LocalTunnels.swift)
- [ConnectorDiscovery](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/Network/ConnectorDiscovery.swift)
- [TunnelAPI](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/Network/TunnelAPI.swift)
- [TunnelDocument](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/TunnelDocument.swift)
- [TunnelYAML](../../Packages/MacflareKit/Sources/MacflareKit/Model/Tunnels/TunnelYAML.swift)
- [TunnelFixture](../../Packages/MacflareKit/Sources/MacflareKit/Previews/Tunnels/TunnelFixture.swift)
- [BootExport](../../Packages/MacflareKit/Sources/MacflareKit/View/Tunnels/BootExport.swift)
- [TunnelEditor](../../Packages/MacflareKit/Sources/MacflareKit/View/Tunnels/TunnelEditor.swift)
- [TunnelSheet](../../Packages/MacflareKit/Sources/MacflareKit/View/Tunnels/TunnelSheet.swift)
- [TunnelsView](../../Packages/MacflareKit/Sources/MacflareKit/View/Tunnels/TunnelsView.swift)
