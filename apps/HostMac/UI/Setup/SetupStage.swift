import SwiftUI

private let palette = KitPalette.standard

struct SetupStage<Content: View, Quiet: View, Primary: View>: View {
    let title: String
    var text: String?
    @ViewBuilder let content: Content
    @ViewBuilder let quiet: Quiet
    @ViewBuilder let primary: Primary

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title)
                                .kitType(.moment)
                                .foregroundStyle(palette.textPrimary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            if let text {
                                Text(text)
                                    .font(.title3)
                                    .foregroundStyle(palette.textSecondary.color)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        content
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 34)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            HStack(spacing: 12) {
                quiet
                Spacer(minLength: 12)
                primary
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SetupNotice: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .fontWeight(.semibold)
            Text(text)
        }
        .foregroundStyle(palette.textPrimary.color)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            palette.textCaution.color.opacity(0.1),
            in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

struct SetupNumberedLines: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.body.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .frame(width: 14, alignment: .trailing)
                    Text(line)
                        .foregroundStyle(palette.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct SetupWaitingLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .foregroundStyle(palette.textSecondary.color)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SetupCautionLine: View {
    let text: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(palette.textCaution.color)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .buttonStyle(.setupQuiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SetupQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(palette.textAction.color)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == SetupQuietButtonStyle {
    static var setupQuiet: SetupQuietButtonStyle {
        SetupQuietButtonStyle()
    }
}
