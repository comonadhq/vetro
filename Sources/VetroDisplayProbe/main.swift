import CoreGraphics
import Foundation
import VirtualDisplayRuntime

if let helper = OnlyThisDisplayHelper(arguments: CommandLine.arguments) {
    await helper.run()
}

private let programURL = Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])

private func printScreens(_ layout: ScreenLayout) {
    layout.screens.forEach { print($0.line) }
}

private func watch(from first: ScreenLayout, seconds: Int) async {
    let start = ContinuousClock.now
    var last = first
    while ContinuousClock.now - start < .seconds(seconds) {
        try? await Task.sleep(for: .milliseconds(250))
        guard let now = LiveScreens.read(), now != last else {
            continue
        }
        last = now
        let differences = now.differences(from: first)
        print("\(ContinuousClock.now - start): \(differences.isEmpty ? "same as at the start" : "changed")")
        printScreens(now)
    }
}

private func report(on saved: ScreenLayout) async -> Bool {
    print("This report changes the screens of this Mac for some minutes. Save your work first.")
    print("To recover, close Terminal and wait 20 seconds. If the screens do not return, log out.")
    print("Type \(ChangePermission.word) to start:")
    let permission = ChangePermission.check(
        isTerminal: isatty(STDIN_FILENO) == 1,
        isHostRunning: LiveScreens.isHostRunning
    ) { readLine() }
    if let refusal = permission.refusal {
        print(refusal)
        return false
    }
    let verdict = await ProbeReport(programURL: programURL, saved: saved).run()
    print(verdict.lastLine)
    return verdict.hasPassed
}

guard let command = ProbeCommand(arguments: Array(CommandLine.arguments.dropFirst())),
      let layout = LiveScreens.read()
else {
    print(ProbeCommand.help)
    exit(EXIT_FAILURE)
}

switch command {
case .readLayout:
    printScreens(layout)
case let .watch(seconds):
    printScreens(layout)
    await watch(from: layout, seconds: seconds)
case .changeDisplays:
    await exit(report(on: layout) ? EXIT_SUCCESS : EXIT_FAILURE)
case .layoutForAProgram:
    try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(layout))
case .returnLayout:
    CGRestorePermanentDisplayConfiguration()
case .standInHost:
    await StandInHost(programURL: programURL).run()
}
