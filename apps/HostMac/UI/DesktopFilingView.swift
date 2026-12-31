import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct DesktopFilingView: View {
    let mac: HostSessionController
    let job: DesktopFilingSession
    @Binding var work: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var desktop: DesktopAsk { mac.ask.services.desktop }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: desktop.words).kitType(.question).textSelection(.enabled)
            FilingProgress(stage: job.stage, operation: job.request.operation)
            bodyForStage
        }
        .animation(KitMotion.quick.animation(reduceMotion: reduceMotion), value: job.stage)
    }

    @ViewBuilder private var bodyForStage: some View {
        switch job.stage {
        case .source:
            Label("Choose where to look", systemImage: "folder").font(.headline)
            if let original = job.request.original {
                Text("Choose the folder that contains “\(original)”. Check both names before you rename it.")
            } else if let query = job.request.query {
                Text(
                    "Match “\(query)” in filenames here. Review the list before moving any files."
                )
            } else {
                Text("Vetro will ask before creating “\(job.request.folder)” in the folder you choose.")
            }
            locations
        case .finding:
            ProgressView(job.request.original == nil ? "Checking filenames…" : "Checking folder…").controlSize(.small)
        case let .preview(plan):
            review(plan)
        case let .working(receipt, undo):
            let count = receipt.plan.items.count
            let value = undo ? count - receipt.count : receipt.count
            if count == 0 {
                ProgressView(job.statusLine).controlSize(.small)
            } else {
                ProgressView(
                    undo ? "Restoring files…" : "Organizing files…",
                    value: Double(value),
                    total: Double(count)
                )
            }
        case let .moved(receipt, problem):
            result(receipt, problem)
        case .restored:
            if let original = job.request.original {
                Label("Restored the name “\(original)”.", systemImage: "arrow.uturn.backward.circle.fill")
            } else {
                Label("Undone. The new folder was removed.", systemImage: "arrow.uturn.backward.circle.fill")
            }
            done
        case let .failed(problem):
            Label(problem.message, systemImage: "exclamationmark.triangle")
            if job.request.isSelectedFiles {
                HStack {
                    done
                    edit
                }
            } else {
                locations
            }
        }
    }

    private var locations: some View {
        let location = job.request.location ?? .desktop
        let verb = job.request.query == nil ? "Use" : "Search"
        return HStack {
            if let root = FileManager.default.urls(for: location.directory, in: .userDomainMask).first {
                Button("\(verb) \(location.rawValue)") { inspect(root) }
                    .buttonStyle(.kit(.prominent))
                    .accessibilityIdentifier("desktopAsk.files.\(location.rawValue.lowercased())")
            }
            Button("Choose Folder…", action: chooseFolder).buttonStyle(.kit())
            edit
        }
    }

    private func review(_ plan: FilingPlan) -> some View {
        let count = job.selection?.items.count ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: plan.request.original == nil ? "folder.badge.plus" : "folder")
                    .font(.title).foregroundStyle(palette.textAction.color)
                VStack(alignment: .leading, spacing: 4) {
                    if let original = plan.request.original {
                        Text(verbatim: original).foregroundStyle(palette.textSecondary.color)
                        Label(plan.request.folder, systemImage: "arrow.turn.down.right").font(.headline)
                    } else {
                        Text(verbatim: plan.request.folder).font(.headline)
                    }
                    Text(verbatim: plan.parent.path).font(.callout)
                        .foregroundStyle(palette.textSecondary.color).textSelection(.enabled)
                }
                Spacer()
                if !plan.request.isSelectedFiles {
                    Button("Change…", action: chooseFolder).buttonStyle(.kit())
                }
            }
            if !plan.items.isEmpty {
                Text("Move \(count) of \(plan.items.count) into the new folder").font(.subheadline.weight(.medium))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.items) { item in
                        Toggle(isOn: Binding(
                            get: { !job.omitted.contains(item.name) },
                            set: { job.include(item, $0) }
                        )) {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text").foregroundStyle(palette.textAction.color)
                                Text(verbatim: item.name).font(.body.weight(.medium))
                            }
                            .padding(.vertical, 2)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.badge.color.opacity(0.5), in: .rect(cornerRadius: KitRadius.outer))
            }
            HStack {
                let create = plan.items.isEmpty ? "Create Folder" : "Create & Move \(count)"
                Button(plan.request.original == nil ? create : "Rename Folder") {
                    let (hand, card) = (DesktopHand(), desktop.talk.changedAt)
                    work = Task { await desktop.approveByHand(hand, shown: card, on: mac, job.approve) }
                }
                .buttonStyle(.kit(.consent))
                .disabled(job.selection == nil)
                .accessibilityIdentifier("desktopAsk.files.confirm")
                edit
            }
        }
    }

    private var edit: some View {
        Button("Edit") { desktop.reviseFiles(on: mac) }.buttonStyle(.kit())
    }

    private func result(_ receipt: FilingReceipt, _ problem: FilingProblem?) -> some View {
        let plan = receipt.plan
        let label = switch plan.request.operation {
        case .create: "Created \(plan.request.folder)"
        case .gather, .gatherSelected: "Moved \(receipt.count) of \(plan.items.count) files"
        case .rename: "Renamed to \(plan.request.folder)"
        }
        return VStack(alignment: .leading, spacing: 12) {
            DesktopStepCard(
                symbol: problem == nil ? "checkmark.circle.fill" : "exclamationmark.triangle",
                title: label,
                detail: plan.destination.path,
                tone: problem == nil ? palette.textAction : palette.textCaution
            )
            if let problem { Text(problem.message) }
            if problem == nil, let next = desktop.remaining.first {
                Label("Next, review “\(next.value)”", systemImage: "arrow.turn.down.right")
                    .foregroundStyle(palette.textSecondary.color)
            }
            HStack {
                if problem == nil, !desktop.remaining.isEmpty {
                    Button("Continue") {
                        desktop.check(DesktopHand())
                        work = Task { await desktop.next(on: mac) }
                    }
                    .buttonStyle(.kit(.prominent))
                    .accessibilityIdentifier("desktopAsk.files.continue")
                } else {
                    done
                }
                if receipt.canUndo {
                    Button("Undo", systemImage: "arrow.uturn.backward") {
                        work = Task { await job.undo(on: mac) }
                    }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopAsk.files.undo")
                }
            }
            if problem == nil, !desktop.remaining.isEmpty {
                Text("Continue keeps the changes. Undo reverses this step and ends the request.")
                    .font(.caption).foregroundStyle(palette.textSecondary.color)
            } else if plan.request.original != nil {
                Text("Undo restores the original name if it’s still available and the folder hasn’t changed.")
                    .font(.caption).foregroundStyle(palette.textSecondary.color)
            } else {
                Text("Undo is available while this request stays open and the files are unchanged.")
                    .font(.caption).foregroundStyle(palette.textSecondary.color)
            }
        }
    }

    private var done: some View {
        Button("Done") { desktop.reset() }.buttonStyle(.kit(.prominent))
    }

    private func inspect(_ folder: URL) {
        work = Task { await job.inspect(folder, on: mac) }
    }

    private func chooseFolder() {
        guard let panel = mac.ask.services.panel.window else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "Choose"
        picker.beginSheetModal(for: panel) { response in
            if response == .OK, let url = picker.url { inspect(url.resolvingSymlinksInPath()) }
        }
    }
}

private struct FilingProgress: View {
    let stage: DesktopFilingSession.Stage
    let operation: FilingRequest.Operation

    private var index: Int {
        switch stage {
        case .source, .finding, .failed: 0
        case .preview: 1
        case .working: 2
        case let .moved(_, problem): problem == nil ? 3 : 2
        case .restored: 3
        }
    }

    var body: some View {
        let names = switch operation {
        case .create: ["Location", "Review", "Create"]
        case .gather, .gatherSelected: ["Find files", "Review", "Move"]
        case .rename: ["Find folder", "Review", "Rename"]
        }
        HStack(spacing: 6) {
            ForEach(names.indices, id: \.self) { number in
                let complete = number < index
                let state: KitStepState = complete ? .done : number == index ? .now : .next
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(state.color.opacity(state == .next ? 0.18 : 1)).frame(height: 4)
                    HStack(spacing: 6) {
                        KitStepIndex(place: KitStepPlace(number: number + 1, count: names.count), state: state)
                        Text(verbatim: names[number]).font(.callout.weight(.medium)).foregroundStyle(state.color)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(complete ? "Complete" : number == index ? "Current" : "Next")
            }
        }
    }
}
