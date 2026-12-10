import SwiftUI
import TransportCore

private let palette = KitPalette.standard

enum CloudflareCredentialState: Equatable, Sendable {
    case serviceToken
    case browserSignIn
    case none
    case quickTunnel

    var localizedLabel: LocalizedStringResource {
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

    var label: String {
        String(localized: localizedLabel)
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
    static let localizedFooterDisclaimer: LocalizedStringResource = "Vetro is not made by Cloudflare."
    static var footerDisclaimer: String {
        String(localized: localizedFooterDisclaimer)
    }

    let localizedStatusWord: LocalizedStringResource
    let localizedTitle: LocalizedStringResource
    let localizedSubtitle: LocalizedStringResource
    let rows: [CloudflarePairedTunnelRow]
    let requiresPersonal: Bool

    var statusWord: String {
        String(localized: localizedStatusWord)
    }

    var title: String {
        String(localized: localizedTitle)
    }

    var subtitle: String {
        String(localized: localizedSubtitle)
    }

    static func localizedRowStatusWord(
        hosts: [PairedHostRecord],
        isCloudflareUnlocked: Bool
    ) -> LocalizedStringResource {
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
        if matchingHosts.isEmpty {
            return "Off"
        }
        return "\(matchingHosts.count) Macs"
    }

    static func rowStatusWord(hosts: [PairedHostRecord], isCloudflareUnlocked: Bool) -> String {
        String(localized: localizedRowStatusWord(hosts: hosts, isCloudflareUnlocked: isCloudflareUnlocked))
    }

    static func build(
        hosts: [PairedHostRecord],
        isCloudflareUnlocked: Bool,
        credentialsByHostname: [String: StoredCloudflareCredential]
    ) -> CloudflareSettingsSummary {
        let rows = buildRows(hosts: hosts, credentialsByHostname: credentialsByHostname)
        let word = localizedRowStatusWord(hosts: hosts, isCloudflareUnlocked: isCloudflareUnlocked)
        if !isCloudflareUnlocked {
            return CloudflareSettingsSummary(
                localizedStatusWord: word,
                localizedTitle: "Cloudflare Tunnel requires Vetro Personal",
                localizedSubtitle: "Upgrade to connect over your Cloudflare domain and manage Access credentials.",
                rows: rows,
                requiresPersonal: true
            )
        }
        if rows.isEmpty {
            return CloudflareSettingsSummary(
                localizedStatusWord: word,
                localizedTitle: "No Cloudflare Tunnels",
                localizedSubtitle: """
                Set up Cloudflare Tunnel in Vetro for Mac, \
                then scan its pairing code from this device.
                """,
                rows: [],
                requiresPersonal: false
            )
        }
        return CloudflareSettingsSummary(
            localizedStatusWord: word,
            localizedTitle: "Cloudflare Tunnel Ready",
            localizedSubtitle: "Manage Cloudflare Access credentials and run Connection Check for your paired Macs.",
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
            KitFooter(text: CloudflareSettingsSummary.localizedFooterDisclaimer)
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
                title: summary.localizedTitle,
                subtitle: summary.localizedSubtitle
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
            verbatimTitle: row.host.hostName,
            verbatimSubtitle: row.route.canonicalString
        ) {
            Text(row.credentialState.localizedLabel)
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
