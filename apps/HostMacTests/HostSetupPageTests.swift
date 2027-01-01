import Foundation
import Testing
@testable import VetroHost

@Suite("Host setup page")
struct HostSetupPageTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let page: HostSetupPage?
        let change: @Sendable (inout HostSetupFacts) -> Void

        var facts: HostSetupFacts {
            var facts = HostSetupFacts(screen: .works(.sample), control: .allowed)
            change(&facts)
            return facts
        }
    }

    private static let copy = HostAppMove.copy(
        to: URL(filePath: "/Applications/VetroHost.app", directoryHint: .isDirectory)
    )

    static let rows = [
        Row(testDescription: "finished, also with nothing allowed", page: nil) {
            $0 = HostSetupFacts(isOpen: false, place: .elsewhere(copy))
        },
        Row(testDescription: "outside Applications, before each permission", page: .move(copy)) {
            $0 = HostSetupFacts(place: .elsewhere(copy))
        },
        Row(testDescription: "a new Mac", page: .showScreen(.notChecked)) { $0 = HostSetupFacts() },
        Row(testDescription: "macOS asked", page: .showScreen(.switchOff(.asked))) { $0.screen = .switchOff(.asked) },
        Row(testDescription: "one restart left", page: .showScreen(.switchOff(.allowedAfterRestart))) {
            $0.screen = .switchOff(.allowedAfterRestart)
        },
        Row(testDescription: "the switch alone is not enough", page: .showScreen(.switchOn)) { $0.screen = .switchOn },
        Row(testDescription: "macOS refused the picture", page: .showScreen(.refused)) { $0.screen = .refused },
        Row(testDescription: "the screen is skipped", page: .allowControl(.notAsked)) {
            $0 = HostSetupFacts(skipped: [.screenRecording])
        },
        Row(testDescription: "the list is open", page: .allowControl(.asked)) { $0.control = .asked },
        Row(testDescription: "only some apps", page: .allowControl(.someApps)) { $0.control = .someApps },
        Row(testDescription: "both are skipped", page: .explainCode) {
            $0 = HostSetupFacts(skipped: [.screenRecording, .accessibility])
        },
        Row(testDescription: "ready for the code", page: .explainCode) { _ in },
        Row(testDescription: "a quit on the code page comes back to the code", page: .scan) { $0.isSharing = true },
        Row(testDescription: "paired with no Session", page: .homeAndAway) { $0.pairedDevices = 1 },
        Row(testDescription: "paired in a Session", page: .tryIt) {
            $0.pairedDevices = 1
            $0.hasSession = true
        },
        Row(testDescription: "practiced", page: .homeAndAway) {
            $0.pairedDevices = 1
            $0.hasSession = true
            $0.hasPracticed = true
        },
        Row(testDescription: "a choice on the last page keeps it when a Session opens", page: .homeAndAway) {
            $0.pairedDevices = 1
            $0.hasSession = true
            $0.hasActedOnWays = true
        },
        Row(testDescription: "a View-Only Session gets no practice", page: .homeAndAway) {
            $0.pairedDevices = 1
            $0.hasSession = true
            $0.isViewOnly = true
        },
        Row(testDescription: "a Session with no picture gets no practice", page: .homeAndAway) {
            $0.pairedDevices = 1
            $0.hasSession = true
            $0.screen = .switchOff(.asked)
            $0.skipped = [.screenRecording]
        },
        Row(testDescription: "nobody read the devices yet", page: .readingDevices) { $0.pairedDevices = nil },
        Row(testDescription: "nobody read the devices yet, and sharing is on", page: .readingDevices) {
            $0.pairedDevices = nil
            $0.isSharing = true
        },
        Row(testDescription: "a phone that only watches gets no practice", page: .homeAndAway) {
            $0.pairedDevices = 1
            $0.hasSession = true
            $0.control = .asked
            $0.skipped = [.accessibility]
        },
        Row(testDescription: "a removed permission after the pairing", page: .showScreen(.switchOff(.asked))) {
            $0.pairedDevices = 1
            $0.screen = .switchOff(.asked)
        }
    ]

    @Test("The facts select one page, and no page number is saved [control:host-setup-page]", arguments: rows)
    func factsSelectThePage(row: Row) {
        #expect(hostSetupPage(for: row.facts) == row.page)
    }

    @Test("Each set of facts gives at most one step that is now [control:host-setup-rail]")
    func atMostOneStepIsNow() {
        for screen in HostScreenAccessTests.states {
            for control in HostControlAccess.allCases {
                for skipped in [Set<HostPermission>(), [.screenRecording], [.accessibility], [
                    .screenRecording,
                    .accessibility
                ]] {
                    for devices in 0 ... 1 {
                        let facts = HostSetupFacts(
                            screen: screen,
                            control: control,
                            skipped: skipped,
                            pairedDevices: devices
                        )
                        let states = HostSetupStep.allCases.map { hostSetupStepState($0, for: facts) }
                        let now = HostSetupStep.allCases.filter { hostSetupStepState($0, for: facts) == .now }
                        #expect(now == [hostSetupPage(for: facts)?.step].compactMap(\.self), "\(facts)")
                        #expect((states[0] == .done) == (screen.proof != nil))
                        #expect((states[1] == .done) == (control == .allowed))
                    }
                }
            }
        }
    }

    @Test("A saved wish alone never ends an open setup, and present users never see it [control:host-setup-open]")
    func savedWishNeverEndsAnOpenSetup() {
        for wish in [SharingWish.notSet, .on, .off] {
            #expect(isHostSetupOpen(saved: .open, wish: wish))
            #expect(!isHostSetupOpen(saved: .finished, wish: wish))
            #expect(isHostSetupOpen(saved: nil, wish: wish) == (wish == .notSet))
        }
    }

    @Test("Only the two folders for apps are a fixed place [control:host-app-place]", arguments: [
        ("/Applications/VetroHost.app", HostAppPlace.applications),
        ("/Users/alex/Applications/VetroHost.app", .applications),
        ("/Volumes/Vetro for Mac/VetroHost.app", .elsewhere(copy)),
        ("/Users/alex/Downloads/VetroHost.app", .elsewhere(copy)),
        ("/private/var/folders/x/AppTranslocation/1/d/VetroHost.app", .elsewhere(copy)),
        ("/ApplicationsOld/VetroHost.app", .elsewhere(copy))
    ])
    func placeOfTheApp(path: String, place: HostAppPlace) {
        let folders = HostAppFolders(own: URL(filePath: "/Users/alex/Applications", directoryHint: .isDirectory))
        let bundle = URL(filePath: path, directoryHint: .isDirectory)
        #expect(Self.place(of: bundle, folders: folders) == place)
    }

    @Test("A standard account uses its own folder, and an installed copy opens [control:host-app-move]")
    func moveKnowsTheAccountAndTheCopy() {
        let folders = HostAppFolders(own: URL(filePath: "/Users/alex/Applications", directoryHint: .isDirectory))
        let bundle = URL(filePath: "/Volumes/Vetro for Mac/VetroHost.app", directoryHint: .isDirectory)
        let own = folders.own.appending(path: "VetroHost.app", directoryHint: .isDirectory)
        #expect(Self.place(of: bundle, folders: folders, canWriteShared: false) == .elsewhere(.copy(to: own)))
        #expect(Self.place(of: bundle, folders: folders, ownCopy: own) == .elsewhere(.openInstalled(own)))
        let renamed = folders.shared.appending(path: "Vetro for Mac.app", directoryHint: .isDirectory)
        #expect(Self.place(of: bundle, folders: folders, ownCopy: renamed) == .elsewhere(.openInstalled(renamed)))

        let shared = folders.shared.appending(path: "VetroHost.app", directoryHint: .isDirectory)
        #expect(Self.place(of: bundle, folders: folders, taken: [shared]) == .elsewhere(.copy(to: own)))
        #expect(Self.place(of: bundle, folders: folders, taken: [shared, own]) == .elsewhere(.copy(to: shared)))
    }

    private static func place(
        of bundle: URL,
        folders: HostAppFolders,
        canWriteShared: Bool = true,
        ownCopy: URL? = nil,
        taken: Set<URL> = []
    ) -> HostAppPlace {
        hostAppPlace(
            of: bundle,
            folders: folders,
            canWriteShared: canWriteShared,
            isOwnCopy: { $0 == ownCopy },
            isTaken: { taken.contains($0) }
        )
    }
}
