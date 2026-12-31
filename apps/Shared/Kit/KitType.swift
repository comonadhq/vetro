import SwiftUI

enum KitType: CaseIterable, Sendable {
    case moment
    case question
    case section
    case row
    case detail
    case note
    case data

    var font: Font {
        switch self {
        case .moment: .largeTitle.bold()
        case .question: .title2.weight(.semibold)
        case .section: .headline
        case .row: .body
        case .detail: Self.detailFont
        case .note: Self.noteFont
        case .data: .subheadline.monospaced()
        }
    }

    var tracking: CGFloat {
        self == .moment ? -0.4 : 0
    }

    #if os(macOS)
        private static let detailFont = Font.callout
        private static let noteFont = Font.callout
    #else
        private static let detailFont = Font.subheadline
        private static let noteFont = Font.footnote
    #endif
}

extension View {
    func kitType(_ role: KitType) -> some View {
        font(role.font).tracking(role.tracking)
    }
}
