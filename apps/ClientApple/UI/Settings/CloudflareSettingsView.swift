import SwiftUI
import TransportCore

private let palette = KitPalette.standard

enum CloudflareCredentialState: Equatable, Sendable {
    case serviceToken
    case browserSignIn
    case none
    case quickTunnel

    var label: String {
        switch self {
        case .serviceToken:
            "Service Token"
        case .browserSignIn:
            "Browser Sign-In"
        case .none:
            "No Access Credentials"
        case .quickTunnel:
            "Quick Tunnel"
        }
    }
}

struct CloudflarePairedTunnelRow: Equatable, Identifiable, Sendable {
    let id: String
    let host: PairedHostRecord
    let route: TransportRoute
    let hostname: String
    let isQuickTunnel: Bool
    let credentialState: CloudflareCredentialState
}

struct CloudflareSettingsSummary: Equatable, Sendable {
    static let footerDisclaimer = "Vetro is not made by Cloudflare."

    let statusWord: String
    let title: String
    let subtitle: String
    let rows: [CloudflarePairedTunnelRow]
    let requiresPersonal: Bool

    static func rowStatusWord(hosts: [PairedHostRecord], isCloudflareUnlocked: Bool) -> String {
        guard isCloudflareUnlocked else {
            return "Personal"
        }
        let matchingHosts = hosts.filter { host in
            host.parsedRoutes.contains { route in
                switch route {
                case .cloudflareNamedTunnel, .cloudflareQuickTunnel: true
                case .localNetwork, .tailnet: false
                }
            }
        }
        switch matchingHosts.count {
        case 0:
            return "Off"
        case 1:
            return "1 Mac"
        default:
            return "\(matchingHosts.count) Macs"
        }
    }

    static func build(
        hosts: [PairedHostRecord],
        isCloudflareUnlocked: Bool,
        credentialsByHostname: [String: StoredCloudflareCredential]
    ) -> CloudflareSettingsSummary {
        let rows = buildRows(hosts: hosts, credentialsByHostname: credentialsByHostname)
        let word = rowStatusWord(hosts: hosts, isCloudflareUnlocked: isCloudflareUnlocked)
        if !isCloudflareUnlocked {
            return CloudflareSettingsSummary(
                statusWord: word,
                title: "Cloudflare Tunnel requires Vetro Personal",
                subtitle: "Upgrade to connect over your Cloudflare domain and manage Access credentials.",
                rows: rows,
                requiresPersonal: true
            )
        }
        if rows.isEmpty {
            return CloudflareSettingsSummary(
                statusWord: word,
                title: "No Cloudflare Tunnels",
                subtitle: "Set up Cloudflare Tunnel in Vetro for Mac, then scan its pairing code from this device.",
                rows: [],
                requiresPersonal: false
            )
        }
        return CloudflareSettingsSummary(
            statusWord: word,
            title: "Cloudflare Tunnel Ready",
            subtitle: "Manage Cloudflare Access credentials and run Connection Check for your paired Macs.",
            rows: rows,
            requiresPersonal: false
        )
    }

    private static func buildRows(
        hosts: [PairedHostRecord],
        credentialsByHostname: [String: StoredCloudflareCredential]
    ) -> [CloudflarePairedTunnelRow] {
        var rows: [CloudflarePairedTunnelRow] = []
        for host in hosts {
            for route in host.parsedRoutes {
                switch route {
                case let .cloudflareNamedTunnel(hostname):
                    let normalized = hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let state: CloudflareCredentialState = switch credentialsByHostname[normalized] {
                    case .serviceToken:
                        .serviceToken
                    case .accessJWT:
                        .browserSignIn
                    case nil:
                        .none
                    }
                    rows.append(CloudflarePairedTunnelRow(
                        id: "\(host.publicKeyHex)-\(route.canonicalString)",
                        host: host,
                        route: route,
                        hostname: hostname,
                        isQuickTunnel: false,
                        credentialState: state
                    ))
                case let .cloudflareQuickTunnel(hostname):
                    rows.append(CloudflarePairedTunnelRow(
                        id: "\(host.publicKeyHex)-\(route.canonicalString)",
                        host: host,
                        route: route,
                        hostname: hostname,
                        isQuickTunnel: true,
                        credentialState: .quickTunnel
                    ))
                case .localNetwork, .tailnet:
                    break
                }
            }
        }
        return rows
    }
}

struct CloudflareSettingsView: View {
    let store: WorkspaceStore
    let onOpenCloudflareAuth: (String) -> Void
    let onOpenConnectionCheck: (PairedHostRecord) -> Void
    let onOpenPairing: () -> Void
    let onUpgrade: (UpgradePromptReason) -> Void

    @State private var credentialsByHostname: [String: StoredCloudflareCredential] = [:]

    private var summary: CloudflareSettingsSummary {
        CloudflareSettingsSummary.build(
            hosts: store.pairedHosts,
            isCloudflareUnlocked: store.entitlementSnapshot.hasUnlimitedHosts,
            credentialsByHostname: credentialsByHostname
        )
    }

    var body: some View {
        KitScrollPage {
            statusCard
            if !summary.rows.isEmpty {
                pairedTunnelsSection
            } else if !summary.requiresPersonal {
                KitCard {
                    KitActionRow(title: "Pair a Mac") {
                        onOpenPairing()
                    }
                }
            }
            KitFooter(text: CloudflareSettingsSummary.footerDisclaimer)
        }
        .background(palette.canvas.color.ignoresSafeArea())
        .task(id: store.pairedHosts.map(\.endpoints)) {
            await loadCredentials()
        }
    }

    private var statusCard: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: "cloud.fill",
                    tint: summary.requiresPersonal ? .orange : (summary.rows.isEmpty ? .gray : .green)
                ),
                title: summary.title,
                subtitle: summary.subtitle
            )
            if summary.requiresPersonal {
                KitActionRow(title: "Upgrade to Vetro Personal") {
                    onUpgrade(.cloudflareTunnel)
                }
            }
        }
    }

    private var pairedTunnelsSection: some View {
        ForEach(Array(summary.rows.enumerated()), id: \.element.id) { index, row in
            KitSection(header: index == 0 ? "Paired Macs" : nil) {
                tunnelRow(row)
            }
        }
    }

    @ViewBuilder
    private func tunnelRow(_ row: CloudflarePairedTunnelRow) -> some View {
        KitRow(
            glyph: KitRowGlyph(
                systemImage: row.isQuickTunnel ? "bolt.horizontal.circle.fill" : "desktopcomputer",
                tint: row.isQuickTunnel ? .orange : .blue
            ),
            title: row.host.hostName,
            subtitle: row.route.canonicalString
        ) {
            Text(row.credentialState.label)
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary.color)
        }
        if !summary.requiresPersonal {
            if !row.isQuickTunnel {
                KitActionRow(title: "Configure Cloudflare Access") {
                    onOpenCloudflareAuth(row.hostname)
                }
            }
            KitActionRow(title: "Run Connection Check") {
                onOpenConnectionCheck(row.host)
            }
        }
    }

    private func loadCredentials() async {
        var loaded: [String: StoredCloudflareCredential] = [:]
        for host in store.pairedHosts {
            for route in host.parsedRoutes {
                if case let .cloudflareNamedTunnel(hostname) = route {
                    let key = hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if let cred = await store.storedCloudflareCredential(forHostname: key) {
                        loaded[key] = cred
                    }
                }
            }
        }
        credentialsByHostname = loaded
    }
}
