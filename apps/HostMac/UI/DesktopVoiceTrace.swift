import SwiftUI

extension DesktopAsk {
    enum VoiceEdge {
        case unlit, listening, approval

        var color: Color {
            switch self {
            case .unlit: .clear
            case .listening: KitTone.cobalt.color
            case .approval: KitTone.copper.color
            }
        }
    }

    func voiceEdge(hoveringApproval: Bool) -> VoiceEdge {
        if isPaused { return .unlit }
        if confirmingStep { return .approval }
        switch phase {
        case .review, .menuReview:
            if hoveringApproval { return .approval }
        case .choose where !spokenChoices.isEmpty:
            return .listening
        default: break
        }
        return [draft, commands, talk.ear].contains { $0.phase == .listening } ? .listening : .unlit
    }
}

struct DesktopVoiceTrace: Equatable {
    private(set) var samples = Array(repeating: 0.0, count: 24)

    mutating func append(_ level: Double) {
        samples.removeFirst()
        samples.append(level.isFinite && level >= 0.01 ? min(1, level) : 0)
    }
}

struct DesktopVoiceMeter: View {
    let input: MacAudioInput

    @Environment(\.vetroOptics) private var optics
    @State private var trace = DesktopVoiceTrace()

    private var level: Double { trace.samples.last ?? 0 }

    var body: some View {
        let ink = KitTone.cobalt.color
        Group {
            if optics.motion == .still, optics.meterInterval != nil {
                ProgressView(value: level).tint(ink)
            } else {
                VoiceBars(trace: trace).foregroundStyle(ink)
            }
        }
        .frame(width: 76, height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
        .task(id: optics.meterInterval) {
            trace = DesktopVoiceTrace()
            guard let interval = optics.meterInterval else { return }
            repeat {
                var next = trace
                next.append(input.level)
                if next != trace { trace = next }
            } while await (try? Task.sleep(for: interval)) != nil
        }
    }
}

struct VoiceBars: View {
    let trace: DesktopVoiceTrace

    var body: some View {
        Canvas { context, size in
            let inset = size.height * 0.25
            let pitch = (size.width - 2 * inset) / CGFloat(trace.samples.count - 1)
            var strokes = Path()
            for (index, sample) in trace.samples.enumerated() {
                let x = inset + pitch * CGFloat(index)
                let half = max(0.05, CGFloat(sample) * (size.height / 2 - 1))
                let offset = half * tan(25.9 * .pi / 180)
                strokes.move(to: CGPoint(x: x - offset, y: size.height / 2 + half))
                strokes.addLine(to: CGPoint(x: x + offset, y: size.height / 2 - half))
            }
            context.stroke(strokes, with: .foreground, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }
}
