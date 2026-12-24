#if os(macOS)
    import Foundation
    import VirtualDisplayRuntime

    struct ProbeReport {
        private enum End: String, CaseIterable {
            case normal = "normal end"
            case terminate = "SIGTERM"
            case kill1 = "kill -9, first"
            case kill2 = "kill -9, second"
            case kill3 = "kill -9, third"
            case helperKill = "kill -9 of the helper"

            var kind: ProbeRow.Kind {
                switch self {
                case .normal, .terminate: .required
                case .kill1, .kill2, .kill3: .kill
                case .helperKill: .information
                }
            }
        }

        private static let returnLimit: Duration = .seconds(10)
        private static let settleTime: Duration = .seconds(1)
        private static let newSizes = [(UInt32(2622), UInt32(1206)), (2420, 1668), (1668, 2420)]

        let programURL: URL
        let saved: ScreenLayout

        func run() async -> ProbeVerdict {
            var rows = await functionRows()
            rows.forEach { print($0.line) }
            for end in End.allCases {
                let row = await endRow(end)
                rows.append(row)
                print(row.line)
                if !row.hasPassed {
                    print("The screens did not return. The report stops and asks macOS for the saved layout.")
                    _ = output(of: ["return-layout"])
                    let isBack = await isBack(within: Self.returnLimit)
                    print(isBack ? "The screens are back now." : "Log out to get the screens back: \(differences())")
                    break
                }
            }
            return ProbeVerdict(rows: rows)
        }

        private func functionRows() async -> [ProbeRow] {
            guard let host = StandInProcess(programURL: programURL), await host.obeys(.create) else {
                return [ProbeRow(name: "create", kind: .required, hasPassed: false, detail: "no Vetro Display")]
            }
            try? await Task.sleep(for: Self.settleTime)
            var rows = [informationRow()]
            let start = ContinuousClock.now
            let isOn = await host.obeys(.turnOn)
            let time = ContinuousClock.now - start
            try? await Task.sleep(for: Self.settleTime)
            rows.append(mirrorRow("on", isDone: isOn, detail: "\(time)"))
            var areSizesGood = true
            for (width, height) in Self.newSizes {
                let isDone = await host.obeys(.resize(width: width, height: height))
                try? await Task.sleep(for: Self.settleTime + Self.settleTime)
                areSizesGood = areSizesGood && isDone && layout()?.isOnlyVetro == true
            }
            rows.append(mirrorRow("new sizes", isDone: areSizesGood, detail: "\(Self.newSizes.count) sizes"))
            _ = await host.obeys(.turnOff)
            let isBack = await isBack(within: Self.returnLimit)
            rows.append(ProbeRow(name: "off", kind: .required, hasPassed: isBack, detail: differences()))
            await host.end { host.send(.quit) }
            return rows
        }

        private func informationRow() -> ProbeRow {
            let hasMirror = layout()?.macScreens.contains { $0.mirrors != nil } == true
            let detail = hasMirror ? "macOS made a mirror by itself" : "macOS made no mirror by itself"
            return ProbeRow(name: "create", kind: .information, hasPassed: true, detail: detail)
        }

        private func mirrorRow(_ name: String, isDone: Bool, detail: String) -> ProbeRow {
            let now = layout()
            let hasPassed = isDone && now?.isOnlyVetro == true
            let screens = hasPassed ? "" : " | \(now?.screens.map(\.line).joined(separator: " | ") ?? "no layout")"
            return ProbeRow(name: name, kind: .required, hasPassed: hasPassed, detail: detail + screens)
        }

        private func endRow(_ end: End) async -> ProbeRow {
            guard let host = StandInProcess(programURL: programURL),
                  await host.obeys(.create), await host.obeys(.turnOn)
            else {
                return ProbeRow(name: end.rawValue, kind: end.kind, hasPassed: false, detail: "the start failed")
            }
            try? await Task.sleep(for: Self.settleTime)
            guard layout()?.isOnlyVetro == true else {
                await host.end { host.send(.quit) }
                return ProbeRow(name: end.rawValue, kind: end.kind, hasPassed: false, detail: "no mirror")
            }
            let start = ContinuousClock.now
            switch end {
            case .normal: await host.end { host.send(.quit) }
            case .terminate: await host.end { host.signal(SIGTERM) }
            case .kill1, .kill2, .kill3: await host.end { host.signal(SIGKILL) }
            case .helperKill: host.killHelper()
            }
            let isBack = await isBack(within: Self.returnLimit)
            let detail = isBack ? "returned in \(ContinuousClock.now - start)" : differences()
            await host.end { host.send(.quit) }
            return ProbeRow(name: end.rawValue, kind: end.kind, hasPassed: isBack, detail: detail)
        }

        private func isBack(within limit: Duration) async -> Bool {
            let deadline = ContinuousClock.now + limit
            while ContinuousClock.now < deadline {
                if let now = layout(), now.differences(from: saved).isEmpty {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            return false
        }

        private func differences() -> String {
            guard let now = layout() else {
                return "no layout"
            }
            let all = now.differences(from: saved)
            return all.isEmpty ? "same layout as before" : all.joined(separator: " | ")
        }

        private func layout() -> ScreenLayout? {
            output(of: ["layout"]).flatMap { try? JSONDecoder().decode(ScreenLayout.self, from: $0) }
        }

        private func output(of arguments: [String]) -> Data? {
            let (process, pipe) = (Process(), Pipe())
            process.executableURL = programURL
            process.arguments = arguments
            process.standardOutput = pipe
            guard (try? process.run()) != nil else {
                return nil
            }
            let data = try? pipe.fileHandleForReading.readToEnd()
            process.waitUntilExit()
            return data
        }
    }
#endif
