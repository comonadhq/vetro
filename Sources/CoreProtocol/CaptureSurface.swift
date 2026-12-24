import Foundation

public struct ViewportPixels: Equatable, Sendable {
    public static let minDimension: UInt32 = 1
    public static let maxDimension: UInt32 = 16384
    public static let defaultFallback = ViewportPixels(uncheckedWidth: 1920, uncheckedHeight: 1200)

    public let width: UInt32
    public let height: UInt32

    public init(width: UInt32, height: UInt32) throws(ProtocolError) {
        guard width >= Self.minDimension,
              height >= Self.minDimension,
              width <= Self.maxDimension,
              height <= Self.maxDimension
        else {
            throw .valueOutOfRange("viewport pixels")
        }
        self.width = width
        self.height = height
    }

    private init(uncheckedWidth: UInt32, uncheckedHeight: UInt32) {
        width = uncheckedWidth
        height = uncheckedHeight
    }
}

public enum DisplayAspect: UInt8, CaseIterable, Equatable, Sendable {
    case viewport = 0
    case retina16by10 = 1
}

public struct VirtualDisplayRequest: Equatable, Sendable {
    public let viewport: ViewportPixels
    public let aspect: DisplayAspect

    public init(viewport: ViewportPixels, aspect: DisplayAspect) {
        self.viewport = viewport
        self.aspect = aspect
    }
}

public struct RetinaDisplayMode: Equatable, Sendable {
    public static let maxPixelWidth: UInt32 = 5120
    public static let maxPixelHeight: UInt32 = 3200
    private static let minShortSide = 480.0
    private static let minLongSide = 640.0
    private static let minSide: UInt32 = 320

    public let pointWidth: UInt32
    public let pointHeight: UInt32

    public var pixelWidth: UInt32 {
        pointWidth * 2
    }

    public var pixelHeight: UInt32 {
        pointHeight * 2
    }

    public var refreshRateHz: Double {
        60
    }

    public init(pointWidth: UInt32, pointHeight: UInt32) {
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
    }

    public static func resolve(_ request: VirtualDisplayRequest) -> Self {
        let wanted = request.aspect == .retina16by10
            ? (width: 1920.0, height: 1200.0)
            : (width: Double(request.viewport.width) / 2, height: Double(request.viewport.height) / 2)
        let grow = max(
            1,
            minShortSide / min(wanted.width, wanted.height),
            minLongSide / max(wanted.width, wanted.height)
        )
        let shrink = min(
            1,
            Double(maxPixelWidth) / 2 / (wanted.width * grow),
            Double(maxPixelHeight) / 2 / (wanted.height * grow)
        )
        return Self(
            pointWidth: evenPoints(wanted.width * grow * shrink),
            pointHeight: evenPoints(wanted.height * grow * shrink)
        )
    }

    private static func evenPoints(_ value: Double) -> UInt32 {
        max(minSide, UInt32((value / 2).rounded()) * 2)
    }
}

public struct WindowIdentity: Equatable, Hashable, Sendable {
    public let windowID: UInt32
    public let ownerPID: Int32
    public let catalogRevision: UInt64

    public init(windowID: UInt32, ownerPID: Int32, catalogRevision: UInt64) throws(ProtocolError) {
        guard windowID > 0 else {
            throw .valueOutOfRange("window ID must be positive")
        }
        guard ownerPID > 0 else {
            throw .valueOutOfRange("window owner PID must be positive")
        }
        guard catalogRevision > 0 else {
            throw .valueOutOfRange("catalog revision must be positive")
        }
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.catalogRevision = catalogRevision
    }
}

public enum WindowAvailability: UInt8, CaseIterable, Equatable, Sendable {
    case visible = 1
    case minimized = 2
    case unavailable = 3
}

public struct WindowDescriptor: Equatable, Sendable {
    public static let maxTitleBytes = 256
    public static let maxApplicationNameBytes = 128
    public static let maxBundleIDBytes = 256

    public let identity: WindowIdentity
    public let title: String
    public let applicationName: String
    public let bundleID: String?
    public let availability: WindowAvailability

    public init(
        identity: WindowIdentity,
        title: String,
        applicationName: String,
        bundleID: String?,
        availability: WindowAvailability
    ) throws(ProtocolError) {
        guard title.utf8.count <= Self.maxTitleBytes,
              applicationName.utf8.count <= Self.maxApplicationNameBytes,
              (bundleID?.utf8.count ?? 0) <= Self.maxBundleIDBytes
        else {
            throw .valueOutOfRange("window text")
        }
        self.identity = identity
        self.title = title
        self.applicationName = applicationName
        self.bundleID = bundleID
        self.availability = availability
    }
}

public enum CaptureTarget: Equatable, Sendable {
    case display(UInt32)
    case window(WindowIdentity)
    case virtualDisplay(VirtualDisplayRequest)
}

public struct RevisionCounter: Equatable, Sendable {
    public private(set) var current: UInt64
    public private(set) var isExhausted: Bool

    public init(startingAt initial: UInt64 = 0) {
        current = initial
        isExhausted = false
    }

    public mutating func next() throws(ProtocolError) -> UInt64 {
        guard !isExhausted, current < UInt64.max else {
            isExhausted = true
            throw .valueOutOfRange("revision counter exhausted")
        }
        current += 1
        return current
    }
}

public struct SurfaceToken: Equatable, Hashable, Sendable {
    public let sessionID: UUID
    public let revision: UInt64

    public init(sessionID: UUID, revision: UInt64) throws(ProtocolError) {
        guard revision > 0 else {
            throw .valueOutOfRange("surface revision must be positive")
        }
        self.sessionID = sessionID
        self.revision = revision
    }
}

public struct SurfaceInput: Equatable, Sendable {
    public let surfaceRevision: UInt64
    public let event: InputEvent

    public init(surfaceRevision: UInt64, event: InputEvent) throws(ProtocolError) {
        guard surfaceRevision > 0 else {
            throw .valueOutOfRange("surface revision must be positive")
        }
        self.surfaceRevision = surfaceRevision
        self.event = event
    }

    public func encode() throws(ProtocolError) -> Data {
        let eventBytes = try event.encode()
        var writer = BinaryWriter(capacity: 8 + eventBytes.count)
        writer.writeUInt64(surfaceRevision)
        writer.writeRawBytes(eventBytes)
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        guard data.count >= 9 else {
            throw .truncatedFrame
        }
        var reader = BinaryReader(data.prefix(8))
        let revision = try reader.readUInt64()
        let event = try InputEvent.decode(Data(data.dropFirst(8)))
        return try Self(surfaceRevision: revision, event: event)
    }
}

public enum SurfaceUnavailableReason: UInt8, CaseIterable, Equatable, Sendable {
    case noDisplays = 1
    case screenRecordingDenied = 2
    case captureFailed = 3
    case windowClosed = 4
    case windowMinimized = 5
    case revisionExhausted = 6
    case virtualDisplayUnavailable = 7
}

public enum SurfaceRejectionReason: UInt8, CaseIterable, Equatable, Sendable {
    case viewOnlyBlocked = 1
    case displayNotFound = 2
    case staleWindowCatalog = 3
    case windowUnavailable = 4
    case virtualDisplayUnavailable = 5
    case modeApplyRejected = 6
    case captureFailed = 7
    case revisionExhausted = 8
}

public struct DisplaySurfaceInfo: Equatable, Sendable {
    public let displayID: UInt32
    public let isVirtual: Bool
    public let aspect: DisplayAspect?
    public let width: UInt16
    public let height: UInt16
    public let scaleFactor: UInt8

    public init(
        displayID: UInt32,
        isVirtual: Bool,
        aspect: DisplayAspect?,
        width: UInt16,
        height: UInt16,
        scaleFactor: UInt8
    ) throws(ProtocolError) {
        guard width > 0, height > 0 else {
            throw .valueOutOfRange("surface dimensions must be positive")
        }
        self.displayID = displayID
        self.isVirtual = isVirtual
        self.aspect = aspect
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
    }
}

public struct WindowSurfaceInfo: Equatable, Sendable {
    public let identity: WindowIdentity
    public let title: String
    public let applicationName: String
    public let width: UInt16
    public let height: UInt16
    public let scaleFactor: UInt8

    public init(
        identity: WindowIdentity,
        title: String,
        applicationName: String,
        width: UInt16,
        height: UInt16,
        scaleFactor: UInt8
    ) throws(ProtocolError) {
        guard width > 0, height > 0 else {
            throw .valueOutOfRange("surface dimensions must be positive")
        }
        guard title.utf8.count <= WindowDescriptor.maxTitleBytes,
              applicationName.utf8.count <= WindowDescriptor.maxApplicationNameBytes
        else {
            throw .valueOutOfRange("window text")
        }
        self.identity = identity
        self.title = title
        self.applicationName = applicationName
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
    }
}

public enum SurfaceDescriptor: Equatable, Sendable {
    case display(DisplaySurfaceInfo)
    case window(WindowSurfaceInfo)
    case unavailable(SurfaceUnavailableReason)
}

public struct SurfaceOutcome: Equatable, Sendable {
    public let requestID: UUID?
    public let surfaceRevision: UInt64
    public let surface: SurfaceDescriptor
    public let rejection: SurfaceRejectionReason?

    public init(
        requestID: UUID?,
        surfaceRevision: UInt64,
        surface: SurfaceDescriptor,
        rejection: SurfaceRejectionReason? = nil
    ) throws(ProtocolError) {
        switch surface {
        case .unavailable:
            guard surfaceRevision == 0 else {
                throw .valueOutOfRange("unavailable surface must use revision 0")
            }
        case .display, .window:
            guard surfaceRevision > 0 else {
                throw .valueOutOfRange("active surface revision must be positive")
            }
        }
        self.requestID = requestID
        self.surfaceRevision = surfaceRevision
        self.surface = surface
        self.rejection = rejection
    }

    public static func unavailable(
        _ reason: SurfaceUnavailableReason,
        requestID: UUID? = nil,
        rejection: SurfaceRejectionReason? = nil
    ) -> Self {
        Self(uncheckedRequestID: requestID, surfaceRevision: 0, surface: .unavailable(reason), rejection: rejection)
    }

    private init(
        uncheckedRequestID: UUID?,
        surfaceRevision: UInt64,
        surface: SurfaceDescriptor,
        rejection: SurfaceRejectionReason?
    ) {
        requestID = uncheckedRequestID
        self.surfaceRevision = surfaceRevision
        self.surface = surface
        self.rejection = rejection
    }
}
