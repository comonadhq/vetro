import Foundation

struct ControlCommand {
    private let names: Set<String>
    private enum Target { case command, period, contact }
    private let target: Target
    var needsChoice: Bool { target == .contact }
    var isCalendarView: Bool { target == .period }
    let switchState: Bool?

    private init(_ names: [String], target: Target = .command, switchState: Bool? = nil) {
        self.names = Set(names.map(AskWords.fold))
        self.target = target
        self.switchState = switchState
    }

    func matches(_ control: ScreenControl) -> Bool {
        guard !control.isInWebPage, !control.isMadeByPage, names.contains(AskWords.fold(control.name)) else {
            return false
        }
        switch control.kind {
        case .button, .menu: return switchState == nil
        case .onOffSwitch: return switchState != nil
        case .tab: return target == .contact || target == .period
        case .link, .field: return false
        }
    }

    private static let zoomIn = ControlCommand([
        "Zoom In", "Vergrößern", "Einzoomen", "Acercar", "Zoom avant", "Zoom avanti",
        "Ingrandisci", "Mais zoom", "Aumentar zoom", "拡大", "ズームイン", "확대", "放大"
    ])
    private static let zoomOut = ControlCommand([
        "Zoom Out", "Verkleinern", "Auszoomen", "Alejar", "Zoom arrière", "Zoom indietro",
        "Rimpicciolisci", "Menos zoom", "Diminuir zoom", "縮小", "ズームアウト", "축소", "缩小"
    ])
    private static let nextPage = ControlCommand([
        "Next Page", "Nächste Seite", "Página siguiente", "Siguiente página", "Page suivante",
        "Pagina successiva", "Página seguinte", "Próxima página", "次のページ", "다음 페이지", "下一页", "下一頁"
    ])
    private static let previousPage = ControlCommand([
        "Previous Page", "Vorherige Seite",
        "Página anterior", "Page précédente", "Pagina precedente", "前のページ", "이전 페이지", "上一页", "上一頁"
    ])

    static let navigationNames = navigation.flatMap(\.names)
    private static let navigation = [zoomIn, zoomOut, nextPage, previousPage]
    private static let undo = ControlCommand(["Undo", "Rückgängig", "Deshacer", "Desfazer"])
    private static let redo = ControlCommand(["Redo", "Rehacer", "Refazer"])
    private static let captions = ["Captions", "Closed Captions", "Live Captions", "Subtitles"]

    static func interpret(_ words: AskWords) -> Self? {
        guard words.typedText == nil, !words.isRefusal else { return nil }
        let phrase = words.words.joined(separator: " ")
            .replacing(/^(?:(?:please|can you|could you|would you|i want to|i d like to) )+/, with: "")
            .replacing(/[ ]please$/, with: "")
        if let page = navigation.first(where: { $0.names.contains(phrase) }) { return page }
        if let control = sequence(phrase) ?? playback(phrase) { return control }
        if let specialized = table(phrase) ?? timer(phrase) ?? viewing(phrase) ?? conversation(phrase) {
            return specialized
        }
        return calendar(phrase) ?? magnification(phrase) ?? editing(phrase) ?? reading(phrase) ?? communication(phrase)
    }

    private static let nextTrack = Self([
        "Next Track", "Next Song", "Nächster Titel", "Nächstes Lied", "Pista siguiente", "Canción siguiente",
        "Piste suivante", "Morceau suivant", "Chanson suivante", "Brano successivo", "Próxima faixa",
        "次の曲", "下一首", "다음 곡"
    ])
    private static let previousTrack = Self([
        "Previous Track", "Previous Song", "Vorheriger Titel", "Vorheriges Lied", "Pista anterior", "Canción anterior",
        "Piste précédente", "Morceau précédent", "Chanson précédente", "Brano precedente", "Faixa anterior",
        "前の曲", "上一首", "이전 곡"
    ])
    private static let nextEpisode = Self([
        "Next Episode", "Nächste Folge", "Episodio siguiente", "Épisode suivant", "Prossimo episodio",
        "Episodio successivo", "Próximo episódio", "次のエピソード", "下一集", "다음 에피소드"
    ])
    private static let previousEpisode = Self([
        "Previous Episode", "Vorherige Folge", "Episodio anterior", "Épisode précédent",
        "Episodio precedente", "Episódio anterior", "前のエピソード", "上一集", "이전 에피소드"
    ])
    private static let nextMessage = Self([
        "Next Message", "Next Email", "Nächste Nachricht", "Mensaje siguiente", "Message suivant",
        "Messaggio successivo", "Próxima mensagem", "次のメッセージ", "下一封邮件", "다음 메시지"
    ])
    private static let previousMessage = Self([
        "Previous Message", "Previous Email", "Vorherige Nachricht", "Mensaje anterior", "Message précédent",
        "Messaggio precedente", "Mensagem anterior", "前のメッセージ", "上一封邮件", "이전 메시지"
    ])
    private static let nextChapter = Self([
        "Next Chapter",
        "Nächstes Kapitel",
        "Capítulo siguiente",
        "Chapitre suivant"
    ])
    private static let previousChapter = Self([
        "Previous Chapter", "Vorheriges Kapitel", "Capítulo anterior", "Chapitre précédent"
    ])
    private static let sequences = [
        nextTrack, previousTrack, nextEpisode, previousEpisode, nextMessage, previousMessage, nextChapter,
        previousChapter,
        Self(["Previous Card", "Previous Flashcard"]), Self(["Next Card", "Next Flashcard"])
    ]

    private static func sequence(_ phrase: String) -> Self? {
        let lead = /^(?:(?:go to|move to|skip to|play|show|open) (?:the )?|passa (?:al |all )|muestra el |跳到)/
        let item = phrase.replacing(lead, with: "")
        if let match = sequences.first(where: { $0.names.contains(item) }) { return match }
        if item.wholeMatch(of: /(?:following chapter|chapter after this(?: one)?)/) != nil { return nextChapter }
        if item.wholeMatch(of: /(?:preceding chapter|chapter before this(?: one)?)/) != nil { return previousChapter }
        if item.wholeMatch(of: /skip (?:the |this )?(?:track|song)/) != nil { return nextTrack }
        let previous = /(?:hear|play) (?:the )?(?:last|previous) (?:track|song) again/
        if phrase.wholeMatch(of: previous) != nil { return previousTrack }
        if item.wholeMatch(of: /skip (?:this |the )?episode/) != nil { return nextEpisode }
        if let match = item.wholeMatch(of: /(?:mail|message|email) (before|after) this one/) {
            return match.1 == "before" ? previousMessage : nextMessage
        }
        return nil
    }

    private static func playback(_ phrase: String) -> Self? {
        if let speed = playbackRate(phrase) { return speed }
        let play = /(?:(?:start|resume|continue) (?:the )?(?:music|playback|video)|reanuda la reproduccion)/
        if phrase.wholeMatch(of: play) != nil {
            return Self(["Play", "Resume Playback", "Reproducir", "Abspielen", "Riproduci", "再生", "播放", "재생"])
        }
        if isHalt(phrase) {
            return Self([
                "Pause", "Pause Playback", "Stop", "Stop Playback", "Pausar", "Pausa", "一時停止", "暂停", "일시 정지"
            ])
        }
        let record = /(?:(?:begin|start) (?:the )?recording|inicia la grabacion|aufnahme starten)/
        if phrase.wholeMatch(of: record) != nil {
            return Self(["Start Recording", "Iniciar grabación", "Aufnahme starten", "録音開始"])
        }
        let stop = /(?:(?:end|stop|finish) (?:the )?recording|(?:termina|deten) la grabacion|aufnahme beenden)/
        if phrase.wholeMatch(of: stop) != nil {
            return Self(["Stop Recording", "Detener grabación", "Aufnahme beenden", "録音停止"])
        }
        return nil
    }

    private static func playbackRate(_ phrase: String) -> Self? {
        let faster = /(?:speed (?:it |(?:this |the )?(?:audio|video|recording|playback) )?up|mas rapido)/
        if phrase.wholeMatch(of: faster) != nil { return speedUp }
        let slower = /(?:slow (?:it |(?:this |the )?(?:audio|video|recording|playback) )?down|mas (?:lento|despacio))/
        if phrase.wholeMatch(of: slower) != nil { return slowDown }
        let rate = /(raise|increase|decrease|reduce|lower) (?:the )?(?:playback |playing )?speed/
        if let match = phrase.wholeMatch(of: rate) {
            return ["raise", "increase"].contains(match.1) ? speedUp : slowDown
        }
        let instruction = /^(?:let me )?(?:hear|play|listen to|watch) +/
        guard let lead = phrase.prefixMatch(of: instruction) else { return nil }
        let content = phrase[lead.range.upperBound...]
        let subject = /^(?:(?:the |this )?(?:part|video|audio|lecture|clip|episode|song|podcast|recording)|it|this) +/
        let modifier = content.replacing(subject, with: "").replacing(/^(?:a little|a bit|much) +/, with: "")
        switch modifier {
        case "slower", "more slowly": return slowDown
        case "faster", "more quickly": return speedUp
        default: return nil
        }
    }

    private static let speedUp = Self([
        "Speed Up", "Increase Speed", "Increase Playback Speed", "Play Faster", "Faster", "Playback Speed"
    ])
    private static let slowDown = Self([
        "Slow Down", "Decrease Speed", "Decrease Playback Speed", "Play Slower", "Slower", "Playback Speed"
    ])

    private static let periods: [ControlCommand] = [
        Self(["Day", "Day View", "Daily View", "Tag", "Día", "Jour", "Giorno", "日", "日表示", "일"], target: .period),
        Self([
            "Week",
            "Week View",
            "Weekly View",
            "Woche",
            "Semana",
            "Semaine",
            "Settimana",
            "週",
            "週表示",
            "周",
            "주"
        ], target: .period),
        Self([
            "Month",
            "Month View",
            "Monthly View",
            "Monat",
            "Mes",
            "Mois",
            "Mese",
            "Mês",
            "月",
            "月表示",
            "월"
        ], target: .period),
        Self([
            "Year",
            "Year View",
            "Yearly View",
            "Jahr",
            "Año",
            "Année",
            "Anno",
            "Ano",
            "年",
            "年表示",
            "년"
        ], target: .period)
    ]

    static func isCalendarView(_ name: String) -> Bool {
        periods.contains { $0.names.contains(AskWords.fold(name)) }
    }

    private static func calendar(_ phrase: String) -> Self? {
        if phrase.wholeMatch(of: /(?:(?:go to|show|jump to) today|ve a hoy|heute anzeigen|今日に移動)/) != nil {
            return Self(["Today", "Heute", "Hoy", "Oggi", "Hoje", "今日", "今天", "오늘"])
        }
        let view = phrase.replacing(/^(?:switch to|show|use|open) (?:the )?/, with: "")
        let whole = /(?:show the(?: whole)?|see only this) (day|week|month|year)/
        let localized = /(?:affiche (?:le|la)|mostra (?:il|la)) (jour|semaine|mois|annee|giorno|settimana|mese|anno)/
        let value: String
        if view.hasSuffix(" view") {
            value = view
        } else if let match = phrase.wholeMatch(of: whole) {
            value = String(match.1)
        } else if let match = phrase.wholeMatch(of: localized) {
            value = String(match.1)
        } else if let match = phrase.wholeMatch(of: /([日週月年])表示(?:に切り替え(?:る|て|てください))?/) {
            value = String(match.1)
        } else if let match = phrase.wholeMatch(of: /显示整([日周月年])/) {
            value = String(match.1)
        } else {
            return nil
        }
        return periods.first { $0.names.contains(value) }
    }

    private static func magnification(_ phrase: String) -> Self? {
        if phrase.wholeMatch(of: /(?:see|show|view) (?:me )?(?:a )?(?:bigger|larger|wider) (?:area|region)/) != nil {
            return zoomOut
        }
        if phrase.wholeMatch(of: /(?:zoom in(?: on (?:this|the) (?:image|map|photo))?|放大(?:地图|照片|图片))/) != nil {
            return zoomIn
        }
        if phrase.wholeMatch(of: /(?:zoom out(?: of (?:this|the) (?:image|map|photo))?|缩小(?:地图|照片|图片))/) != nil {
            return zoomOut
        }
        if phrase.wholeMatch(of: /(?:increase|decrease) (?:the )?(?:text|font) size/) != nil {
            return textSize(larger: phrase.hasPrefix("increase"))
        }
        if let match = phrase.wholeMatch(of: /(acerca|aleja) (?:la (?:imagen|foto)|el mapa)/) {
            return match.1 == "acerca" ? zoomIn : zoomOut
        }
        let legibility = /(?:the )?(?:letters|text|font) (?:are|is) too (small|big|large)/
        let size = phrase.replacing(/^i can(?:not| t) read (?:this|it)[ ]/, with: "")
        if let match = size.wholeMatch(of: legibility) { return textSize(larger: match.1 == "small") }
        return nil
    }

    private static func textSize(larger: Bool) -> Self {
        larger ? Self(["Bigger Text", "Larger Text", "Increase Font Size"]) :
            Self(["Smaller Text", "Decrease Font Size"])
    }

    private static func editing(_ phrase: String) -> Self? {
        let edit = /(undo|take back|revert|redo|reapply) (?:my |the )?last (?:edit|change|action)/
        if let match = phrase.wholeMatch(of: edit) {
            return match.1 == "redo" || match.1 == "reapply" ? redo : undo
        }
        let again = /(?:do (?:it|that) again after (?:an )?undo|redo|reapply (?:what|the change) i undid)/
        if phrase.wholeMatch(of: again) != nil { return redo }
        if phrase == "undo" || phrase.wholeMatch(of: /annule(?:r)? la derniere (?:modification|action)/) != nil {
            return undo
        }
        let format = /(?:show|display|format) (?:this|it|these|the)(?: (?:cells?|numbers?|values?))? as (?:a )?(.+)/
        guard let match = phrase.wholeMatch(of: format) else { return nil }
        switch match.1 {
        case "percent", "percentage", "percentages": return Self(["Percent", "Percentage", "Percent Style"])
        case "money", "currency": return Self(["Currency", "Currency Style"])
        default: return nil
        }
    }

    private static func reading(_ phrase: String) -> Self? {
        if phrase.wholeMatch(of: /(?:gehe zur nachsten seite|(?:va|passe) a la page suivante)/) != nil {
            return nextPage
        }
        if phrase.wholeMatch(of: /(?:gehe zur vorherigen seite|(?:retourne|va) a la page precedente)/) != nil {
            return previousPage
        }
        if phrase.wholeMatch(of: /(?:turn (?:the )?page|go (?:forward )?(?:one page|to the next page))/) != nil {
            return nextPage
        }
        if phrase.wholeMatch(of: /(?:turn (?:the )?page back|go (?:back one page|to the previous page))/) != nil {
            return previousPage
        }
        if phrase.wholeMatch(of: /(?:open|show|list) (?:me )?(?:the )?(?:chapters|contents|table of contents)/) != nil {
            return Self(["Table of Contents", "Chapters", "Contents"])
        }
        let mark = /(?:bookmark (?:this|the) page|(?:pon|agrega|anade) un marcador en (?:esta|la) pagina)/
        if phrase.wholeMatch(of: mark) != nil { return Self(["Bookmark This Page", "Add Bookmark", "Bookmark"]) }
        return nil
    }

    private static func communication(_ phrase: String) -> Self? {
        if phrase.wholeMatch(of: /(?:see|view) (?:that|this|the) (?:person|contact)/) != nil {
            return Self(["Contacts", "Contact Info", "Start Video Call", "Video Call"], target: .contact)
        }
        let transcript = /(?:show|display) (?:the speech|what (?:they|people|everyone) (?:say|are saying)) as text/
        if phrase.wholeMatch(of: transcript) != nil { return Self(captions, switchState: true) }
        let subtitles = /(show|hide|enable|disable) (?:the )?(?:(?:live|closed) captions|captions|subtitles)/
        if let match = phrase.wholeMatch(of: subtitles) {
            return Self(captions, switchState: match.1 == "show" || match.1 == "enable")
        }
        return nil
    }
}

private extension ControlCommand {
    static func isHalt(_ phrase: String) -> Bool {
        let pause = /(?:pause (?:the )?(?:music|playback|video)|pausa la reproduccion|wiedergabe pausieren)/
        let playing = /(?:music|playback|video|episode|song|track|podcast|audio|film|movie|lecture|clip|radio|show)/
        let halt = /(?:stop|halt|pause|end) (?:playing )?(?:(?:the|this|that|my) )?(.+)/
        return phrase.wholeMatch(of: pause) != nil
            || phrase.wholeMatch(of: halt).map { $0.1.wholeMatch(of: playing) != nil } == true
    }

    static func table(_ phrase: String) -> Self? {
        let sort = /^(?:order|sort)(?: (?:these|the|selected) (?:rows|values|cells|numbers|entries))? (?:from |by )?/
        let order = phrase.replacing(sort, with: "")
        switch order {
        case "ascending", "ascending order", "a to z", "small to large", "smallest to largest", "low to high",
             "lowest to highest", "sortiere aufsteigend", "trie du plus petit au plus grand",
             "ordena de menor a mayor", "从小到大排序":
            return Self(["Sort Ascending", "Sort A to Z", "Aufsteigend sortieren", "Trier par ordre croissant", "升序"])
        case "descending", "descending order", "z to a", "large to small", "largest to smallest", "high to low",
             "highest to lowest", "sortiere absteigend", "trie du plus grand au plus petit",
             "ordena de mayor a menor", "从大到小排序":
            return Self(["Sort Descending", "Sort Z to A", "Absteigend sortieren", "Trier par ordre décroissant", "降序"])
        default: break
        }
        let command = phrase.replacing(/\b(?:this|the|these|selected|a|an)[ ]/, with: "")
        switch command {
        case "merge cells", "combine cells", "unisci le celle", "fusionner les cellules", "zellen verbinden":
            return Self(["Merge Cells", "Unisci celle", "Fusionner les cellules", "Zellen verbinden"])
        case "unmerge cells", "split merged cells", "separate merged cells":
            return Self(["Unmerge Cells", "Unmerge", "Dividi celle", "Zellverbund aufheben"])
        case "sum cells", "sum numbers", "sum values", "add numbers up", "add up numbers", "add up values":
            return Self(["Sum", "AutoSum", "Summe", "Somme", "Suma", "Somma", "合計"])
        case "add chart", "make chart", "insert chart", "draw chart", "create chart":
            return Self(["Insert Chart", "Add Chart", "Chart", "Diagramm einfügen", "Insérer un graphique"])
        case "center text", "centre text", "align text center", "align text centre", "put text in middle",
             "zentriere den text", "centrer le texte", "centra el texto":
            return Self(["Align Center", "Align Centre", "Center Text", "Centre Text", "Zentrieren", "Centrer"])
        case "align text left", "align text to left", "move text to left", "left align text":
            return Self(["Align Left", "Left Align", "Linksbündig", "Aligner à gauche"])
        case "align text right", "align text to right", "move text to right", "right align text":
            return Self(["Align Right", "Right Align", "Rechtsbündig", "Aligner à droite"])
        default: return nil
        }
    }

    static func timer(_ phrase: String) -> Self? {
        let time = /(?:a|one|1) minute|(?:sixty|60) seconds/
        let request = phrase.replacing(/\b(?:the |this )?(?:timer|countdown)\b/, with: "timer")
        switch request.replacing(time, with: "1m") {
        case "add 1m", "add 1m to timer", "extend timer by 1m", "make it 1m longer":
            return Self(["Add Minute", "Add 1 Minute", "Add One Minute", "Add 60 Seconds"])
        case "subtract 1m", "subtract 1m from timer", "take 1m off", "take 1m off timer", "shorten timer by 1m":
            return Self(["Subtract Minute", "Subtract 1 Minute", "Subtract One Minute", "Subtract 60 Seconds"])
        case "start timer", "begin timer", "let timer begin": return Self(["Start Timer", "Start Countdown"])
        case "end timer", "stop timer", "finish timer", "finish timer early": return Self(["Stop Timer", "End Timer"])
        case "pause timer": return Self(["Pause Timer", "Pause Countdown"])
        case "resume timer", "continue timer": return Self(["Resume Timer", "Resume Countdown"])
        default: return nil
        }
    }

    static func viewing(_ phrase: String) -> Self? {
        let turn = /(?:rotate|turn) (?:(?:this|the) )?(?:photo|picture|page|scan|image|it) (?:to the )?(.+)/
        if let rotation = phrase.wholeMatch(of: turn) {
            switch rotation.1 {
            case "left", "counterclockwise", "counter clockwise", "anticlockwise", "anti clockwise":
                return Self(["Rotate Left", "Rotate Counterclockwise", "Rotate Anticlockwise", "Nach links drehen"])
            case "right", "clockwise":
                return Self(["Rotate Right", "Rotate Clockwise", "Nach rechts drehen"])
            default: break
            }
        }
        let command = phrase.replacing(/\b(?:the|this|my)[ ]/, with: "")
        switch command {
        case "restart chapter", "start chapter over", "take chapter back to beginning":
            return Self(["Restart Chapter", "Replay Chapter"])
        case "show transcript", "open transcript", "view transcript", "see transcript":
            return Self(["Show Transcript", "Open Transcript", "Transcript"])
        case "hide transcript", "close transcript": return Self(["Hide Transcript", "Close Transcript"])
        case "affiche le sommaire", "zeige das inhaltsverzeichnis", "mostra l indice":
            return Self(["Table of Contents", "Contents", "Sommaire", "Inhaltsverzeichnis", "Indice"])
        case "read aloud", "read page aloud", "lies mir vor", "lis a voix haute":
            return Self(["Read Aloud", "Start Speaking", "Vorlesen", "Lire à voix haute"])
        case "swap start and end stations", "swap origin and destination", "reverse route", "reverse journey",
             "出発駅と到着駅を入れ替える", "invertir el trayecto", "tausche start und ziel":
            return Self(["Swap Stations", "Swap Stops", "Swap Origin and Destination", "Reverse Route", "出発地と目的地を入れ替え"])
        default: return nil
        }
    }

    static func conversation(_ phrase: String) -> Self? {
        let group = /(?:reply|respond|answer) (?:to )?(?:everybody|everyone|all)(?: (?:in|on) (?:this|the) thread)?/
        if phrase.wholeMatch(of: group) != nil ||
            ["reponds a tout le monde", "antworte allen", "responde a todos", "rispondi a tutti"].contains(phrase) {
            return Self(["Reply All", "Reply to All", "Allen antworten", "Répondre à tous", "Responder a todos"])
        }
        let sender = /(?:reply|respond) (?:only )?to (?:the )?sender(?: only)?/
        if phrase.wholeMatch(of: sender) != nil { return Self(["Reply", "Reply to Sender", "Antworten", "Répondre"]) }
        let forward = /(?:forward (?:this|the) (?:message|email|mail)|leite (?:diese|die) (?:mail|nachricht) weiter)/
        if phrase.wholeMatch(of: forward) != nil { return Self(["Forward", "Forward Message", "Weiterleiten"]) }
        switch phrase {
        case "raise my hand", "put my hand up", "levanta la mano", "hebe die hand":
            return Self(["Raise Hand", "Levantar la mano", "Hand heben", "Lever la main"])
        case "lower my hand", "put my hand down", "baja la mano", "senke die hand":
            return Self(["Lower Hand", "Bajar la mano", "Hand senken", "Baisser la main"])
        case "show everyone in this meeting", "show all participants", "list the participants", "참가자 보기":
            return Self(["Participants", "Show Participants", "Teilnehmer", "참가자"])
        default: return nil
        }
    }
}
