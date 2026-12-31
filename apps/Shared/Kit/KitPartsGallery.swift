#if DEBUG
    import SwiftUI

    private let palette = KitPalette.standard

    enum KitPartsGallery: View {
        case steps
        case ways
        case moment

        var body: some View {
            ViewThatFits(in: .vertical) {
                page
                ScrollView { page }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.canvas.color)
        }

        private var page: some View {
            Group {
                switch self {
                case .steps: steps
                case .ways: ways
                case .moment: moment
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(KitMetrics.rowInset)
            .frame(maxWidth: 440)
        }

        private var steps: some View {
            VStack(alignment: .leading, spacing: 20) {
                KitPlate {
                    KitStepRow(
                        1,
                        of: 3,
                        title: Text(verbatim: "Get Vetro for Mac"),
                        detail: Text(verbatim: "Open this address on your Mac."),
                        state: .done
                    )
                    KitStepRow(
                        2,
                        of: 3,
                        title: Text(verbatim: "Follow the setup on your Mac"),
                        detail: Text(verbatim: "It ends with a code."),
                        state: .now
                    ) {
                        Text(verbatim: "Allow")
                            .font(KitType.row.font.weight(.semibold))
                            .foregroundStyle(palette.textAction.color)
                    }
                    KitStepRow(
                        3,
                        of: 3,
                        title: Text(verbatim: "Scan the code"),
                        detail: Text(verbatim: "Your Mac appears here."),
                        state: .next
                    )
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(KitType.allCases, id: \.self) { role in
                        Text(verbatim: "\(role)".capitalized + ".").kitType(role)
                    }
                }
                .foregroundStyle(palette.textPrimary.color)
            }
        }

        private var ways: some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(zip(MacWay.allCases, [WayState.works, .notSetUp, .broken])), id: \.0) { way, state in
                    VStack(alignment: .leading, spacing: 6) {
                        WayDiagram(way: way, state: state)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 6)
                        Text(way.name).kitType(.section).foregroundStyle(palette.textPrimary.color)
                        Text(way.line).kitType(.detail).foregroundStyle(palette.textSecondary.color)
                    }
                    .padding(14)
                    .background(palette.card.color, in: .rect(cornerRadius: KitRadius.outer, style: .continuous))
                }
                WayDiagram(way: .wifi, state: .looking)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
            }
        }

        private var moment: some View {
            VetroMoment(
                title: Text(verbatim: "Studio Mac is paired."),
                detail: Text(verbatim: "You can open it from here any time.")
            )
        }
    }
#endif
