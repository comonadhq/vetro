import Foundation
import Synchronization

public struct ASCIICapableKeystroke: Equatable, Hashable, Sendable {
    public let hidUsage: UInt8
    public let hidModifiers: UInt8

    public init(hidUsage: UInt8, hidModifiers: UInt8 = 0) {
        self.hidUsage = hidUsage
        self.hidModifiers = hidModifiers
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
            guard data.count >= MemoryLayout<UCKeyboardLayout>.size else {
                return Self(entries: [:])
            }
            var entries: [UnicodeScalar: ASCIICapableKeystroke] = [:]
            let modifierCombos: [(carbonState: UInt32, hidModifiers: UInt8)] = [
                (0, 0),
                (UInt32(shiftKey >> 8) & 0xFF, 0x02),
                (UInt32(optionKey >> 8) & 0xFF, 0x04),
                (UInt32((shiftKey | optionKey) >> 8) & 0xFF, 0x06)
            ]
            data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                let layoutPtr = base.assumingMemoryBound(to: UCKeyboardLayout.self)
                for combo in modifierCombos {
                    for scancode: UInt16 in 0 ..< 128 {
                        guard let usage = KeyboardReport.hidUsage(forMacScancode: scancode),
                              KeyboardReport.hidModifierBit(forMacScancode: scancode) == nil,
                              scancode != 0x39
                        else {
                            continue
                        }
                        var deadKeyState: UInt32 = 0
                        var chars = [UniChar](repeating: 0, count: 4)
                        var actualLength = 0
                        let status = UCKeyTranslate(
                            layoutPtr,
                            scancode,
                            UInt16(kUCKeyActionDown),
                            combo.carbonState,
                            keyboardType,
                            OptionBits(kUCKeyTranslateNoDeadKeysMask),
                            &deadKeyState,
                            chars.count,
                            &actualLength,
                            &chars
                        )
                        guard status == noErr, deadKeyState == 0, actualLength == 1,
                              let scalar = UnicodeScalar(chars[0]),
                              scalar.value >= 0x20,
                              scalar.value != 0x7F
                        else {
                            continue
                        }
                        if entries[scalar] == nil {
                            entries[scalar] = ASCIICapableKeystroke(
                                hidUsage: usage,
                                hidModifiers: combo.hidModifiers
                            )
                        }
                    }
                }
            }
            return Self(entries: entries)
        }
    }
#endif
