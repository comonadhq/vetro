import Commander
import SwiftUI

private let palette = KitPalette.standard

struct DesktopInspectionView: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk
    @Binding var work: Task<Void, Never>?
    @State private var selected: Int?
    @State private var choosing = false

    var body: some View {
        switch desktop.phase {
        case .readConsent:
            if let request = desktop.request {
                DesktopReadingConsent(mac: mac, desktop: desktop, request: request, work: $work)
                    .id(ObjectIdentifier(request))
            }
        case let .reading(reading):
            if let colors = reading.colors {
                colorResults(colors)
            } else if let explanation = desktop.explanation {
                DesktopExplanationView(mac: mac, desktop: desktop, reading: reading, explanation: explanation)
            } else {
                results(reading)
            }
        case let .site(site):
            DesktopReviewCard(
                mac: mac,
                desktop: desktop,
                step: .init(
                    symbol: "globe",
                    title: "Open \(site.url.host() ?? "this website")",
                    detail: "In \(site.browserName)",
                    appPath: site.browser
                ),
                work: $work,
                action: desktop.approveSite
            ) {
                Text(verbatim: site.url.absoluteString).textSelection(.enabled).font(.body.monospaced())
                Text("The browser and the website get this address. Check all of it first.")
                    .foregroundStyle(palette.textSecondary.color)
            }
        case let .scroll(start, target):
            DesktopReviewCard(
                mac: mac,
                desktop: desktop,
                step: .init(
                    symbol: target > start ? "arrow.down.circle" : "arrow.up.circle",
                    title: desktop.pendingCall?.title ?? (target > start ? "Scroll down" : "Scroll up"),
                    detail: "From \(start.formatted(.percent)) to \(target.formatted(.percent)) of the window"
                ),
                work: $work,
                action: desktop.approveScroll
            ) {
                if let name = desktop.request?.scroll?.near {
                    Label("In the area containing “\(name)”", systemImage: "rectangle.split.2x1")
                }
            }
        case let .suggestion(route):
            if let layout = desktop.layout {
                DesktopLayoutView(layout: layout)
            } else {
                DesktopStepCard(symbol: "sparkles", title: route.title, detail: desktop.words)
                ForEach(route.steps.indices, id: \.self) { index in
                    Label(
                        CapabilityCall(route.steps[index], apps: desktop.talk.apps)?.title ?? route.steps[index],
                        systemImage: "\(index + 1).circle.fill"
                    )
                }
            }
            Text("Vetro checks the window again before each step. \(mac.ask.services.preferences.approval.promise)")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
            HStack {
                Button(desktop.layout == nil ? "Review Suggestion" : "Review First Step") {
                    desktop.check(DesktopHand())
                    work = Task { await desktop.acceptSuggestion(on: mac) }
                }.buttonStyle(.kit(.prominent))
                Button(desktop.goals == nil ? "Edit Steps" : "Edit Goals") {
                    work = Task { await desktop.prepareSuggestion(on: mac, edit: true) }
                }.buttonStyle(.kit())
            }
            if let goals = desktop.goals, !goals.later.isEmpty {
                Text("Plan after this window").font(.callout.weight(.semibold))
                    .foregroundStyle(palette.textSecondary.color)
                DesktopGoalsList(stages: goals.later)
            }
        default:
            EmptyView()
        }
    }
}

private struct ReadAloudButton: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        Button(desktop.readingAnswer ? "Stop Reading" : "Read Aloud", systemImage: "speaker.wave.2") {
            if desktop.readingAnswer {
                desktop.stopSpeaking()
            } else {
                desktop.speakReading(on: mac, using: mac.ask.services.preferences.synthesizer())
            }
        }
    }
}

private extension DesktopInspectionView {
    func colorResults(_ colors: DesktopColors) -> some View {
        let matches = colors.results(for: desktop.words)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Colors & Shapes", systemImage: "eyedropper")
                        .font(.headline).foregroundStyle(palette.textAction.color)
                    Text(verbatim: colors.answer(desktop.words).title).kitType(.question)
                }
                Spacer()
                ReadAloudButton(mac: mac, desktop: desktop).labelStyle(.titleOnly)
                Button("Reading Options") { desktop.reviewReading(on: mac) }
            }.buttonStyle(.kit())
            HStack {
                TextField("Filter this image by color or shape", text: $desktop.words)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: desktop.words) {
                        selected = nil
                        mac.ask.services.panel.mark(nil)
                    }
                Button("All Shapes") { desktop.words = "" }.disabled(desktop.words.isEmpty)
            }
            Text("Estimates from one image. Select a match to highlight it without clicking.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
            ForEach(matches) { mark in
                Button {
                    selected = selected == mark.id ? nil : mark.id
                    mac.ask.services.panel.mark(selected == nil ? nil : mark.frame)
                } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: mark.shape == .circle ? 20 : 5)
                            .fill(Color(
                                red: Double(mark.red) / 255,
                                green: Double(mark.green) / 255,
                                blue: Double(mark.blue) / 255
                            ))
                            .frame(width: 30, height: mark.shape == .bar ? 10 : 30)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: mark.name).fontWeight(.medium)
                            Text(verbatim: mark.place.capitalized).foregroundStyle(palette.textSecondary.color)
                        }
                        Spacer()
                        Text(verbatim: mark.hex).font(.body.monospaced())
                        Image(systemName: "scope").foregroundStyle(palette.textSecondary.color)
                    }
                    .padding(10)
                    .background(
                        selected == mark.id ? palette.textAction.color.opacity(0.14) : palette.textSecondary.color
                            .opacity(0.08),
                        in: .rect(cornerRadius: KitRadius.inner)
                    )
                }.buttonStyle(.plain)
                    .accessibilityHint("Highlight without clicking")
            }
            visualHint
        }
    }

    private func results(_ reading: DesktopReading) -> some View {
        let answer = reading.answer(desktop.words)
        return VStack(alignment: .leading, spacing: 12) {
            readingHeader(answer, reading: reading)
            TextField("Filter rows or type “Total travel”", text: $desktop.words)
                .textFieldStyle(.roundedBorder)
                .onChange(of: desktop.words) {
                    selected = nil
                    mac.ask.services.panel.mark(nil)
                }
            if answer.rows.isEmpty, !reading.rows.isEmpty, mac.ask.services.model != nil, !desktop.words.isEmpty,
               DesktopReading.permitsSuggestion(desktop.words) {
                Button(choosing ? "Checking rows…" : "Find a Related Row") {
                    choosing = true
                    work = Task {
                        defer { choosing = false }
                        await desktop.suggestRow(on: mac)
                    }
                }.disabled(choosing)
            }
            visualHint
            if desktop.request?.visualSearch == true,
               let target = answer.rows.first(where: { $0.id == selected || answer.rows.count == 1 }),
               desktop.canCheckRow(target, on: mac) {
                if desktop.request?.unmatchedRow == target.id {
                    Label("No controls verified here. Use the highlight in the app.", systemImage: "scope")
                        .foregroundStyle(palette.textSecondary.color)
                } else {
                    Button("Check Row Controls", systemImage: "rectangle.split.3x1") {
                        work = Task { await desktop.checkRow(target, on: mac) }
                    }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopAsk.checkRow")
                }
            }
            if reading.isPartial {
                Text("Only part of the window was readable.").foregroundStyle(palette.textSecondary.color)
            }
            ForEach(answer.rows) { row in
                Button {
                    selected = selected == row.id ? nil : row.id
                    mac.ask.services.panel.mark(selected == nil ? nil : answer.value?.cell.frame ?? row.box)
                } label: {
                    HStack(spacing: 10) {
                        Text("\(row.id + 1)").monospacedDigit().foregroundStyle(palette.textSecondary.color)
                            .frame(minWidth: 20)
                        rowContents(row, value: answer.value)
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "scope").foregroundStyle(palette.textSecondary.color)
                    }
                    .padding(10)
                    .background(
                        selected == row.id ? palette.textAction.color.opacity(0.14) : palette.textSecondary.color
                            .opacity(0.08),
                        in: .rect(cornerRadius: KitRadius.inner)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint(answer.value == nil ? "Highlight this row in the app" : "Highlight this value")
            }
        }
    }

    private func readingHeader(_ answer: DesktopReading.Answer, reading: DesktopReading) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                if let value = answer.value {
                    Text(verbatim: "\(value.heading) · \(value.name)")
                        .font(.callout.weight(.medium)).foregroundStyle(palette.textSecondary.color)
                    Text(verbatim: value.cell.text).font(.title.weight(.semibold)).textSelection(.enabled)
                } else {
                    Text(verbatim: answer.title).kitType(.question)
                }
                Text(reading.isImage ? "Window image · Check the recognized text" : "Visible text · Last reading")
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            Spacer()
            ReadAloudButton(mac: mac, desktop: desktop).labelStyle(.titleOnly)
            if let request = desktop.request {
                let provider = mac.ask.services.assistant.provider
                Button(reading.isImage ? "Scan Image Again" : "Read Text Again") {
                    work = Task { await desktop.readAgain(reading, for: request, provider: provider, on: mac) }
                }
                .buttonStyle(.kit(.consent))
            }
        }
        .buttonStyle(.kit())
    }

    @ViewBuilder private func rowContents(_ row: DesktopReading.Row, value: DesktopReading.TableValue?) -> some View {
        if let value {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    ForEach(row.cells.indices, id: \.self) { index in
                        let cell = row.cells[index]
                        if cell == value.cell {
                            Text(verbatim: cell.text).fontWeight(.semibold)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(
                                    palette.textAction.color.opacity(0.15),
                                    in: .rect(cornerRadius: KitRadius.small)
                                )
                        } else {
                            Text(verbatim: cell.text).foregroundStyle(palette.textSecondary.color)
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                Text(verbatim: row.text)
            }
        } else {
            Text(verbatim: row.text)
        }
    }

    @ViewBuilder private var visualHint: some View {
        if desktop.request?.visualSearch == true {
            HStack {
                Label("Choose a row to highlight it in the app.", systemImage: "scope")
                    .foregroundStyle(palette.textSecondary.color)
                Spacer()
                if !desktop.remaining.isEmpty {
                    Button("I Did This Step") { desktop.completedVisually(on: mac) }.buttonStyle(.kit())
                }
            }
        }
    }
}

private struct DesktopExplanationView: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let reading: DesktopReading
    let explanation: DesktopExplanation
    @State private var selected: Int?

    private var heading: String {
        if reading.usesVision { return "Qwen Vision · On this Mac" }
        if !reading.isImage { return "From visible text" }
        return reading.rows.isEmpty ? "From the window image" : "From scanned text"
    }

    var body: some View {
        if !desktop.words.isEmpty {
            Text(verbatim: desktop.words).font(.callout.weight(.medium)).foregroundStyle(palette.textSecondary.color)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(heading, systemImage: "sparkles")
                    .font(.headline).foregroundStyle(palette.textAction.color)
                Spacer()
                if explanation.isWriting { ProgressView().controlSize(.small) }
            }
            switch explanation {
            case .streaming(""):
                Text("Reading on this Mac…").foregroundStyle(palette.textSecondary.color)
            case let .answer(text), let .streaming(text):
                Text(verbatim: text).font(.title3).lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case let .location(name, frame):
                if let frame {
                    Label("Possible match · " + name, systemImage: "scope").kitType(.question)
                    if let place = desktop.request?.inspection?.imageArea {
                        VisionLocator(box: frame, window: place)
                    }
                    Text("Check the highlight in the app. Vetro won’t click the image.")
                        .font(.callout).foregroundStyle(palette.textSecondary.color)
                } else {
                    Text("No single match for “\(name)”. Try a more specific description.")
                }
            case .failed:
                Text("Vetro couldn’t explain this window. Try reading the visible text or scanning the image.")
            case .declined:
                Text("Apple Intelligence declined this request. Choose Reading Options to inspect the source.")
            }
            if case .answer = explanation {
                Text("AI can make mistakes. Check the original window.").font(.callout)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .padding(14)
        .background(palette.textAction.color.opacity(0.07), in: .rect(cornerRadius: KitRadius.outer))
        .accessibilityIdentifier("desktopAsk.explanation")
        HStack {
            if case .location(_, .some) = explanation {
                Button("Highlight", systemImage: "scope") { Task { await desktop.highlightLocation(on: mac) } }
                if desktop.request?.visualSearch == true, !desktop.remaining.isEmpty {
                    Button("I Did This Step") { desktop.completedVisually(on: mac) }
                }
            }
            if case .answer = explanation {
                ReadAloudButton(mac: mac, desktop: desktop)
            }
            Button("Reading Options") { desktop.reviewReading(on: mac) }
        }
        .buttonStyle(.kit())
        if !reading.rows.isEmpty {
            DisclosureGroup("Source text · \(reading.rows.count) rows") {
                ForEach(reading.rows) { row in
                    Button {
                        selected = selected == row.id ? nil : row.id
                        mac.ask.services.panel.mark(selected == nil ? nil : row.box)
                    } label: {
                        HStack {
                            Text(verbatim: row.text).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "scope").foregroundStyle(palette.textSecondary.color)
                        }
                        .padding(8)
                        .background(
                            palette.textAction.color.opacity(selected == row.id ? 0.12 : 0),
                            in: .rect(cornerRadius: KitRadius.inner)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Highlight this row in the app")
                }
            }
        }
    }
}

private struct VisionLocator: View {
    let box: CGRect
    let window: CGRect

    var body: some View {
        let x = (box.midX - window.minX) / window.width
        let y = (box.midY - window.minY) / window.height
        let place = (y < 0.33 ? "Top" : y > 0.67 ? "Bottom" : "Middle")
            + (x < 0.33 ? " left" : x > 0.67 ? " right" : " center")
        HStack(spacing: 12) {
            GeometryReader { area in
                RoundedRectangle(cornerRadius: KitRadius.small)
                    .fill(palette.textAction.color.opacity(0.27))
                    .overlay {
                        RoundedRectangle(cornerRadius: KitRadius.small)
                            .stroke(palette.textAction.color, lineWidth: 2)
                    }
                    .frame(
                        width: max(5, area.size.width * box.width / window.width),
                        height: max(5, area.size.height * box.height / window.height)
                    )
                    .position(x: x * area.size.width, y: y * area.size.height)
            }
            .background(.background, in: .rect(cornerRadius: KitRadius.small))
            .overlay { RoundedRectangle(cornerRadius: KitRadius.small).stroke(palette.textSecondary.color.opacity(0.4))
            }
            .aspectRatio(window.width / window.height, contentMode: .fit)
            .frame(width: 112, height: 70)
            .accessibilityHidden(true)
            Text(verbatim: place).fontWeight(.medium)
        }
    }
}
