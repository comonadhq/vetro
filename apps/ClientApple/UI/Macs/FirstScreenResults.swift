import SwiftUI

struct FirstScreenResults: View {
    let store: WorkspaceStore
    let query: String
    let onOpen: (PairedHostRecord, MacTarget) -> Void
    let onOpenHome: (FunctionHit) -> Void

    var body: some View {
        let macs = store.orderedMacs(inGroupID: nil)
        let windows = macs.flatMap { mac in
            (store.recentWindows(of: mac)?.all ?? []).map { WindowHit(window: $0, mac: mac) }
        }
        let found = FirstScreenSearch(query: query, macs: macs, windows: windows, facts: store.functionFacts)
        if found.isEmpty {
            KitNoResults(query: query)
        }
        if !found.macs.isEmpty {
            KitSection(header: "Macs") {
                ForEach(found.macs) { host in
                    macRow(host)
                }
            }
        }
        if !found.windows.isEmpty {
            KitSection(header: "Windows") {
                ForEach(found.windows) { hit in
                    MacWindowRow(
                        window: hit.window,
                        artwork: store.artwork(for: hit.window, on: hit.mac),
                        placement: .search(hostName: hit.mac.hostName)
                    ) { onOpen(hit.mac, .window(hit.window)) }
                        .accessibilityIdentifier("lobby.window")
                }
            }
        }
        functionSection("Functions", found.functions.now)
        functionSection(
            "During a Session",
            found.functions.inSession,
            note: "Vetro opens the Mac first, and then the function."
        )
        KitCard { menusRow(macs) }
        functionSection("Not Available Now", found.functions.blocked)
    }

    @ViewBuilder
    private func macRow(_ host: PairedHostRecord) -> some View {
        if store.firstScreen.hasSidebar {
            KitRow(
                glyph: store.macGlyph(for: host),
                verbatimTitle: host.hostName,
                subtitle: store.line(of: host),
                action: { store.showMac(host) },
                trailing: {
                    if store.hasNoticeOnAnotherPage(host) {
                        MacNoticeMark()
                    }
                }
            )
            .accessibilityIdentifier("lobby.mac")
        } else {
            LobbyMacRow(
                host: host,
                icon: store.macGlyph(for: host),
                state: store.macState(of: host),
                isNetworkCardShown: store.failoverStatus.isWaitingForNetwork,
                activity: store.activity(of: host),
                canConnect: store.canConnect(to: host),
                onConnect: { onOpen(host, .desktop) },
                onSignIn: { store.openCloudflareSignIn(of: host) },
                onOpenDetails: { store.showMac(host) },
                guide: store.lobbyGuide(for: host)
            )
        }
    }

    @ViewBuilder
    private func functionSection(
        _ header: LocalizedStringResource,
        _ results: [FunctionResult],
        note: LocalizedStringResource? = nil
    ) -> some View {
        if !results.isEmpty {
            KitSection(header: header, note: note) {
                ForEach(results) { result in
                    FunctionResultRow(result: result, hint: note, open: onOpenHome)
                }
            }
        }
    }

    @ViewBuilder
    private func menusRow(_ macs: [PairedHostRecord]) -> some View {
        let title: LocalizedStringResource = "Search the Mac menus for “\(query)”"
        Group {
            if macs.count > 1 {
                Menu {
                    Section("Which Mac?") {
                        ForEach(macs) { mac in
                            Button { onOpen(mac, .menus(word: query)) } label: { Text(verbatim: mac.hostName) }
                        }
                    }
                } label: {
                    KitRow(glyph: VetroFunction.commands.glyph, title: title) { KitMenuChevron() }
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            } else if let mac = macs.first {
                KitRow(glyph: VetroFunction.commands.glyph, title: title) { onOpen(mac, .menus(word: query)) }
            }
        }
        .accessibilityIdentifier("lobby.menus")
    }
}
