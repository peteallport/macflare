//
//  InventoryPermissions.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import Foundation

/// A suggested read for each listing, not an authorization decision. Cloudflare
/// also accepts alternative roles, and some plans restrict individual products.
enum InventoryPermissions {
    static let reads: [(scope: String, types: [String])] = [
        ("tag.read", ["tags"]),
        ("zone.read", ["page_rule", "zone"]),
        ("dns.read", ["dns_record"]),
        ("workers-scripts.metadata_read", ["dispatch_namespace", "worker_domain", "workflow", "worker_deployment", "worker_version", "namespace_worker", "worker", "durable_object_namespace"]),
        ("d1.read", ["d1_database"]),
        ("access-app.read", ["access_bookmark", "access_application"]),
        ("access-service-token.read", ["access_service_token"]),
        ("workers-kv-storage.read", ["kv_namespace"]),
        ("workers-r2.read", ["r2_bucket"]),
        ("workers-routes.read", ["worker_route"]),
        ("queues.read", ["queue"]),
        ("page.read", ["pages_project"]),
        ("vectorize.read", ["vectorize_index"]),
        ("images.read", ["image"]),
        ("stream.read", ["stream_live_input", "stream_video", "stream_watermark"]),
        ("argotunnel.read", ["cloudflared_tunnel"]),
        ("load-balancers.read", ["load_balancer"]),
        ("zone-settings.read", ["spectrum_application"]),
        ("account-rulesets.read", ["account_ruleset", "zone_ruleset"]),
        ("access-group.read", ["access_group"]),
        ("access-policy.read", ["access_policy", "access_application_policy"]),
        ("access-idp.read", ["identity_provider"]),
        ("query-cache.read", ["hyperdrive_config"]),
        ("aig.read", ["ai_gateway", "ai_gateway_provider"]),
        ("ai-search.read", ["ai_search_namespace", "ai_search_instance"]),
        ("notifications.read", ["alerting_policy", "alerting_webhook", "notification_silence"]),
        ("cws.read", ["cws_deployment", "cws_policy", "cws_policy_set", "cws_workload"]),
        ("teams.read", ["device", "gateway_list", "gateway_rule", "infrastructure_target", "app_library_application", "gateway_location", "gateway_certificate", "gateway_proxy_endpoint", "gateway_pac_file", "device_profile", "gateway_dns_destination", "device_network"]),
        ("load-balancing-monitors-and-pools.read", ["load_balancer_monitor", "load_balancer_pool", "monitor_group"]),
        ("resource-sharing.read", ["resource_share"]),
        ("pipelines.read", ["pipeline", "pipeline_stream", "pipeline_sink"]),
        ("containers.read", ["container_application"]),
        ("registrar-domains.read", ["registered_domain"]),
        ("secrets-store.read", ["secrets_store"]),
        ("account-rule-lists.read", ["rules_list"]),
        ("account-ssl-and-certificates.read", ["mtls_certificate"]),
        ("email-routing-address.read", ["email_destination"]),
        ("account-waiting-rooms.read", ["waiting_room"]),
        ("mcp-portals.read", ["mcp_server", "mcp_portal"]),
        ("access-custom-page.read", ["access_custom_page"]),
        ("access-certificate.read", ["access_certificate"]),
        ("address-maps.read", ["address_map"]),
        ("ip-prefix.read", ["address_prefix"]),
        ("dns-firewall.read", ["dns_firewall"]),
        ("dns-view.read", ["dns_view"]),
        ("artifacts.read", ["artifact_namespace"]),
        ("load-balancers-account.read", ["account_load_balancer"]),
        ("connectivity-directory.read", ["connectivity_service"]),
        ("magic-wan.read", ["magic_site", "magic_gre_tunnel", "magic_ipsec_tunnel", "magic_route"]),
        ("access-tag.read", ["access_tag"]),
        ("access-device-posture.read", ["device_posture"]),
        ("account-firewall-access-rules.read", ["account_firewall_rule"]),
        ("r2-catalog.read", ["r2_catalog"]),
        ("api-gateway.read", ["api_gateway_operation"]),
        ("ssl-and-certificates.read", ["custom_certificate", "custom_hostname", "managed_client_certificate", "certificate_pack"]),
        ("healthcheck.read", ["healthcheck"]),
        ("email-routing-rule.read", ["email_routing_rule"]),
        ("account-settings.read", ["turnstile_widget", "nameserver_set", "user_group", "resource_group"]),
    ]

    private static let suggestions = Dictionary(uniqueKeysWithValues: reads.flatMap { read in
        read.types.map { (Resource.title($0), read.scope) }
    })

    static func suggestedScope(for issue: String) -> String? {
        guard let suffix = issue.range(of: ": access denied") else { return nil }
        return suggestions[String(issue[..<suffix.lowerBound])]
    }
}

enum CoverageSection: String, CaseIterable {
    case missing = "Missing Read Permissions"
    case restricted = "Access Denied"
    case readOnly = "No Read-Only Access"
    case unavailable = "Product Limits"
    case incomplete = "Incomplete Listings"

    static func classify(_ issue: String, requested: Set<String>, granted: Set<String>?) -> Self {
        if issue.contains(": unavailable on this plan") || issue.contains(": feature not enabled") {
            return .unavailable
        }
        guard issue.contains(": access denied") else { return .incomplete }
        if ["agent_memory_namespace", "logpush_job"].contains(where: { issue.hasPrefix(Resource.title($0) + ":") }) {
            return .readOnly
        }
        if let scope = InventoryPermissions.suggestedScope(for: issue),
           let granted, requested.contains(scope), !granted.contains(scope) {
            return .missing
        }
        return .restricted
    }
}
