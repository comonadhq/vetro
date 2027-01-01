import SwiftUI
import VetroLocalModel

struct DesktopVisionRow: View {
    let mac: HostSessionController
    private var vision: DesktopVision { mac.ask.services.assistant.vision }
    @State private var confirm = false

    var body: some View {
        if mac.ask.isOn || vision.saved > 0 || vision.damaged || vision.busy {
            KitRow(
                glyph: KitRowGlyph(systemImage: "photo.badge.magnifyingglass", tint: .indigo),
                title: "Qwen Vision · 2B",
                subtitle: detail
            ) {
                if let value = vision.progress {
                    ProgressView(value: Double(value), total: 100).frame(width: 64)
                    Button(value == 100 ? "Cancel" : "Pause") { vision.pause() }
                } else {
                    if vision.installed || vision.saved > 0 || vision.damaged {
                        Button(vision.installed ? "Remove" : "Discard") { vision.remove() }
                            .disabled(vision.busy || mac.ask.services.desktop.isBusy)
                    }
                    if mac.ask.isOn, !vision.installed, !vision.damaged {
                        Button(vision.saved > 0 ? "Resume" : "Download…") {
                            if vision.saved > 0 { vision.download() } else { confirm = true }
                        }.disabled(vision.busy)
                    }
                }
            }
            .buttonStyle(.kit())
            .alert("Download Qwen Vision?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Download") { if mac.ask.isOn { vision.download() } }
            } message: {
                Text(
                    "Vetro will check two files from ggml-org on Hugging Face (" + vision.size + "). "
                        + "You choose each image to read. Pictures stay on this Mac."
                )
            }
        }
    }

    private var detail: String {
        if let failure = vision.failure { return failure }
        if let value = vision.progress { return value == 100 ? "Checking the model…" : "Downloading… \(value)%" }
        if vision.damaged { return "Discard the incomplete files to try again." }
        if vision.installed { return "Ready. Say “Describe this image” or “Find the bicycle in this picture”." }
        if vision.saved > 0 {
            let saved = ByteCountFormatter.string(fromByteCount: vision.saved, countStyle: .file)
            return "Paused · \(saved) of \(vision.size) saved"
        }
        return "Optional image descriptions and highlights · \(vision.size)"
    }
}

struct DesktopSpeechRow: View {
    let mac: HostSessionController
    private var voice: DesktopSpeech { mac.ask.services.preferences.speech }
    private var recording: Bool {
        let desk = mac.ask.services.desktop
        return desk.draft.isRecording || desk.commands.isRecording
    }

    var body: some View {
        KitRow(glyph: KitRowGlyph(systemImage: "waveform", tint: .purple), title: "Whisper Base", subtitle: detail) {
            if let progress = voice.progress {
                ProgressView(value: Double(progress), total: 100).frame(width: 64)
                Button(progress == 100 ? "Cancel" : "Pause") { voice.pause() }
            } else if voice.installed || voice.hasFile {
                Button("Remove") { voice.remove() }.disabled(recording || voice.busy)
            } else if voice.saved > 0 {
                Button("Discard") { voice.remove() }.disabled(voice.busy)
                if mac.ask.isOn { Button("Resume") { voice.download() }.disabled(voice.busy) }
            } else if mac.ask.isOn {
                Button("Download") { voice.download() }.disabled(voice.busy)
            }
        }.buttonStyle(.kit())
    }

    private var detail: String {
        if let failure = voice.failure { return failure }
        if let value = voice.progress { return value == 100 ? "Checking the speech model…" : "Downloading… \(value)%" }
        if voice.installed { return "Ready for offline dictation and voice controls." }
        if voice.hasFile { return "Remove the incomplete file to try again." }
        if voice.saved > 0 {
            let saved = ByteCountFormatter.string(fromByteCount: voice.saved, countStyle: .file)
            return "Paused · \(saved) of \(DesktopSpeech.size) saved"
        }
        return "Optional offline dictation · \(DesktopSpeech.size) from Hugging Face"
    }
}

struct DesktopModelUpdateRow: View {
    let updates: DesktopModelUpdates

    var body: some View {
        KitRow(
            title: "Check for Model Updates Daily",
            subtitle: "Checks Hugging Face while Ask is on. Your words and screen stay on this Mac. "
                + (updates.checking ? "Checking…" : updates.message)
        ) {
            Button("Check Now") { updates.checkNow() }.buttonStyle(.kit())
                .disabled(updates.checking || updates.paused != nil)
            Toggle("Check for Model Updates Daily", isOn: Binding(
                get: { updates.automatic }, set: { updates.enable($0) }
            )).labelsHidden().toggleStyle(.switch)
        }
    }
}

struct DesktopModelRow: View {
    let mac: HostSessionController
    @State private var isAsking = false

    private var assistant: AskAssistant { mac.ask.services.assistant }
    private var updates: DesktopModelUpdates { assistant.updates }
    private var release: ModelRelease? { mac.ask.isOn && assistant.hasDownload ? updates.available : nil }

    var body: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "cpu", tint: .indigo),
            title: AskProvider.downloaded.title,
            subtitle: assistant.failure ?? status
        ) {
            if let progress = assistant.progress {
                ProgressView(value: Double(progress), total: 100).frame(width: 70)
                Button(progress == 100 ? "Cancel" : "Pause") { assistant.cancel() }.buttonStyle(.kit())
            } else if let release {
                update(release)
            } else if assistant.hasFile || assistant.savedBytes > 0 {
                if !assistant.hasDownload, assistant.savedBytes > 0, mac.ask.isOn {
                    Button("Resume") { assistant.download() }
                        .buttonStyle(.kit(.prominent))
                        .accessibilityIdentifier("ask.download.resume")
                }
                Button(assistant.hasFile ? "Remove" : "Discard", action: remove).buttonStyle(.kit())
            } else {
                Button("Download") { assistant.download() }.buttonStyle(.kit()).disabled(!mac.ask.isOn)
            }
        }
        .alert("Update Qwen 3 on This Mac?", isPresented: $isAsking, presenting: updates.available) { release in
            Button("Cancel", role: .cancel) {}
            Button("Download Update") { assistant.download(update: release) }
        } message: { release in
            Text(
                "Vetro will download \(size(of: release)) from Qwen on Hugging Face "
                    + "(revision \(release.revision.prefix(10))). The current model stays available until the new copy "
                    + "passes verification and a sample request."
            )
        }
    }

    @ViewBuilder private func update(_ release: ModelRelease) -> some View {
        if updates.paused != nil {
            Button("Discard Update") { assistant.discardUpdate() }.buttonStyle(.kit())
            Button("Resume") { assistant.download(update: release) }.buttonStyle(.kit(.prominent))
        } else {
            Button("Remove", action: remove).buttonStyle(.kit())
            Button("Update…") { isAsking = true }.buttonStyle(.kit(.prominent))
        }
    }

    private func remove() {
        if assistant.provider == .downloaded { mac.chooseAskProvider(.exact) }
        assistant.remove()
    }

    private func size(of release: ModelRelease) -> String {
        ByteCountFormatter.string(fromByteCount: release.bytes, countStyle: .file)
    }

    private var status: String {
        if let progress = assistant.progress {
            if progress == 100 { return "Verifying and running a sample…" }
            return assistant.hasDownload
                ? "Updating… \(progress)% · Current model available" : "Downloading… \(progress)%"
        }
        if let release {
            let saved = ByteCountFormatter.string(fromByteCount: updates.saved, countStyle: .file)
            return updates.paused != nil ? "Update paused · \(saved) of \(size(of: release)) saved"
                : "Update from \(release.date.formatted(date: .long, time: .omitted)) · \(size(of: release))"
        }
        if assistant.savedBytes > 0, !assistant.hasDownload {
            return "Paused · \(assistant.savedSize) of \(AskAssistant.downloadSize) saved"
        }
        if assistant.hasFile {
            if assistant.provider == .downloaded { return "In use on this Mac." }
            return assistant.hasDownload ? "Saved on this Mac. Select it above to use it."
                : "Remove the incomplete file and download it again."
        }
        return "Optional · \(AskAssistant.downloadSize) from Hugging Face · Apache 2.0"
    }
}
