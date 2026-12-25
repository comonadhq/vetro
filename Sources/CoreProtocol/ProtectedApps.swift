public enum ProtectedApps {
    public static let ownAnswers: Set<String> = [
        "com.apple.systempreferences",
        "com.apple.SecurityAgent",
        "com.apple.UserNotificationCenter",
        "com.apple.coreservices.uiagent",
        "com.apple.CoreLocationAgent",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.accessibility.universalAccessAuthWarn",
        "com.apple.tcc.AuthorizationPromptService",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.apple.installer",
        "com.apple.loginwindow",
        "uk.co.comonad.vetro.host"
    ]

    private static let ownPhone: Set<String> = ["com.apple.ScreenContinuity"]

    private static let commandLines = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "com.mitchellh.ghostty",
        "co.zeit.hyper",
        "dev.warp.",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "org.tabby",
        "dev.commandline.waveterm",
        "com.raphaelamorim.rio",
        "com.termius",
        "com.vandyke.securecrt"
    ]

    private static let passwords = [
        "com.1password.",
        "com.agilebits.",
        "com.bitwarden.",
        "com.dashlane.",
        "com.lastpass.",
        "me.proton.pass",
        "org.keepassxc.",
        "org.keepassx.",
        "in.sinew.enpass",
        "com.nordsec.nordpass",
        "com.keepersecurity.",
        "com.callpod.keeper",
        "com.markmcguill.strongbox",
        "com.hicknhacksoftware.macpass",
        "net.antelle.keeweb",
        "com.sibersystems.",
        "app.elpass",
        "app.padloc",
        "pw.buttercup."
    ]

    public static func isNeverAsked(_ bundleID: String) -> Bool {
        ownAnswers.contains(bundleID) || ownPhone.contains(bundleID)
            || (commandLines + passwords).contains(where: bundleID.lowercased().hasPrefix)
    }
}
