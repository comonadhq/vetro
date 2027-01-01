import CoreGraphics
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@Suite("The Page of a Mac Says One Thing")
@MainActor
struct MacPageStateTests {
    @Test("A way works only after an answer, also with a ready Tailscale [control:mac-reach-state]", arguments: [
        MacState.known(.awake, battery: nil), .known(.asleep, battery: nil), .checking, .missed(.needsSignIn),
        .missed(.outOfReach), .missed(.noAnswer), .missed(.noAnswerHere), .missed(.awayFromItsWiFi),
        .missed(.noNetwork)
    ])
    func wayWorksOnlyAfterAnAnswer(state: MacState) throws {
        let tailscale = try TransportRoute.parse("ts://studio.tail1a2b3.ts.net")
        func ways(status: RouteDiagnosticStatus?, check: WaysCheck) -> MacWays {
            MacWays(MacWaysFacts(
                hostName: "Studio Mac",
                addresses: [WayAddress(route: tailscale, status: status)],
                reach: .ready,
                state: state,
                check: check
            ))
        }
        for silent in [ways(status: nil, check: .notYet), ways(status: .unreachable(.timedOut), check: .ended)] {
            #expect(silent.rows.allSatisfy { $0.state != .works })
            #expect(silent.outlook.state != .works)
            let texts = silent.rows.compactMap(\.word) + silent.rows.map(\.line) + [silent.outlook.sentence]
            #expect(!texts.contains { String(localized: $0).contains("Ready") })
        }
        #expect(ways(status: .reachable(latencyMs: 8), check: .ended).outlook == .opens(.tailscale))
    }

    @Test("The dot stands on the first line of the state [control:mac-state-dot]", arguments: [
        (DynamicTypeSize.large, CGFloat(120)),
        (.accessibility5, 260)
    ])
    func dotStandsOnTheFirstLine(textSize: DynamicTypeSize, narrowWidth: CGFloat) throws {
        let oneLine = try StatePicture(of: .missed(.outOfReach), textSize: textSize, width: 2000)
        let severalLines = try StatePicture(of: .missed(.outOfReach), textSize: textSize, width: narrowWidth)
        #expect(severalLines.height * 2 > oneLine.height * 3)
        #expect(severalLines.dotMiddle == oneLine.dotMiddle)
        let lineHeight = CGFloat(oneLine.height)
        #expect(abs(oneLine.dotMiddle - lineHeight / 2) < lineHeight * 0.12)
    }

    @Test("Each request keeps the wait for the network, and one try starts when it returns [control:mac-connect-waits]")
    func requestKeepsTheWait() async throws {
        for path in Request.allCases {
            for hasNetwork in [false, true] {
                let phone = try await SessionPhone.start(reconnects: true)
                let store = phone.store
                store.markSurfaceLaunchHydratedAndDrainIfReady()
                store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
                if !hasNetwork {
                    store.beginAutomaticFailover(for: phone.studio)
                }
                #expect(store.isWaitingForNetwork(of: phone.studio) == !hasNetwork)
                #expect(!store.isWaitingForNetwork(of: phone.laptop))
                store.firstScreen.chosenMac = phone.laptop.publicKeyHex
                phone.shelf.holdNext()

                try await path.send(on: phone)
                try await phone.wait("the page of the Mac, \(path)") { store.shownMac?.hostName == "Studio Mac" }
                if !hasNetwork {
                    #expect(store.failoverStatus == .waitingForNetwork(hostName: "Studio Mac"), "\(path)")
                    #expect(store.pendingConnectAttempt == nil, "\(path)")
                    #expect(store.notices(onPageOf: store.shownMac) == [.reconnection], "\(path)")
                    #expect(phone.shelf.last == nil, "\(path)")
                    await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
                }
                try await phone.wait("the try, \(path)") { await phone.shelf.last?.hasVisitorAtGate == true }
                #expect(phone.shelf.count == 1, "\(path)")
                await phone.stop()
            }
        }
    }

    @Test("During the wait, a request for another Mac connects to it [control:mac-connect-other]")
    func otherMacConnects() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
        store.beginAutomaticFailover(for: phone.studio)
        phone.shelf.holdNext()
        store.openMac(phone.laptop)
        try await phone.wait("the other Mac") {
            store.pendingConnectAttempt?.hostPublicKeyHex == phone.laptop.publicKeyHex
        }
        #expect(!store.failoverStatus.isWaitingForNetwork)
        await phone.stop()
    }

    @Test("An unfinished file and the way back to a Mac show on the page of each Mac [control:ipad-any-page]")
    func noticesOfThisDeviceShowOnEachPage() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.productivity.fileTransferProgress = .failed(fileName: "report.pdf", failure: .disconnected)
        store.productivity.returnMac = phone.laptop
        for mac in [nil, phone.studio, phone.laptop] {
            #expect(store.notices(onPageOf: mac) == [.unfinishedFile, .returnToMac])
        }
        let page = VStack { FirstScreenNotices(store: store, mac: phone.studio) }
        let words = try await recognizeRenderedLines(in: page, style: .light).map(\.text).joined(separator: " ")
        for text in ["report.pdf", "Dismiss", "Back to MacBook Pro"] {
            #expect(words.contains(text), "\(text) in \(words)")
        }
    }
}

private enum Request: CaseIterable {
    case connect, window, widget, control, siri, link, group, route

    @MainActor
    func send(on phone: SessionPhone) async throws {
        let store = phone.store
        let studio = WidgetLaunchTarget
            .host(WidgetHostSnapshot.stableHostID(forPublicKeyHex: phone.studio.publicKeyHex))
        switch self {
        case .connect:
            store.openMac(phone.studio)
        case .window:
            try store.openMac(
                phone.studio,
                at: .window(RecentWindow(phone.window(501, "Notes", app: "Notes", revision: 1)))
            )
        case .widget:
            _ = store.submitSurfaceLaunchNonBlocking(target: studio, source: .widgetURL)
        case .control:
            _ = store.submitSurfaceLaunchNonBlocking(target: studio, source: .controlCenter)
        case .siri:
            _ = store.submitSurfaceLaunchNonBlocking(target: studio, source: .appIntent)
        case .link:
            Task { await store.handleOpenedURL(WidgetLaunchRoute.url(for: studio)) }
        case .group:
            let group = try #require(await store.createDeviceGroup(named: "Work"))
            await store.assignHost(phone.studio, toGroupID: group.id)
            let target = try WidgetLaunchTarget.group(#require(UUID(uuidString: group.id)))
            _ = store.submitSurfaceLaunchNonBlocking(target: target, source: .widgetURL)
        case .route:
            Task { try? await store.connect(to: phone.studio, preferredRoute: phone.studio.parsedRoutes.first) }
        }
    }
}

private struct StatePicture {
    let height: Int
    let dotMiddle: CGFloat

    @MainActor
    init(of state: MacState, textSize: DynamicTypeSize, width: CGFloat) throws {
        let line = MacStateLine(state: state, isNetworkCardShown: false)
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.white)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, textSize)
        let image = try #require(ImageRenderer(content: line).cgImage)
        height = image.height
        let dotWidth = 6
        var pixels = [UInt8](repeating: 255, count: dotWidth * image.height)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(
                data: bytes.baseAddress,
                width: dotWidth,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: dotWidth,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let rows = (0 ..< image.height).filter { row in
            pixels[row * dotWidth ..< (row + 1) * dotWidth].contains { $0 < 200 }
        }
        let first = try #require(rows.first)
        let last = try #require(rows.last)
        dotMiddle = CGFloat(first + last) / 2
    }
}
