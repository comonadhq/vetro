import Foundation

extension VoiceprintExtractor {
    static func resample(_ samples: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard !samples.isEmpty, abs(sourceRate - targetRate) >= 1.0 else { return samples }
        let ratio = sourceRate / targetRate
        let outCount = Int(Double(samples.count) / ratio)
        guard outCount > 0 else { return [] }
        var output = [Float](repeating: 0, count: outCount)
        if ratio < 1.0 {
            for outIdx in 0 ..< outCount {
                let center = Double(outIdx) * ratio
                let low = Int(center)
                let high = min(samples.count - 1, low + 1)
                let frac = Float(center - Double(low))
                output[outIdx] = samples[low] * (1 - frac) + samples[high] * frac
            }
            return output
        }
        let cutoff = 0.92 / ratio
        let radius = max(4, Int(ceil(ratio * 3.0)))
        let halfSpan = Double(radius + 1)
        for outIdx in 0 ..< outCount {
            let center = Double(outIdx) * ratio
            let lo = max(0, Int(floor(center)) - radius)
            let hi = min(samples.count - 1, Int(ceil(center)) + radius)
            var sum = 0.0
            var weightSum = 0.0
            for idx in lo ... hi {
                let delta = Double(idx) - center
                let arg = Double.pi * cutoff * delta
                let sinc = abs(arg) < 1e-9 ? 1.0 : sin(arg) / arg
                let win = 0.5 + 0.5 * cos(Double.pi * delta / halfSpan)
                let weight = sinc * win
                sum += Double(samples[idx]) * weight
                weightSum += weight
            }
            output[outIdx] = weightSum > 0 ? Float(sum / weightSum) : 0
        }
        return output
    }
}

public enum VoiceprintEnrollmentOutcome: Equatable, Sendable {
    case recordedLine(completed: Int, remaining: Int)
    case completed(VoiceprintProfile)
    case insufficientAudio
    case inconsistentVoice
}

public struct VoiceprintEnrollment: Equatable, Sendable {
    public static let requiredLines = 3
    public static let maximumLineDistance: Float = 2.05
    public static let prompts = [
        "Open Calendar and scroll down.",
        "Switch to Notes and click Preview.",
        "Show me the toolbar in Finder."
    ]

    private var lines: [VoiceprintFeatures] = []

    public var completedLines: Int { lines.count }
    public var currentPrompt: String { Self.prompts[min(lines.count, Self.prompts.count - 1)] }

    public init() {}

    public mutating func addSample(
        _ samples: [Float], sampleRate: Double, now: Date = .now
    ) -> VoiceprintEnrollmentOutcome {
        guard let features = VoiceprintExtractor.extract(from: samples, sampleRate: sampleRate) else {
            return .insufficientAudio
        }
        if !lines.isEmpty {
            let priorFrames = lines.flatMap(\.frames)
            let priorCodebook = VoiceprintExtractor.buildCodebook(from: priorFrames)
            let priorMean = VoiceprintExtractor.meanVector(of: priorFrames)
            let priorF0 = medianPitch(of: lines)
            let dist = VoiceprintExtractor.distance(
                of: features,
                toCodebook: priorCodebook,
                mean: priorMean,
                medianLogF0: priorF0.value,
                hasPitch: priorF0.present
            )
            if dist > Self.maximumLineDistance { return .inconsistentVoice }
        }
        lines.append(features)
        guard lines.count >= Self.requiredLines else {
            return .recordedLine(completed: lines.count, remaining: Self.requiredLines - lines.count)
        }
        let captured = lines
        lines.removeAll()
        let allFrames = captured.flatMap(\.frames)
        let codebook = VoiceprintExtractor.buildCodebook(from: allFrames)
        let mean = VoiceprintExtractor.meanVector(of: allFrames)
        let pitch = medianPitch(of: captured)
        let adaptiveMax = calibratedMaxDistance(for: captured)
        guard let profile = VoiceprintProfile(
            codebook: codebook,
            mean: mean,
            medianLogF0: pitch.value,
            hasPitch: pitch.present,
            maxDistance: adaptiveMax,
            createdAt: now
        ) else {
            return .insufficientAudio
        }
        return .completed(profile)
    }

    private func calibratedMaxDistance(for captured: [VoiceprintFeatures]) -> Float {
        var leaveOneOut: [Float] = []
        for idx in captured.indices {
            let others = captured.enumerated().filter { $0.offset != idx }.map(\.element)
            let otherFrames = others.flatMap(\.frames)
            let otherCodebook = VoiceprintExtractor.buildCodebook(from: otherFrames)
            let otherMean = VoiceprintExtractor.meanVector(of: otherFrames)
            let otherPitch = medianPitch(of: others)
            leaveOneOut.append(VoiceprintExtractor.distance(
                of: captured[idx],
                toCodebook: otherCodebook,
                mean: otherMean,
                medianLogF0: otherPitch.value,
                hasPitch: otherPitch.present
            ))
        }
        let average = leaveOneOut.reduce(0, +) / Float(max(1, leaveOneOut.count))
        return min(VoiceprintProfile.maxAllowedDistance, max(VoiceprintProfile.minMaxDistance, average * 1.12))
    }

    private func medianPitch(of group: [VoiceprintFeatures]) -> (value: Float, present: Bool) {
        let pitches = group.filter(\.hasPitch).map(\.medianLogF0).sorted()
        guard !pitches.isEmpty else { return (0, false) }
        return (pitches[pitches.count / 2], true)
    }
}

public enum VoiceprintVerifier {
    public static func verify(
        samples: [Float],
        sampleRate: Double,
        against profile: VoiceprintProfile
    ) -> VoiceprintVerification {
        guard let features = VoiceprintExtractor.extract(from: samples, sampleRate: sampleRate) else {
            return .insufficientAudio
        }
        let dist = VoiceprintExtractor.distance(
            of: features,
            toCodebook: profile.codebook,
            mean: profile.mean,
            medianLogF0: profile.medianLogF0,
            hasPitch: profile.hasPitch
        )
        let ratio = Double(dist / max(0.01, profile.maxDistance))
        let score = Float(exp(-0.5 * ratio * ratio))
        return dist <= profile.maxDistance ? .verified(score: score) : .unverified(score: score)
    }
}
