import Foundation

enum MicrophoneText {
    private static let table = "WordLine"

    static let title = LocalizedStringResource("Use as Microphone", table: table)
    static let line = LocalizedStringResource("Talk to Ask Vetro on this Mac.", table: table)
    static let searchWords = [
        LocalizedStringResource("Talk", table: table), LocalizedStringResource("Voice", table: table)
    ]
    static let tryNotes = LocalizedStringResource("Try “Open Notes”.", table: table)
    static let olderMac = LocalizedStringResource("Update Vetro for Mac to use this.", table: table)
    static let talkAgain = LocalizedStringResource("Talk Again", table: table)

    static func askIsOff(on mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Ask Vetro is off. Click Turn On and Talk on \(mac).", table: table)
    }

    static func askStayedOff(on mac: String) -> LocalizedStringResource {
        LocalizedStringResource(
            "Ask Vetro is still off. Tap Talk Again, then click Turn On and Talk on \(mac).",
            table: table
        )
    }

    static func listening(for mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Listening for \(mac).", table: table)
    }

    static func tryAButton(on mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Say the name of a button on \(mac).", table: table)
    }

    static func working(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("\(mac) is working on it.", table: table)
    }

    static func needsAHand(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Look at \(mac). It needs your hand.", table: table)
    }

    static func promise(for mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Your speech becomes text here. Only the text goes to \(mac).", table: table)
    }

    static func stopped(by mac: String) -> LocalizedStringResource {
        LocalizedStringResource("\(mac) stopped listening.", table: table)
    }

    static func locked(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("\(mac) is locked. Unlock it, then talk.", table: table)
    }

    static func passwordField(on mac: String) -> LocalizedStringResource {
        LocalizedStringResource("\(mac) shows a password field. Close it, then talk.", table: table)
    }

    static func viewOnly(on mac: String) -> LocalizedStringResource {
        LocalizedStringResource("View-Only is on. Turn it off on \(mac), then talk.", table: table)
    }

    static func controlled(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Another device controls \(mac) now.", table: table)
    }

    static func busy(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Another iPhone or iPad is the microphone of \(mac) now.", table: table)
    }

    static func notNow(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("\(mac) can’t listen now. Its screen says why.", table: table)
    }

    static func lost(_ mac: String) -> LocalizedStringResource {
        LocalizedStringResource("\(mac) does not answer. The microphone is off.", table: table)
    }

    static func noLocalWay(to mac: String) -> LocalizedStringResource {
        LocalizedStringResource("Use the Wi-Fi of \(mac), or turn on Tailscale.", table: table)
    }
}
