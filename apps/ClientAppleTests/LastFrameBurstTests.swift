import AVFoundation
import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Last frame of a burst", .serialized, .timeLimit(.minutes(2)))
struct LastFrameBurstTests {
    private static let burstCount = 20
    private static let burstSize = 12

    @Test(
        "A busy phone keeps the last frame of each burst [control:client-video-burst-last-frame]",
        .enabled(if: FullRun.isOn),
        arguments: [VideoCodec.hevc, VideoCodec.h264]
    )
    func lastFrameOfEachBurstStays(codec: VideoCodec) async throws {
        let packets = try TestVideoEncoderHelper.encodeStreamPackets(
            codec: codec,
            frameCount: 1 + Self.burstCount * Self.burstSize
        ) { index in
            let (burst, position) = index.quotientAndRemainder(dividingBy: Self.burstSize)
            guard position == 0 else { return UInt8(64 + 8 * position) }
            return burst.isMultiple(of: 2) ? 8 : 248
        }
        let frames = try packets.map { try WireFrame(channel: .video, payload: $0.encode()) }
        let renderer = HardwareVideoRenderer()
        let phone = try await SessionPhone.start(doubles: SessionPhoneDoubles(videoRenderer: renderer))
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
        let welcome = WelcomePayload(
            hostName: phone.studio.hostName, displays: [display], inputEnabled: true, features: .v1Baseline
        )
        let surface = try makeDisplayInfo(id: display.id, width: display.width, height: display.height)
        try phone.shelf.answerNext(with: [
            WireFrame(channel: .control, payload: ControlMessage.welcome(welcome).encode()),
            TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: surface),
            #require(frames.first)
        ])
        do {
            try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)) { window in
                let view = VideoDisplaySurfaceView(renderer: renderer, cursorState: PredictedCursorState())
                let host = UIHostingController(rootView: view)
                host.safeAreaRegions = []
                window.rootViewController = host
                window.makeKeyAndVisible()
                window.layoutIfNeeded()
                try await phone.store.connect(to: phone.studio)
                try await checkBursts(frames, on: renderer, transport: #require(phone.shelf.last))
            }
        } catch {
            await phone.stop()
            throw error
        }
        await phone.stop()
    }

    private func checkBursts(
        _ frames: [WireFrame],
        on renderer: HardwareVideoRenderer,
        transport: ScriptedDisplayFocusTransport
    ) async throws {
        try await waitForClientCondition(timeout: .seconds(5), label: "the initial dark picture") {
            Self.lastPicture(on: renderer) == .dark
        }
        try #require(Self.lastPicture(on: renderer) == .dark)
        let load = ProcessorLoad()
        defer { load.stop() }
        for burst in 1 ... Self.burstCount {
            let last = burst * Self.burstSize
            let expected: Picture = burst.isMultiple(of: 2) ? .dark : .bright
            await transport.enqueueInbound(Array(frames[(last - Self.burstSize + 1) ... last]))
            try await waitForClientCondition(timeout: .seconds(5), label: "last picture in burst \(burst)") {
                renderer.lastSequence == UInt64(last) && Self.lastPicture(on: renderer) == expected
            }
            try #require(renderer.lastSequence == UInt64(last))
            try await Task.sleep(for: .milliseconds(100))
            try #require(Self.lastPicture(on: renderer) == expected, "Burst \(burst)")
        }
        #expect(renderer.renderedFrameCount == frames.count)
    }

    private enum Picture: Equatable {
        case dark, bright, intermediate
    }

    private static func lastPicture(on renderer: HardwareVideoRenderer) -> Picture? {
        guard let buffer = renderer.displayLayer?.sampleBufferRenderer.displayedPixelBuffer(),
              let luma = TestVideoEncoderHelper.sampleCenterLuma(from: buffer)
        else { return nil }
        if luma <= 40 { return .dark }
        if luma >= 200 { return .bright }
        return .intermediate
    }
}

private final class ProcessorLoad: Sendable {
    private let stopped = Atomic<Bool>(false)

    init() {
        let count = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 4))
        for _ in 0 ..< count {
            let thread = Thread { [self] in
                while stopped.load(ordering: .relaxed) == false {}
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    func stop() {
        stopped.store(true, ordering: .relaxed)
    }
}
