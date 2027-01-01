import CoreProtocol
import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("Kit Sheet")
struct KitSheetTests {
    @Test("The largest text size shows the full title of a sheet [control:sheet-title-fits]", arguments: [
        "Cloudflare Sign-In", "Drittanbieterlizenzen", "Tastatur und Trackpad"
    ])
    func largestTextSizeShowsTheFullTitle(title: String) async throws {
        let sheet = KitSheet(verbatimTitle: title, onBack: {}, onClose: {}, content: { EmptyView() })
            .environment(\.dynamicTypeSize, .accessibility5)

        let text = try await recognizeRenderedLines(in: sheet, size: CGSize(width: 375, height: 667), style: .light)
            .map(\.text).joined()

        #expect(Self.letters(of: text).contains(Self.letters(of: title)), "\(text)")
    }

    @Test("The largest text size keeps the words of a switch whole [control:switch-words-whole]")
    func largestTextSizeKeepsTheWordsOfASwitch() async throws {
        let card = KitCard {
            FunctionSwitch(.clipboardSync, isOn: .constant(true))
        }.environment(\.dynamicTypeSize, .accessibility5)

        let words = try await recognizeRenderedLines(in: card, size: CGSize(width: 339, height: 900), style: .light)
            .flatMap { $0.text.split(separator: " ").map(String.init) }

        #expect(words.contains("Clipboard"), "\(words)")
        #expect(words.contains("Sync"), "\(words)")
        #expect(words.contains("ready"), "\(words)")
    }

    @Test("The largest text size keeps the name of a key whole [control:shortcut-editor-large-text]")
    func largestTextSizeKeepsTheNameOfAKey() async throws {
        let store = makeStore()
        store.activeConnectedHostPublicKeyHex = String(repeating: "a", count: 64)
        let own = OwnShortcut(
            name: "Screenshots",
            keyStroke: ShortcutKeyStroke(scancode: 0x7E, modifiers: [.command])
        )
        store.saveOwnShortcut(own, replacing: nil, in: .otherApps)
        let editor = ShortcutEditorSheetView(store: store, app: nil)
            .environment(\.dynamicTypeSize, .accessibility5)

        let text = try await recognizeRenderedLines(in: editor, size: CGSize(width: 375, height: 1200), style: .light)
            .map(\.text).joined(separator: " ")

        #expect(text.contains("Screenshots"), "\(text)")
    }

    @Test("The largest text size keeps the name of a language whole [control:dictation-list-large-text]")
    func largestTextSizeKeepsTheNameOfALanguage() async throws {
        let backend = FakeDictationBackend()
        backend.assets.state.withLock {
            $0.catalog = DictationCatalog(supported: ["en-US", "pt-BR"], installed: ["en-US"], phoneLanguage: "en-US")
        }
        let store = makeStore(dictationBackend: backend)
        let sheet = DictationLanguagesSheetView(store: store) {}
            .environment(\.dynamicTypeSize, .accessibility5)

        let text = try await recognizeRenderedLines(
            in: sheet,
            size: CGSize(width: 375, height: 2000),
            style: .light,
            waitUntil: { store.productivity.dictationCatalog != nil }
        ).map(\.text).joined(separator: " ")

        #expect(text.contains("Portuguese"), "\(text)")
    }

    private func makeStore(dictationBackend: (any OnDeviceDictationBackend)? = nil) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(dictationBackend: dictationBackend)
        )
    }

    private static func letters(of text: String) -> String {
        text.filter(\.isLetter)
    }
}
