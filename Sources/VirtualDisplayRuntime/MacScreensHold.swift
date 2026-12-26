#if os(macOS)
    import Foundation

    public protocol MacScreensHolding: Sendable {
        func hold(on displayID: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool
        func letGo(of displayID: UInt32) async
    }

    public actor HelperMacScreensHold: MacScreensHolding {
        private let executableURL: URL
        private let arguments: @Sendable (UInt32) -> [String]
        private let startLimit: Duration
        private let returnLimit: Duration
        private var helpers: [UInt32: HelperProcess] = [:]

        public init(
            executableURL: URL,
            arguments: @escaping @Sendable (UInt32) -> [String] = OnlyThisDisplayHelper.arguments(for:),
            startLimit: Duration = .seconds(3),
            returnLimit: Duration = .milliseconds(300)
        ) {
            self.executableURL = executableURL
            self.arguments = arguments
            self.startLimit = startLimit
            self.returnLimit = returnLimit
        }

        public func hold(on displayID: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool {
            guard helpers[displayID] == nil,
                  let helper = HelperProcess(executableURL, arguments: arguments(displayID))
            else {
                return false
            }
            helpers[displayID] = helper
            let line = await helper.firstLine(within: startLimit)
            guard helpers[displayID]?.id == helper.id else {
                return false
            }
            guard line == OnlyThisDisplayHelper.readyLine else {
                await letGo(of: displayID)
                return false
            }
            Task {
                await helper.exit.value
                await helperDidEnd(helper.id, displayID: displayID, onEnd: onEnd)
            }
            return true
        }

        public func letGo(of displayID: UInt32) async {
            guard let helper = helpers.removeValue(forKey: displayID) else {
                return
            }
            try? helper.input.close()
            await TeardownDeadline.wait(for: helper.exit, until: .now + returnLimit)
        }

        private func helperDidEnd(_ id: UUID, displayID: UInt32, onEnd: @Sendable () async -> Void) async {
            guard helpers[displayID]?.id == id else {
                return
            }
            helpers[displayID] = nil
            await onEnd()
        }
    }
#endif
