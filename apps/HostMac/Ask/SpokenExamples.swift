import Foundation

struct SpokenExamples: Equatable {
    let limit: String?
    let examples: [String]

    init(_ locale: Locale) {
        let code = locale.language.languageCode?.identifier ?? "en"
        guard code != "en" else {
            (limit, examples) = (nil, ["Open Notes", "Put it on the left", "Scroll down"])
            return
        }
        let name = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "this language"
        limit = "Vetro listens in \(name). Names of buttons, menus and switches work. To open apps and move windows, "
            + "speak English."
        examples = locale.language.script == .hanTraditional ? [] : Self.known[code] ?? []
    }

    static let known = [
        "de": ["Klicke auf Suchen", "Schalte WLAN ein"],
        "fr": ["Clique sur Rechercher", "Active Wi-Fi"],
        "es": ["Pulsa Buscar", "Activa Wi-Fi"],
        "it": ["Premi Cerca", "Attiva Wi-Fi"],
        "pt": ["Clique em Buscar", "Ative Wi-Fi"],
        "ja": ["検索を押して", "Wi-Fiをオンにして"],
        "ko": ["검색 버튼 눌러", "Wi-Fi 켜"],
        "zh": ["点击搜索", "打开Wi-Fi"]
    ]
}
