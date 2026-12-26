import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The Search Field")
@MainActor
struct KitSearchFieldTests {
    @Test(
        "With each text size, the symbols stay inside the field [control:search-field-symbols]",
        arguments: ["magnifyingglass", "xmark.circle.fill"], [DynamicTypeSize.large, .accessibility5]
    )
    func symbolsStayInside(systemImage: String, textSize: DynamicTypeSize) {
        let symbol = UIHostingController(rootView: KitFieldSymbol(systemImage: systemImage).dynamicTypeSize(textSize))
        let size = symbol.sizeThatFits(in: CGSize(width: 200, height: 200))
        #expect((12 ... 40).contains(size.width))
        #expect((12 ... 40).contains(size.height))
    }
}
