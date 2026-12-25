#if os(macOS)
    import Testing
    @testable import VetroDisplayProbe

    @Suite("The Report on the Screens of a Real Mac")
    struct ProbeVerdictTests {
        private let good = ["on", "new sizes", "off", "normal end", "SIGTERM"].map {
            ProbeRow(name: $0, kind: .required, hasPassed: true, detail: "")
        } + (1 ... 3).map { ProbeRow(name: "kill \($0)", kind: .kill, hasPassed: true, detail: "") }

        @Test("Only a full report with 3 of 3 returns passes [control:only-probe-verdict]")
        func onlyAFullReportPasses() {
            #expect(ProbeVerdict(rows: good).hasPassed)
            #expect(ProbeVerdict(rows: good).lastLine
                == "RESULT kill -9: returned 3 of 3, all other rows pass")
            for index in good.indices {
                let row = good[index]
                var failed = good
                failed[index] = ProbeRow(name: row.name, kind: row.kind, hasPassed: false, detail: "")
                var missing = good
                missing.remove(at: index)
                #expect(!ProbeVerdict(rows: failed).hasPassed, "\(row.name) failed")
                #expect(!ProbeVerdict(rows: missing).hasPassed, "\(row.name) is missing")
            }
            let failedInfo = ProbeRow(name: "kill -9 of the helper", kind: .information, hasPassed: false, detail: "")
            #expect(ProbeVerdict(rows: good + [failedInfo]).hasPassed)
            #expect(ProbeVerdict(rows: good + [failedInfo]).lastLine
                == "RESULT kill -9: returned 3 of 3, all required rows pass, read the info rows")
            #expect(ProbeVerdict(rows: []).lastLine == "RESULT kill -9: returned 0 of 3, read the rows above")
        }

        @Test("Each change of a Mac screen counts, and the Vetro Display does not [control:only-probe-layout]")
        func eachChangeCounts() {
            let saved = ScreenLayout(screens: [place("A", isMain: true), place("B", x: 1728)])
            let mirrored = ScreenLayout(screens: [
                place("V", isVetro: true, isMain: true),
                place("A", mirrors: "V"),
                place("B", mirrors: "V")
            ])

            #expect(ScreenLayout(screens: [place("V", isVetro: true)] + saved.screens).differences(from: saved).isEmpty)
            #expect(mirrored.differences(from: saved).count == 2)
            #expect(mirrored.isOnlyVetro)
            for wrong in [
                [place("A", isMain: true, width: 1512), place("B", x: 1728)],
                [place("A", isMain: true), place("B", x: -1728)],
                [place("A"), place("B", isMain: true, x: 1728)],
                [place("A", isMain: true)]
            ] {
                #expect(!ScreenLayout(screens: wrong).differences(from: saved).isEmpty, "\(wrong)")
                #expect(!ScreenLayout(screens: wrong).isOnlyVetro)
            }
        }

        @Test("The report needs a person, a word and a closed Mac app [control:only-probe-permission]")
        func reportNeedsAPerson() {
            func check(isTerminal: Bool = true, isHostRunning: Bool = false, word: String?) -> ChangePermission {
                ChangePermission.check(isTerminal: isTerminal, isHostRunning: isHostRunning) { word }
            }

            #expect(check(word: "change") == .granted)
            #expect(check(isTerminal: false, word: "change") == .needsATerminal)
            #expect(check(isHostRunning: true, word: "change") == .hostIsRunning)
            #expect([check(word: "yes"), check(word: nil)] == [.wrongWord, .wrongWord])
            #expect(ProbeCommand(arguments: []) == .readLayout)
            #expect(ProbeCommand(arguments: ["--change-displays"]) == .changeDisplays)
            #expect(ProbeCommand(arguments: ["--watch", "120"]) == .watch(seconds: 120))
            for wrong in [["--change"], ["--watch"], ["--watch", "0"], ["--change-displays", "now"]] {
                #expect(ProbeCommand(arguments: wrong) == nil, "\(wrong)")
            }
        }

        private func place(
            _ id: String,
            isVetro: Bool = false,
            isMain: Bool = false,
            mirrors: String? = nil,
            x: Int = 0,
            width: Int = 1728
        ) -> ScreenPlace {
            ScreenPlace(
                id: id,
                isVetro: isVetro,
                isMain: isMain,
                mirrors: mirrors,
                x: x,
                y: 0,
                width: width,
                height: 1117,
                pixelWidth: width * 2,
                refreshRate: 120
            )
        }
    }
#endif
