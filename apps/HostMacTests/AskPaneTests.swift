import AppKit
import AskEngine
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@MainActor
@Suite("Ask has one pane, and each rare choice is one level below")
struct AskPaneTests {
    @Test("The first row gives the one next step of Ask [control:ask-pane-next-step]")
    func firstRowGivesTheNextStep() {
        let steps: [(HostPermissionStatus, AskNextStep)] = [
            (.allowed, .ready), (.unchecked, .ready), (.someApps, .allowMoreApps), (.notAllowed, .allowAccess)
        ]
        for (access, step) in steps {
            #expect(AskNextStep(isOn: false, hasRequest: true, access: access) == .turnOn)
            #expect(AskNextStep(isOn: false, hasRequest: false, access: access) == .turnOn)
            #expect(AskNextStep(isOn: true, hasRequest: true, access: access) == .stopRequest)
            #expect(AskNextStep(isOn: true, hasRequest: false, access: access) == step)
        }
    }

    @Test("The row of the skipped apps counts both lists [control:ask-pane-skipped-line]")
    func skippedLine() {
        let always = "always System Settings, password apps and terminals."
        #expect(DesktopPreferences.skippedLine(blocked: 0, guided: 0).lowercased() == always.lowercased())
        #expect(DesktopPreferences.skippedLine(blocked: 1, guided: 0) == "1 app that you chose, and " + always)
        #expect(DesktopPreferences.skippedLine(blocked: 3, guided: 1)
            == "3 apps that you chose, and " + always + " Vetro only points in 1 more.")
        #expect(DesktopPreferences.skippedLine(blocked: 0, guided: 2).hasSuffix("Vetro only points in 2 more."))
    }

    @Test("The search finds Ask by an old name of its settings [control:ask-search-old-names]")
    func searchFindsOldNames() {
        for (name, function) in [
            ("Find a Step on the Screen", "screenSteps"), ("Every step", "askApproval"),
            ("Voice, Pointer & Privacy", "askMicrophone"), ("Pause and Type", "askShortcut"),
            ("App Access", "askSkippedApps"), ("Command Model", "askAdvanced")
        ] {
            let found = HostFunction.matching(name).first
            #expect(found?.id == function && found?.pane == .ask, "\(name)")
        }
    }

    @Test("The model gets ready early only with enough free memory [control:ask-model-room]")
    func modelNeedsRoom() {
        let gigabyte: UInt64 = 1 << 30
        #expect(ModelRoom.isFree(memory: 16 * gigabyte, pressure: 1))
        #expect(!ModelRoom.isFree(memory: 16 * gigabyte - 1, pressure: 1))
        for pressure in [2, 4, nil] as [Int32?] {
            #expect(!ModelRoom.isFree(memory: 64 * gigabyte, pressure: pressure))
        }
    }

    @Test("The early start of the model uses sample data, and only when it helps [control:ask-model-warm-up]")
    func modelWarmsUpWithSampleData() async {
        let model = RecordingModel()
        #expect(await AskAssistant.warmUp(model))
        #expect(model.requests.withLock { $0 } == ["Calendar: Go back to today's date"])
        #expect(await AskAssistant.warmUp(UnsureModel()))
        #expect(await !AskAssistant.warmUp(BrokenModel()))

        #expect(AskAssistant.preparesEarly(.downloaded, isOn: true, hasRoom: true, isPrepared: false))
        #expect(!AskAssistant.preparesEarly(.downloaded, isOn: false, hasRoom: true, isPrepared: false))
        #expect(!AskAssistant.preparesEarly(.downloaded, isOn: true, hasRoom: false, isPrepared: false))
        #expect(!AskAssistant.preparesEarly(.downloaded, isOn: true, hasRoom: true, isPrepared: true))
        for provider in [AskProvider.exact, .builtIn] {
            #expect(!AskAssistant.preparesEarly(provider, isOn: true, hasRoom: true, isPrepared: false))
        }
    }

    @Test("A deleted setting has its fixed value, also after an old choice [control:ask-settings-fixed]")
    func oldChoicesDoNoHarm() throws {
        let name = "vetro-ask-old-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let base = "uk.co.comonad.vetro.host."
        defaults.set(99, forKey: base + "askConfidence")
        defaults.set(true, forKey: base + "prepareModel")
        defaults.set(false, forKey: base + "askShortcut.typing")
        defaults.set(6.0, forKey: base + "desktop.thickness")
        defaults.set(true, forKey: base + "desktop.timings")
        defaults.set("hold", forKey: base + "desktop.listening")
        let services = HostAskServices(settings: HostAskSettings(defaults: defaults), defaults: defaults)
        #expect(services.preferences.listening == .hold)
        #expect(services.assistant.provider == .exact && services.model == nil)

        let mac = makeRemoteSetupHost(hostTailnet: nil)
        mac.turnAsk(true)
        var typing: [DesktopShortcut.Key] = []
        let accept: DesktopShortcut.Register = { _, _, _ in true }
        let shortcut = DesktopShortcut(
            defaults: defaults,
            register: accept,
            registerTyping: { key, _, _ in
                typing.append(key)
                return true
            },
            registerApproval: accept,
            registerUndo: accept,
            registerWatch: accept
        )
        shortcut.select(.space, on: mac)
        #expect(typing == [.space])
        shortcut.select(.off, on: mac)
        #expect(typing == [.space, .off])
    }

    @Test("The shortcut row is true for each way to listen [control:ask-shortcut-line]")
    func shortcutLineFollowsTheListenMode() {
        let mac = makeRemoteSetupHost(hostTailnet: nil)
        mac.turnAsk(true)
        let accept: DesktopShortcut.Register = { _, _, _ in true }
        let shortcut = DesktopShortcut(defaults: nil, register: accept)
        for listening in DesktopPreferences.Listening.allCases {
            #expect(shortcut.line(for: listening) == "Choose a key that opens Ask from any app.")
        }
        shortcut.select(.space, on: mac)
        for listening in DesktopPreferences.Listening.allCases {
            let start = switch listening {
            case .conversation: "Press it in any app to talk"
            case .hold: "Hold it in any app to talk"
            case .tap, .pause, .wake, .continuous: "Opens Ask from any app"
            }
            #expect(shortcut.line(for: listening).hasPrefix(start))
        }
    }

    @Test("A long list of skipped apps scrolls and never leaves the screen [control:ask-skipped-scroll]")
    func longListOfAppsScrolls() {
        let mac = makeRemoteSetupHost(hostTailnet: nil)
        let options = mac.ask.services.preferences
        let short = NSHostingView(rootView: AskSkippedAppsSheet(mac: mac, options: options)).fittingSize.height
        for number in 1 ... 40 { options.blocked["com.example.app\(number)"] = "App \(number)" }
        let long = NSHostingView(rootView: AskSkippedAppsSheet(mac: mac, options: options)).fittingSize.height
        #expect(long > short && long < 700, "\(short) \(long)")
    }

    @Test("Only the promise of the setting says when Vetro asks [control:ask-one-promise]")
    func onePromise() throws {
        let banned = ["every action", "each action", "never approve", "approve each step", "say yes with one key"]
        func breaks(_ sources: HostSources) -> [String] {
            sources.files.filter { $0.key != "DesktopPreferences.swift" }.flatMap { file, source in
                source.matches(of: /"((?:[^"\\]|\\.)*)"/).map { String($0.1) }
                    .filter { text in banned.contains { text.localizedCaseInsensitiveContains($0) } }
                    .map { "\(file): \($0)" }
            }
        }
        for folder in ["HostMac/UI", "HostMac/Ask"] {
            let sources = try HostSources.load(from: folder)
            #expect(breaks(sources).isEmpty, "\(breaks(sources))")
            let planted = sources.adding("Text(\"Speech never approves an action.\")", to: "Planted.swift")
            #expect(breaks(planted) == ["Planted.swift: Speech never approves an action."])
        }
    }

    @Test(
        "Each page of Ask repeats the promise of the chosen setting [control:ask-promise-shown]",
        .enabled(if: FullRun.isOn)
    )
    func pagesShowThePromise() throws {
        for choice in DesktopPreferences.Approval.allCases {
            let mac = makeRemoteSetupHost(hostTailnet: nil)
            let options = mac.ask.services.preferences
            options.approval = choice
            options.listening = .hold
            let consent = try visibleText(of: AskConsentSheet(controller: mac), expecting: [choice.promise])
            #expect(consent.showsAll, "\(consent)")
            #if VETRO_WORD_LINE
                let promises = [DesktopPreferences.Approval.every.promise, choice.promise]
                let asks = try visibleText(
                    of: PhoneAsksCard(name: "Sam’s iPhone", approval: choice),
                    size: CGSize(width: 560, height: 560),
                    expecting: promises
                )
                #expect(asks.showsAll, "\(choice) \(asks)")
            #endif
            mac.turnAsk(true)
            let views: [(AnyView, CGSize)] = [
                (AnyView(DesktopApprovalRow(mac: mac, options: options)), CGSize(width: 600, height: 80)),
                (AnyView(VStack { AskVoicePage(mac: mac, options: options) }), CGSize(width: 600, height: 1200)),
                (
                    AnyView(DesktopRequestView(mac: mac, desktop: mac.ask.services.desktop)),
                    CGSize(width: 600, height: 500)
                )
            ]
            for (view, size) in views {
                let text = try visibleText(of: view, size: size, expecting: [choice.promise])
                #expect(text.showsAll, "\(choice) \(text)")
            }
        }
    }
}

private struct UnsureModel: AskModel {
    let state = AskModelState.ready

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? { nil }
}

private struct BrokenModel: AskModel {
    let state = AskModelState.ready

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        throw .failed
    }
}

private final class RecordingModel: AskModel {
    let state = AskModelState.ready
    let requests = Mutex<[String]>([])

    func pick(from names: [String], for request: String, in app: String) async throws(AskModelFailure) -> String? {
        requests.withLock { $0.append("\(app): \(request)") }
        return names.first
    }
}
