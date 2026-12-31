import AccessibilityReader
import SwiftUI

private let palette = KitPalette.standard

struct DesktopLayoutView: View {
    let layout: WindowPair.Review

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(layout.suggestion.title, systemImage: "display")
                .kitType(.question)
            HStack(spacing: 6) {
                tile(layout.left, title: "Left half", symbol: "rectangle.lefthalf.inset.filled")
                tile(layout.right, title: "Right half", symbol: "rectangle.righthalf.inset.filled")
            }
            .environment(\.layoutDirection, .leftToRight)
            .padding(6)
            .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.outer))
        }
    }

    private func tile(_ app: DesktopAppTarget, title: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Label(title, systemImage: symbol).font(.callout).foregroundStyle(palette.textSecondary.color)
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 52, height: 52).accessibilityHidden(true)
            Text(verbatim: app.name).font(.headline).lineLimit(2).truncationMode(.middle)
            Text(app.needsLaunch ? "Open app" : "Use open window").font(.callout)
                .foregroundStyle(palette.textSecondary.color)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.background, in: .rect(cornerRadius: KitRadius.inner))
        .accessibilityElement(children: .combine)
    }
}

struct DesktopWindowChoice: View {
    let choice: PreparedWindowFocus
    let reviewing: Bool

    var body: some View {
        let place = ControlPlace(target: choice.frame, screens: NSScreen.screens.map(\.frame))
        HStack(spacing: 10) {
            if let place {
                ControlPlaceMap(place: place)
            } else {
                Image(systemName: "macwindow").font(.title2).foregroundStyle(palette.textAction.color)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: choice.title).font(.body.weight(.semibold))
                    .lineLimit(reviewing ? nil : 2).truncationMode(.middle)
                let size = "\(Int(choice.frame.width)) × \(Int(choice.frame.height)) pt"
                Text(verbatim: place.map { $0.label + " · " + size } ?? size)
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            Spacer(minLength: 2)
            if !reviewing { Image(systemName: "chevron.right").foregroundStyle(palette.textSecondary.color) }
        }
        .padding(12)
        .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.outer))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct DesktopWindowPreview: View {
    let move: PreparedWindowMove
    let restore: Bool
    let hasNext: Bool

    var body: some View {
        HStack(spacing: 16) {
            if !move.alreadyInPlace {
                diagram(move.original, proposed: false)
                Image(systemName: "arrow.right").foregroundStyle(palette.textSecondary.color)
                    .accessibilityHidden(true)
            }
            diagram(move.proposed, proposed: true)
        }
    }

    private func diagram(_ frame: CGRect, proposed: Bool) -> some View {
        let area = proposed ? move.area : WindowPlacement.display(of: frame, in: move.areas) ?? move.area
        let number = (move.areas.firstIndex(of: area) ?? 0) + 1
        let color = proposed ? palette.textAction.color : palette.textSecondary.color
        let label = proposed ? (restore ? "Now" : "Proposed") : (restore ? "Before" : "Now")
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(label) · Display \(number)").font(.callout.weight(.semibold))
            GeometryReader { proxy in
                let scale = min(proxy.size.width / area.frame.width, proxy.size.height / area.frame.height)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: KitRadius.inner).fill(palette.badge.color.opacity(0.65))
                    RoundedRectangle(cornerRadius: KitRadius.small)
                        .fill(color.opacity(0.25))
                        .overlay(RoundedRectangle(cornerRadius: KitRadius.small).strokeBorder(color, lineWidth: 1.5))
                        .frame(width: frame.width * scale, height: frame.height * scale)
                        .offset(x: (frame.minX - area.frame.minX) * scale, y: (frame.minY - area.frame.minY) * scale)
                }
                .frame(width: area.frame.width * scale, height: area.frame.height * scale)
                .clipShape(.rect(cornerRadius: KitRadius.inner))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: hasNext ? 82 : 100)
            Text("\(Int(frame.width)) × \(Int(frame.height)) pt").font(.caption.monospacedDigit())
                .foregroundStyle(palette.textSecondary.color)
        }
        .padding(12)
        .background(palette.badge.color.opacity(0.5), in: .rect(cornerRadius: KitRadius.outer))
        .accessibilityElement(children: .combine)
    }
}

struct DesktopMovedWindow: View {
    let move: PreparedWindowMove
    let next: String?
    let done: () -> Void
    let undo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: move.title.isEmpty ? "Front window" : move.title).kitType(.question).lineLimit(2)
                Spacer()
                Label(
                    move.alreadyInPlace ? "Already in position" : "Window moved", systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(palette.textReady.color)
            }
            DesktopWindowPreview(move: move, restore: true, hasNext: next != nil)
            if !move.alreadyInPlace {
                Text(
                    next == nil ? "You can undo it while the window stays in place."
                        : "Continue keeps the new place. Undo puts the window back and ends the request."
                )
                .font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            HStack {
                Button(next == nil ? "Done" : "Continue", action: done).buttonStyle(.kit(.prominent))
                if !move.alreadyInPlace { Button("Undo", action: undo).buttonStyle(.kit()) }
            }
            if let next {
                Text(verbatim: "Then: " + next).foregroundStyle(palette.textSecondary.color)
            }
        }
    }
}

struct DesktopWindowReview: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    @Binding var work: Task<Void, Never>?

    var body: some View {
        switch desktop.phase {
        case let .window(move, true):
            DesktopMovedWindow(move: move, next: desktop.remaining.first.map(desktop.title)) {
                if desktop.remaining.isEmpty {
                    desktop.reset()
                } else {
                    desktop.check(DesktopHand())
                    work = Task { await desktop.next(on: mac) }
                }
            } undo: {
                let hand = DesktopHand()
                work = Task {
                    await desktop.approveByHand(hand, on: mac) {
                        await desktop.placeWindow(move, restore: true, on: $0)
                    }
                }
            }
        case let .window(move, false):
            DesktopReviewCard(
                mac: mac,
                desktop: desktop,
                step: .init(
                    symbol: "macwindow",
                    title: desktop.pendingCall?.title ?? "Move this window",
                    detail: move.title.isEmpty ? "" : "“\(move.title)”"
                ),
                work: $work
            ) {
                await desktop.placeWindow(move, restore: false, on: $0)
            } extra: {
                DesktopWindowPreview(move: move, restore: false, hasNext: !desktop.remaining.isEmpty)
            }
        case .restoredWindow:
            Label("The window is back in its old place.", systemImage: "checkmark.circle.fill")
            Button("Done") { desktop.reset() }.buttonStyle(.kit(.prominent))
        case let .windows(choices): choose(from: choices)
        case let .focus(choice):
            DesktopReviewCard(
                mac: mac,
                desktop: desktop,
                step: .init(symbol: "macwindow", title: "Bring “\(choice.title)” forward"),
                work: $work
            ) {
                await desktop.focusWindow(choice, on: $0)
            } extra: {
                DesktopWindowChoice(choice: choice, reviewing: true)
            }
        case let .bringForward(app):
            DesktopReviewCard(
                mac: mac,
                desktop: desktop,
                step: .init(
                    symbol: "macwindow.on.rectangle",
                    title: app.stepTitle,
                    detail: app.unusualPlace,
                    appPath: app.path
                ),
                work: $work,
                action: desktop.approveAppChange
            ) {
                if let destination = desktop.request?.destinationGoal {
                    Label("Plan in \(app.name) after switching", systemImage: "list.number").font(.headline)
                    Text(verbatim: destination.goal).foregroundStyle(palette.textSecondary.color)
                }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func choose(from choices: [PreparedWindowFocus]) -> some View {
        if choices.isEmpty {
            Text("No other matching window is available. Check the title and close any open dialogs.")
            Button("New Request") { desktop.reset() }.buttonStyle(.kit())
        } else {
            Text("Which window should come to the front?").font(.headline)
            ForEach(choices) { choice in
                Button {
                    desktop.check(DesktopHand())
                    desktop.reviewWindow(choice, on: mac)
                    work = Task { await desktop.proceed(on: mac) }
                } label: {
                    DesktopWindowChoice(choice: choice, reviewing: false)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
