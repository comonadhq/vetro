import CoreProtocol
import Foundation
import Synchronization

public struct ASCIICapableKeystroke: Equatable, Hashable, Sendable {
    public let hidUsage: UInt8
    public let hidModifiers: UInt8
    public let isDeadKey: Bool

    public init(hidUsage: UInt8, hidModifiers: UInt8 = 0, isDeadKey: Bool = false) {
        self.hidUsage = hidUsage
        self.hidModifiers = hidModifiers
        self.isDeadKey = isDeadKey
    }
}

public struct ASCIICapableLayoutMap: Equatable, Sendable {
    private let entries: [UnicodeScalar: ASCIICapableKeystroke]

    public init(entries: [UnicodeScalar: ASCIICapableKeystroke]) {
        self.entries = entries
    }

    public func keystroke(for scalar: UnicodeScalar) -> ASCIICapableKeystroke? {
        entries[scalar]
    }
}

#if os(macOS)
    import Carbon.HIToolbox

    private struct LayoutObserverToken: @unchecked Sendable {
        let token: any NSObjectProtocol
    }

    public final class ASCIICapableLayoutSnapshot: Sendable {
        private let current: Mutex<ASCIICapableLayoutMap>
        private let currentKeys: Mutex<MacKeyLayout>
        private let observer: Mutex<LayoutObserverToken?>
        @MainActor private var follower: (@MainActor (MacKeyLayout) -> Void)?

        @MainActor
        public init(observeSystemChanges: Bool = true) {
            current = Mutex(ASCIICapableLayoutMap.currentSystem())
            currentKeys = Mutex(MacKeyLayout.currentSystem())
            observer = Mutex(nil)
            if observeSystemChanges {
                let rawToken = DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.refresh()
                    }
                }
                let wrapped = LayoutObserverToken(token: rawToken)
                observer.withLock { $0 = wrapped }
            }
        }

        deinit {
            if let wrapped = observer.withLock({ active -> LayoutObserverToken? in
                let saved = active
                active = nil
                return saved
            }) {
                DistributedNotificationCenter.default().removeObserver(wrapped.token)
            }
        }

        public var map: ASCIICapableLayoutMap {
            current.withLock(\.self)
        }

        public var keyLayout: MacKeyLayout {
            currentKeys.withLock(\.self)
        }

        @MainActor
        public func refresh() {
            let updated = ASCIICapableLayoutMap.currentSystem()
            current.withLock { $0 = updated }
            let updatedKeys = MacKeyLayout.currentSystem()
            currentKeys.withLock { $0 = updatedKeys }
            follower?(updatedKeys)
        }

        @MainActor
        public func follow(_ use: @escaping @MainActor (MacKeyLayout) -> Void) {
            follower = use
            use(keyLayout)
        }
    }

    public extension ASCIICapableLayoutMap {
        @MainActor
        static func currentSystem() -> Self {
            guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
                  let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
            else {
                return Self(entries: [:])
            }
            let data = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data
            return fromUCKeyboardLayoutData(data, keyboardType: UInt32(LMGetKbdType()))
        }

        static func fromUCKeyboardLayoutData(_ data: Data, keyboardType: UInt32) -> Self {
            let reader = KeyLayoutReader(data: data, keyboardType: keyboardType)
            let keys = ([[], .shift, .option, [.shift, .option]] as [KeyModifiers]).flatMap { modifiers in
                reader.keys(at: typingScancodes, with: modifiers)
            }
            return Self(entries: MacKeyLayout.firstKeys(keys).compactMapValues { press in
                KeyboardReport.hidUsage(forMacScancode: press.scancode).map { usage in
                    ASCIICapableKeystroke(
                        hidUsage: usage,
                        hidModifiers: KeyboardReport.hidModifiers(for: press.modifiers),
                        isDeadKey: press.isDeadKey
                    )
                }
            })
        }

        private static var typingScancodes: [UInt16] {
            (UInt16(0) ..< 128).filter { scancode in
                KeyboardReport.hidUsage(forMacScancode: scancode) != nil
                    && KeyboardReport.hidModifierBit(forMacScancode: scancode) == nil
                    && scancode != UInt16(kVK_CapsLock)
            }
        }
    }
#endif
