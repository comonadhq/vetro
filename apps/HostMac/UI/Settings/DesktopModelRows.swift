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
        if vision.installed { return "Ready. In Read, ask about an image or locate an object." }
        if vision.saved > 0 {
            let saved = ByteCountFormatter.string(fromByteCount: vision.saved, countStyle: .file)
            return "Paused · \(saved) of \(vision.size) saved"
        }
        return "Optional image descriptions and highlights · \(vision.size)"
    }
}

struct DesktopSpeechRows: View {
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
        if mac.ask.isOn, voice.installed {
            KitRow(
                glyph: KitRowGlyph(systemImage: "mic.fill", tint: .teal),
                title: "Dictate With",
                subtitle: "Both engines run on this Mac."
            ) {
                Picker("Dictate With", selection: Binding(get: { voice.selected }, set: { voice.select($0) })) {
                    ForEach(DesktopSpeech.Engine.allCases, id: \.self) { engine in
                        Text(verbatim: engine.rawValue).tag(engine)
                    }
                }
                .labelsHidden().disabled(recording || voice.busy)
            }
        }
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

struct DesktopModelRows: View {
    let assistant: AskAssistant
    private var updates: DesktopModelUpdates { assistant.updates }
    @State private var confirming = false

    var body: some View {
        KitRow(
            title: "Check for Model Updates Daily",
            subtitle: "Check Hugging Face while Ask is on. Your words and screen stay on this Mac."
        ) {
            Toggle("Check for Model Updates Daily", isOn: Binding(
                get: { updates.automatic }, set: { updates.enable($0) }
            )).labelsHidden().toggleStyle(.switch)
        }
        if let release = updates.available {
            offer(release)
        } else {
            KitRow(title: "Model Updates", subtitle: updates.checking ? "Checking…" : updates.message) {
                if updates.checking { ProgressView().controlSize(.small) }
                Button("Check Now") { updates.checkNow() }
                    .buttonStyle(.kit()).disabled(updates.checking)
            }
        }
    }

    private func offer(_ release: ModelRelease) -> some View {
        let size = ByteCountFormatter.string(fromByteCount: release.bytes, countStyle: .file)
        let saved = ByteCountFormatter.string(fromByteCount: updates.saved, countStyle: .file)
        let paused = updates.paused != nil
        return KitRow(
            glyph: KitRowGlyph(systemImage: "arrow.down.circle.fill", tint: .blue),
            title: paused ? "Model Update Paused" : "Model Update Available",
            subtitle: paused
                ? "\(saved) of \(size) saved" : "\(release.date.formatted(date: .long, time: .omitted)) · \(size)"
        ) {
            if paused {
                Button("Discard") { assistant.discardUpdate() }.buttonStyle(.kit())
            }
            Button(paused ? "Resume" : "Update…") {
                if paused { assistant.download(update: release) } else { confirming = true }
            }.buttonStyle(.kit(.prominent))
        }
        .alert("Update Qwen 3 on This Mac?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Download Update") { assistant.download(update: release) }
        } message: {
            Text(
                "Vetro will download \(size) from Qwen on Hugging Face (revision \(release.revision.prefix(10))). "
                    + "The current model stays available until the new copy passes verification and a sample request."
            )
        }
    }
}
