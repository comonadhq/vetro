import ApplicationServices
import CoreProtocol
import Synchronization
import Testing
@testable import AccessibilityReader

@Suite("One Question About a Point")
struct PointKindReaderTests {
    @Test("The walk ends at the first part that decides the kind [control:point-kind-walk]")
    func walkGivesTheKind() async {
        let port = FakePoints(chain: ["AXTextArea", "AXScrollArea", "AXWindow"])
        #expect(await PointKindReader(port: port).kind(of: .display) == .text)
        #expect(port.readCount == 2)
        let slider = FakePoints(chain: ["AXSlider", "AXGroup", "AXWebArea"], readTime: .milliseconds(49))
        #expect(await PointKindReader(port: slider).kind(of: .display) == .movable)
        #expect(slider.readCount == 1)

        let selected = FakePoints(chain: ["AXTextArea", "AXScrollArea"], selectedLevel: 0)
        #expect(await PointKindReader(port: selected).kind(of: .display) == .selected)
        let page = FakePoints(chain: ["AXStaticText", "AXWebArea"], selectedLevel: 0)
        #expect(await PointKindReader(port: page).kind(of: .display) == .page)
        #expect(await PointKindReader(port: FakePoints(chain: [])).kind(of: .display) == .unknown)
    }

    @Test("A slow app, a loop or an error gives no known kind [control:point-kind-slow]")
    func slowAppGivesUnknown() async {
        let slow = FakePoints(chain: ["AXGroup", "AXGroup", "AXGroup", "AXSlider"], readTime: .milliseconds(20))
        #expect(await PointKindReader(port: slow).kind(of: .display) == .unknown)
        #expect(slow.readCount == 3)

        let loop = FakePoints(chain: ["AXGroup", "AXGroup"], isLoop: true)
        #expect(await PointKindReader(port: loop).kind(of: .display) == .unknown)
        #expect(loop.readCount == PointKindRules.maxLevels)

        let silent = FakePoints(chain: ["AXGroup", "AXSlider"], failure: .noAnswer)
        #expect(await PointKindReader(port: silent).kind(of: .display) == .unknown)
    }

    @Test("A page that is not ready gets a better kind later [control:point-kind-ready]")
    func pageGetsABetterKind() async {
        for (missingReads, kind, reads) in [(3, PointKind?.some(.text), 4), (100, nil, 23)] {
            let port = FakePoints(chain: ["AXTextArea"], missingReads: missingReads)
            #expect(await PointKindReader(port: port).betterKind(of: .display) == kind)
            #expect(port.readCount == reads)
        }
        let canvas = FakePoints(chain: [])
        #expect(await PointKindReader(port: canvas).betterKind(of: .display) == nil)
        let hanging = FakePoints(chain: ["AXSlider"], failure: .noAnswer)
        #expect(await PointKindReader(port: hanging).betterKind(of: .display) == nil)
        #expect((canvas.restCount, hanging.restCount) == (1, 1))
    }

    @Test("Another window on top of the shown one gets no answer [control:point-kind-owner]")
    func coveredWindowGetsNoAnswer() async {
        let port = FakePoints(chain: ["AXSlider"], processID: 7)
        #expect(await PointKindReader(port: port).kind(of: .window(owner: 7)) == .movable)
        #expect(await PointKindReader(port: port).kind(of: .window(owner: 8)) == nil)

        let covered = PointTarget(point: .zero, shownWindowOwner: 7, isShown: { false })
        let before = port.readCount
        #expect(await PointKindReader(port: port).kind(of: covered) == nil)
        #expect(port.readCount == before)
    }

    @Test("A newer question ends the older one [control:point-kind-cancel]")
    func newerQuestionEndsTheOlderOne() async {
        let port = FakePoints(chain: ["AXGroup", "AXGroup", "AXSlider"], cancelsAtRead: 1)
        let task = Task { await PointKindReader(port: port).kind(of: .display) }
        #expect(await task.value == nil)
        #expect(port.readCount == 1)
    }
}

private extension PointTarget {
    static let display = Self(point: .zero, shownWindowOwner: nil, isShown: { true })

    static func window(owner: Int32) -> Self {
        Self(point: .zero, shownWindowOwner: owner, isShown: { true })
    }
}

private final class FakePoints: PointElementPort {
    private let chain: [String]
    private let elements: [AccessibilityElement]
    private let selectedLevel: Int?
    private let processID: Int32
    private let readTime: Duration
    private let isLoop: Bool
    private let failure: AccessibilityFailure?
    private let cancelsAtRead: Int?
    private let missingReads: Int
    private let state = Mutex(State())

    private struct State {
        var clock = ContinuousClock.now
        var reads = 0
        var rests = 0
    }

    init(
        chain: [String],
        selectedLevel: Int? = nil,
        processID: Int32 = 1,
        readTime: Duration = .zero,
        isLoop: Bool = false,
        failure: AccessibilityFailure? = nil,
        cancelsAtRead: Int? = nil,
        missingReads: Int = 0
    ) {
        self.chain = chain
        elements = chain.indices.map { AccessibilityElement(AXUIElementCreateApplication(pid_t(9000 + $0))) }
        self.selectedLevel = selectedLevel
        self.processID = processID
        self.readTime = readTime
        self.isLoop = isLoop
        self.failure = failure
        self.cancelsAtRead = cancelsAtRead
        self.missingReads = missingReads
    }

    var now: ContinuousClock.Instant {
        state.withLock { $0.clock }
    }

    var readCount: Int {
        state.withLock { $0.reads }
    }

    var restCount: Int {
        state.withLock { $0.rests }
    }

    func rest() async {
        state.withLock { state in
            state.clock += .milliseconds(20)
            state.rests += 1
        }
    }

    func element(at _: CGPoint, owner _: Int32?) throws(AccessibilityFailure) -> AccessibilityElement? {
        elements.first
    }

    func foundPoint(_ element: AccessibilityElement, at _: CGPoint) throws(AccessibilityFailure) -> FoundPoint {
        if let failure {
            throw failure
        }
        let reads = state.withLock { state in
            state.clock += readTime
            state.reads += 1
            return state.reads
        }
        guard reads > missingReads else {
            throw .gone
        }
        if reads == cancelsAtRead {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        guard let level = elements.firstIndex(of: element) else {
            throw .gone
        }
        let next = level + 1 < elements.count ? elements[level + 1] : isLoop ? elements[0] : nil
        return FoundPoint(
            part: PointPart(role: chain[level]),
            processID: processID,
            parent: next,
            isSelected: level == selectedLevel
        )
    }
}
