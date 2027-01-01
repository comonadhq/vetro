import SwiftUI
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test(
        "The rows and the page of Ask say that it is a beta [control:client-ask-beta]",
        arguments: [(DynamicTypeSize.large, CGFloat(844)), (.accessibility5, 2400)]
    )
    func askSaysThatItIsABeta(textSize: DynamicTypeSize, height: CGFloat) async throws {
        let phone = try await askPhone()
        let store = phone.store
        func text(in view: some View) async throws -> String {
            try await recognizeRenderedLines(
                in: view.environment(\.dynamicTypeSize, textSize),
                size: CGSize(width: 390, height: height),
                style: .light
            ).map(\.text).joined(separator: " ")
        }
        func commands() async throws -> String {
            try await text(in: CommandsSheetView(
                store: store,
                facts: store.functionFacts,
                actions: [],
                openHome: { _ in },
                closeThen: { _ in }
            ))
        }
        func page() async throws -> String {
            try await text(in: AskComposer(store: store, onBack: {}, start: { _, _ in }))
        }

        let startRow = try await commands()
        #expect(startRow.contains("Ask Vetro") && startRow.contains("Beta"), "\(startRow)")

        try await phone.receiveReadiness(false)
        let offRow = try await commands()
        #expect(offRow.contains("Ask Vetro") && offRow.contains("Beta"), "\(offRow)")

        try await phone.receiveReadiness(true)
        store.setMenuSearchWord("Save")
        let wordRow = try await commands()
        #expect(wordRow.contains("Ask Vetro") && wordRow.contains("Beta"), "\(wordRow)")

        let restPage = try await page()
        #expect(restPage.contains("Ask Vetro") && restPage.contains("Beta"), "\(restPage)")
        #expect(restPage.contains("Ask is in beta."), "\(restPage)")

        _ = try await phone.start("press Save")
        #expect(store.hasOpenAskWork)
        let busyPage = try await page()
        #expect(busyPage.contains("Beta") && !busyPage.contains("in beta"), "\(busyPage)")
        await store.disconnect(reason: "test complete")
    }
}
