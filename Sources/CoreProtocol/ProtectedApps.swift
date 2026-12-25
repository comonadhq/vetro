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

    private static let commandLines: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "com.mitchellh.ghostty",
        "co.zeit.hyper",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty"
    ]

    private static let passwords: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.dashlane.dashlanephonefinal",
        "com.lastpass.LastPass",
        "me.proton.pass.electron",
        "org.keepassxc.keepassxc"
    ]

    private static let ownPhone: Set<String> = ["com.apple.ScreenContinuity"]

    public static let neverAsked = ownAnswers.union(commandLines).union(passwords).union(ownPhone)
}
