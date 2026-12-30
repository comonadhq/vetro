import Foundation

public struct VoiceprintFeatures: Equatable, Sendable {
    public static let cepstralCount = 19
    public static let dimensions = 20

    public let frames: [[Float]]
    public let mean: [Float]
    public let medianLogF0: Float
    public let hasPitch: Bool
}

public struct VoiceprintProfile: Equatable, Codable, Sendable {
    public static let currentVersion = 2
    public static let codebookSize = 16
    public static let defaultMaxDistance: Float = 1.38
    public static let minMaxDistance: Float = 1.05
    public static let maxAllowedDistance: Float = 1.50

    public let version: Int
    public let codebook: [[Float]]
    public let mean: [Float]
    public let medianLogF0: Float
    public let hasPitch: Bool
    public let maxDistance: Float
    public let createdAt: Date

    public init?(
        codebook: [[Float]],
        mean: [Float],
        medianLogF0: Float,
        hasPitch: Bool,
        maxDistance: Float = VoiceprintProfile.defaultMaxDistance,
        createdAt: Date = .now
    ) {
        let dims = VoiceprintFeatures.dimensions
        guard !codebook.isEmpty, codebook.count <= Self.codebookSize,
              mean.count == dims, mean.allSatisfy(\.isFinite),
              medianLogF0.isFinite, maxDistance.isFinite,
              codebook.allSatisfy({ $0.count == dims && $0.allSatisfy(\.isFinite) }) else {
            return nil
        }
        version = Self.currentVersion
        self.codebook = codebook
        self.mean = mean
        self.medianLogF0 = medianLogF0
        self.hasPitch = hasPitch
        self.maxDistance = min(Self.maxAllowedDistance, max(Self.minMaxDistance, maxDistance))
        self.createdAt = createdAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        let codebook = try container.decode([[Float]].self, forKey: .codebook)
        let mean = try container.decode([Float].self, forKey: .mean)
        let medianLogF0 = try container.decode(Float.self, forKey: .medianLogF0)
        let hasPitch = try container.decode(Bool.self, forKey: .hasPitch)
        let maxDistance = try container.decode(Float.self, forKey: .maxDistance)
        let createdAt = try container.decode(Date.self, forKey: .createdAt)
        guard version == Self.currentVersion,
              let valid = Self(
                  codebook: codebook,
                  mean: mean,
                  medianLogF0: medianLogF0,
                  hasPitch: hasPitch,
                  maxDistance: maxDistance,
                  createdAt: createdAt
              ) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Invalid voiceprint profile."
            ))
        }
        self = valid
    }
}

public enum VoiceprintVerification: Equatable, Sendable {
    case verified(score: Float)
    case unverified(score: Float)
    case insufficientAudio

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }
}

public enum VoiceprintExtractor {
    private static let minSampleRate: Double = 8000
    private static let maxSampleRate: Double = 96000
    private static let minFrames = 6
    private static let melBands = 30
    private static let pitchScale = 8.0
    private static let preEmphasis = 0.97

    public static func extract(from samples: [Float], sampleRate: Double) -> VoiceprintFeatures? {
        guard sampleRate >= minSampleRate, sampleRate <= maxSampleRate,
              samples.allSatisfy(\.isFinite) else { return nil }
        let fftSize = sampleRate >= 32000 ? 1024 : 512
        let frameSize = min(fftSize, max(256, Int(sampleRate * 0.028)))
        let hopSize = max(80, Int(sampleRate * 0.010))
        guard samples.count >= frameSize else { return nil }

        let energyGate = computeEnergyGate(samples, frameSize: frameSize, hopSize: hopSize)
        let filters = makeMelFilters(numBands: melBands, fftSize: fftSize, sampleRate: sampleRate)
        let dct = makeDCTMatrix(numCep: VoiceprintFeatures.cepstralCount, numBands: melBands)
        let hann = (0 ..< frameSize).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(frameSize - 1)) }

        var voiced: [[Float]] = []
        var fallback: [[Float]] = []
        var logF0s: [Double] = []
        var pos = 0
        while pos + frameSize <= samples.count {
            let (raw, rms) = sliceFrame(samples, start: pos, count: frameSize)
            if rms >= energyGate {
                var cep = computeMFCC(raw, hann: hann, fftSize: fftSize, filters: filters, dct: dct)
                if let f0 = estimatePitch(raw, sampleRate: sampleRate) {
                    let lf0 = log2(f0 / 150.0)
                    cep.append(Float(lf0 * pitchScale))
                    voiced.append(cep)
                    logF0s.append(lf0)
                } else {
                    cep.append(0)
                    fallback.append(cep)
                }
            }
            pos += hopSize
        }

        let chosen = voiced.count >= minFrames ? voiced : fallback
        guard chosen.count >= minFrames else { return nil }
        let sortedF0 = logF0s.sorted()
        let medianF0 = sortedF0.isEmpty ? 0.0 : sortedF0[sortedF0.count / 2]
        return VoiceprintFeatures(
            frames: chosen,
            mean: meanVector(of: chosen),
            medianLogF0: Float(medianF0),
            hasPitch: !sortedF0.isEmpty
        )
    }

    static func meanVector(of frames: [[Float]]) -> [Float] {
        let dims = VoiceprintFeatures.dimensions
        guard !frames.isEmpty else { return [Float](repeating: 0, count: dims) }
        var sum = [Double](repeating: 0, count: dims)
        for frame in frames {
            for idx in 0 ..< dims { sum[idx] += Double(frame[idx]) }
        }
        let inv = 1.0 / Double(frames.count)
        return sum.map { Float($0 * inv) }
    }

    static func buildCodebook(from frames: [[Float]], size: Int = VoiceprintProfile.codebookSize) -> [[Float]] {
        guard frames.count > size else { return frames }
        let dims = VoiceprintFeatures.dimensions
        var centers = (0 ..< size).map { frames[($0 * frames.count) / size] }
        for _ in 0 ..< 12 {
            var sums = [[Double]](repeating: [Double](repeating: 0, count: dims), count: size)
            var counts = [Int](repeating: 0, count: size)
            for frame in frames {
                let best = nearestCenter(to: frame, in: centers)
                counts[best] += 1
                for idx in 0 ..< dims { sums[best][idx] += Double(frame[idx]) }
            }
            for cluster in 0 ..< size where counts[cluster] > 0 {
                let inv = 1.0 / Double(counts[cluster])
                centers[cluster] = sums[cluster].map { Float($0 * inv) }
            }
        }
        return centers
    }

    static func distance(
        of features: VoiceprintFeatures,
        toCodebook codebook: [[Float]],
        mean: [Float],
        medianLogF0: Float,
        hasPitch: Bool
    ) -> Float {
        let dims = Double(VoiceprintFeatures.dimensions)
        var frameDists: [Double] = []
        frameDists.reserveCapacity(features.frames.count)
        for frame in features.frames {
            var best = Double.infinity
            for center in codebook {
                let dist = squaredDistance(frame, center)
                if dist < best { best = dist }
            }
            frameDists.append(sqrt(best / dims))
        }
        frameDists.sort()
        let keep = max(1, Int(Double(frameDists.count) * 0.85))
        let codebookMean = frameDists.prefix(keep).reduce(0, +) / Double(keep)
        let globalMean = sqrt(squaredDistance(features.mean, mean) / dims)
        let f0Diff: Double = if features.hasPitch, hasPitch {
            abs(Double(features.medianLogF0) - Double(medianLogF0))
        } else {
            features.hasPitch == hasPitch ? 0.0 : 0.5
        }
        return Float(0.65 * codebookMean + 0.35 * globalMean + 1.2 * f0Diff)
    }

    private static func nearestCenter(to frame: [Float], in centers: [[Float]]) -> Int {
        var best = (index: 0, dist: Double.infinity)
        for (idx, center) in centers.enumerated() {
            let dist = squaredDistance(frame, center)
            if dist < best.dist { best = (idx, dist) }
        }
        return best.index
    }

    private static func squaredDistance(_ lhs: [Float], _ rhs: [Float]) -> Double {
        zip(lhs, rhs).reduce(0.0) { acc, pair in
            let diff = Double(pair.0) - Double(pair.1)
            return acc + diff * diff
        }
    }

    private static func computeEnergyGate(_ samples: [Float], frameSize: Int, hopSize: Int) -> Double {
        var peakRMS = 0.0
        var pos = 0
        while pos + frameSize <= samples.count {
            var energy = 0.0
            for idx in 0 ..< frameSize {
                let val = Double(samples[pos + idx])
                energy += val * val
            }
            peakRMS = max(peakRMS, sqrt(energy / Double(frameSize)))
            pos += hopSize
        }
        return max(0.008, peakRMS * 0.12)
    }

    private static func sliceFrame(_ samples: [Float], start: Int, count: Int) -> ([Double], Double) {
        var raw = [Double](repeating: 0, count: count)
        var energy = 0.0
        for idx in 0 ..< count {
            let val = Double(samples[start + idx])
            raw[idx] = val
            energy += val * val
        }
        return (raw, sqrt(energy / Double(count)))
    }

    private static func computeMFCC(
        _ raw: [Double], hann: [Double], fftSize: Int, filters: [[Double]], dct: [[Double]]
    ) -> [Float] {
        var padded = [Double](repeating: 0, count: fftSize)
        padded[0] = raw[0] * hann[0]
        for idx in 1 ..< raw.count { padded[idx] = (raw[idx] - preEmphasis * raw[idx - 1]) * hann[idx] }
        let power = fftPower(padded)
        let logMel = filters.map { weights -> Double in
            var sum = 0.0
            for bin in power.indices where weights[bin] > 0 { sum += weights[bin] * power[bin] }
            return log(max(sum, 1e-10))
        }
        return dct.map { row in Float(zip(row, logMel).reduce(0.0) { $0 + $1.0 * $1.1 }) }
    }

    private static func makeDCTMatrix(numCep: Int, numBands: Int) -> [[Double]] {
        let scale = sqrt(2.0 / Double(numBands))
        return (1 ... numCep).map { coeff in
            (0 ..< numBands).map { band in
                scale * cos(Double.pi * Double(coeff) * (Double(band) + 0.5) / Double(numBands))
            }
        }
    }

    private static func makeMelFilters(numBands: Int, fftSize: Int, sampleRate: Double) -> [[Double]] {
        let lowMel = 2595.0 * log10(1.0 + 80.0 / 700.0)
        let highHz = min(7600.0, sampleRate * 0.48)
        let highMel = 2595.0 * log10(1.0 + highHz / 700.0)
        let melPoints = (0 ... (numBands + 1)).map {
            lowMel + Double($0) * (highMel - lowMel) / Double(numBands + 1)
        }
        let binPoints = melPoints.map { mel -> Int in
            let hz = 700.0 * (pow(10.0, mel / 2595.0) - 1.0)
            return min(fftSize / 2, max(0, Int(floor(Double(fftSize + 1) * hz / sampleRate))))
        }
        let bins = fftSize / 2 + 1
        var filters = [[Double]](repeating: [Double](repeating: 0, count: bins), count: numBands)
        for band in 0 ..< numBands {
            let left = binPoints[band]
            let center = binPoints[band + 1]
            let right = binPoints[band + 2]
            if center > left {
                for bin in left ..< center { filters[band][bin] = Double(bin - left) / Double(center - left) }
            }
            if right > center {
                for bin in center ..< right { filters[band][bin] = Double(right - bin) / Double(right - center) }
            }
            if center == left, center == right, center < bins { filters[band][center] = 1.0 }
        }
        return filters
    }

    private static func estimatePitch(_ raw: [Double], sampleRate: Double) -> Double? {
        let count = raw.count
        let mean = raw.reduce(0, +) / Double(count)
        let centered = raw.map { $0 - mean }
        let minLag = max(8, Int(sampleRate / 420.0))
        let maxLag = min(count / 2 - 1, Int(sampleRate / 65.0))
        guard maxLag > minLag else { return nil }
        var nsdf = [Double](repeating: 0, count: maxLag + 1)
        var globalMax = -1.0
        for lag in minLag ... maxLag {
            var acf = 0.0
            var energy = 0.0
            for idx in 0 ..< (count - lag) {
                let first = centered[idx]
                let second = centered[idx + lag]
                acf += first * second
                energy += first * first + second * second
            }
            let value = energy > 1e-12 ? (2.0 * acf / energy) : 0.0
            nsdf[lag] = value
            if value > globalMax { globalMax = value }
        }
        guard globalMax >= 0.40 else { return nil }
        let peakFloor = globalMax * 0.85
        for lag in (minLag + 1) ..< maxLag
            where nsdf[lag] >= peakFloor && nsdf[lag] >= nsdf[lag - 1] && nsdf[lag] >= nsdf[lag + 1] {
            return sampleRate / Double(lag)
        }
        return nil
    }

    private static func fftPower(_ frame: [Double]) -> [Double] {
        let count = frame.count
        var real = frame
        var imag = [Double](repeating: 0, count: count)
        var rev = 0
        for idx in 1 ..< count {
            var bit = count >> 1
            while (rev & bit) != 0 { rev ^= bit
                bit >>= 1
            }
            rev ^= bit
            if idx < rev {
                real.swapAt(idx, rev)
                imag.swapAt(idx, rev)
            }
        }
        var length = 2
        while length <= count {
            let angle = -2.0 * Double.pi / Double(length)
            let wlenR = cos(angle)
            let wlenI = sin(angle)
            var start = 0
            while start < count {
                var wR = 1.0
                var wI = 0.0
                let half = length / 2
                for step in 0 ..< half {
                    let uR = real[start + step]
                    let uI = imag[start + step]
                    let vR = real[start + step + half] * wR - imag[start + step + half] * wI
                    let vI = real[start + step + half] * wI + imag[start + step + half] * wR
                    real[start + step] = uR + vR
                    imag[start + step] = uI + vI
                    real[start + step + half] = uR - vR
                    imag[start + step + half] = uI - vI
                    let nextR = wR * wlenR - wI * wlenI
                    wI = wR * wlenI + wI * wlenR
                    wR = nextR
                }
                start += length
            }
            length <<= 1
        }
        return (0 ... (count / 2)).map { (real[$0] * real[$0] + imag[$0] * imag[$0]) / Double(count) }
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
