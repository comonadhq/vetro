/// The pauses between two looks at this Mac. The app uses these values, and a test makes them shorter.
struct HostWaits: Equatable, Sendable {
    var textFocusRead = Duration.milliseconds(80)
    var silentAppReads: [Duration] = [.milliseconds(300), .seconds(1), .seconds(3)]
    var inputBlockLook = Duration.milliseconds(500)
    var openFieldLook = Duration.milliseconds(50)
    var phoneLook = Duration.milliseconds(250)
    var pairingCodeLook = Duration.seconds(1)
    var askLook = Duration.milliseconds(250)
    var quitLook = Duration.milliseconds(100)
    var displayLook = Duration.milliseconds(100)
    var windowReturnPause = Duration.seconds(1)
    var teardown = Duration.milliseconds(750)
}
