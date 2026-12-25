import Foundation

enum Vocabulary {
    static let quotes: [(Character, Character)] = [
        ("“", "”"), ("„", "“"), ("«", "»"), ("「", "」"), ("『", "』"), ("\"", "\"")
    ]

    static let stop = Set(folded([
        "stop", "halt", "stopp", "para", "detente", "arrete", "ferma", "fermati", "basta", "pare", "停止", "止めて",
        "ストップ", "중지", "멈춰", "停"
    ]))

    static let not = folded([
        "not", "dont", "don", "never", "nicht", "kein", "keine", "nie", "no", "nunca", "ne", "pas", "jamais", "non",
        "mai", "nao", "しないで", "ないで", "지 마", "지마", "말고", "不要", "别", "勿"
    ])

    static let turnOn = folded([
        "enable", "einschalten", "aktiviere", "activa", "activar", "enciende",
        "active", "activer", "allume", "attiva", "attivare", "accendi", "ative", "ativar", "ligue", "ligar",
        "オンに", "켜", "打开", "开启", "check", "tick",
        "anschalten", "encender", "allumer", "accendere", "ativa", "liga"
    ])

    static let turnOff = folded([
        "disable", "ausschalten", "deaktiviere", "desactiva", "desactivar",
        "apaga", "desactive", "desactiver", "eteins", "disattiva", "disattivare", "spegni", "desative", "desativar",
        "desligue", "desligar", "オフに", "끄", "꺼", "关闭", "关掉", "uncheck", "untick",
        "abschalten", "apagar", "eteindre", "spegnere", "desativa", "desliga"
    ])

    static let on: Set<String> = ["on", "ein", "an"]

    static let off: Set<String> = ["off", "aus", "ab"]

    static let switching = Dictionary(
        uniqueKeysWithValues: ["turn", "switch", "put"].map { ($0, english) }
            + ["schalte", "schalt", "mach", "mache", "dreh", "drehe", "stell", "stelle"].map { ($0, german) }
    )

    static let english: Set<String> = ["on", "off"]

    private static let german: Set<String> = ["ein", "an", "aus", "ab"]

    static let pressing = folded([
        "click", "press", "tap", "push", "hit", "choose", "select", "klicke", "klick", "druck", "drucke", "tippe",
        "wahle", "clic", "pulsa", "toca", "elige", "selecciona", "clique", "cliquez", "appuie", "appuyez", "touche",
        "choisis", "selectionne", "premi", "tocca", "scegli", "seleziona", "pressione", "toque", "escolha",
        "selecione", "押して", "クリック", "タップ", "選んで", "눌러", "누르기", "클릭", "선택", "点击", "点按", "按", "选择"
    ])

    static let polite: Set<String> = ["please", "the", "my", "now", "bitte", "das", "den", "die", "jetzt"]

    static let typing = folded([
        "type", "write", "enter", "fill", "schreibe", "schreib", "gib", "trage", "eingeben", "escribe", "introduce",
        "pon", "ecris", "saisis", "tape", "scrivi", "inserisci", "digita", "escreva", "digite", "入力", "입력", "输入",
        "填写"
    ])

    static let portugueseArticles: Set<String> = ["no", "as"]

    static let portugueseVerbs: Set<String> = [
        "clique", "clicar", "toque", "tocar", "pressione", "escreva", "digite", "aperte", "abra", "mostre", "escolha",
        "selecione", "ative", "desative", "ligue", "desligue", "ativa", "desativa", "liga", "desliga", "ativar",
        "desativar", "ligar", "desligar"
    ]

    static let fillers = Set((turnOn + turnOff).filter { !isUnspaced($0) }).union("""
    please the a an on in to into for of with button link tab switch field box menu now click press tap choose select
    open show go hit push type write enter fill put turn off
    bitte den die das der dem ein eine einen auf im ins am an zu taste schaltflache knopf feld menu jetzt klicke klick
    druck drucke tippe wahle offne zeige schreibe gib schalte schalt mach mache dreh drehe stell stelle aus
    reiter ab
    por favor el la los las un una en de del al boton enlace pestana campo ahora haz clic pulsa toca elige selecciona
    abre muestra escribe pon
    s il vous plait le les du des sur dans au bouton lien onglet champ maintenant clique cliquez appuie appuyez touche
    choisis selectionne ouvre montre ecris saisis l d
    per favore il lo gli i uno su nel nella pulsante scheda adesso fai premi tocca scegli seleziona apri mostra scrivi
    inserisci
    o os um uma na em botao guia agora clique pressione toque escolha selecione abra mostre escreva digite
    """.split { $0.isWhitespace }.map(String.init))

    static let unspacedFillers = folded([
        "ボタンを押して", "ボタンを", "をクリックして", "をタップして", "を押して", "を開いて", "を選んで", "をオンにして",
        "をオフにして", "に入力して", "と入力して", "ください", "と", "に", "を",
        "버튼을", "버튼", "누르기", "눌러줘", "눌러", "클릭해", "클릭", "열어줘", "열어", "선택해", "선택", "켜줘", "켜",
        "꺼줘", "꺼", "입력해", "에", "을", "를",
        "请", "点击", "点按", "按下", "按", "按钮", "打开", "选择", "开启", "关闭", "关掉", "输入", "在", "中"
    ]).sorted { $0.count > $1.count }

    static let finger = folded([
        "send", "delete", "remove", "erase", "trash", "pay", "buy", "purchase", "order", "checkout", "subscribe",
        "publish", "post", "share", "submit", "install", "uninstall", "sign out", "log out", "logout", "transfer",
        "bin", "check out", "sign off", "log off", "unsubscribe", "donate",
        "senden", "sende", "loschen", "entfernen", "papierkorb", "bezahlen", "zahlen", "kaufen", "bestellen",
        "abonnieren", "veroffentlichen", "posten", "teilen", "absenden", "installieren", "deinstallieren", "abmelden",
        "uberweisen", "abschicken", "versenden", "spenden", "abbestellen", "bestellung",
        "enviar", "eliminar", "borrar", "quitar", "papelera", "pagar", "comprar", "pedir", "suscribirse", "publicar",
        "compartir", "instalar", "desinstalar", "cerrar sesion", "transferir", "pedido", "pago", "donar",
        "suscripcion",
        "envoyer", "supprimer", "effacer", "corbeille", "payer", "acheter", "commander", "abonner", "publier",
        "partager", "valider", "installer", "desinstaller", "deconnexion", "deconnecter", "virement", "soumettre",
        "commande", "paiement", "desabonner",
        "invia", "inviare", "elimina", "eliminare", "cancella", "rimuovi", "cestino", "paga", "pagare", "acquista",
        "compra", "ordina", "abbonati", "pubblica", "condividi", "installa", "disinstalla", "esci", "trasferisci",
        "ordine", "pagamento", "acquisto", "dona",
        "excluir", "apagar", "remover", "lixeira", "assinar", "compartilhar", "sair", "encerrar sessao", "doar",
        "assinatura",
        "送信", "削除", "消去", "ゴミ箱", "支払", "購入", "注文", "登録", "公開", "投稿", "共有", "インストール",
        "ログアウト", "サインアウト", "振込", "送る", "提出", "寄付",
        "보내기", "전송", "삭제", "지우기", "휴지통", "결제", "구매", "주문", "구독", "게시", "공유", "설치", "로그아웃",
        "송금", "제출", "보내", "기부",
        "发送", "删除", "移除", "抹掉", "废纸篓", "支付", "付款", "购买", "下单", "订阅", "发布", "分享", "共享", "提交",
        "安装", "卸载", "退出登录", "注销", "转账", "寄出", "捐款", "退订"
    ])

    static let fingerInQuestions = finger + folded([
        "sent", "deleted", "removed", "erased", "paid", "purchased", "published", "posted", "shared", "installed",
        "geloscht", "loscht", "entfernt", "gesendet", "bezahlt", "gekauft", "veroffentlicht", "installiert",
        "enviado", "enviada", "envia", "eliminado", "eliminada", "eliminados", "eliminadas", "eliminara", "eliminaran",
        "borrado", "borrada", "borrara", "borraran", "instalado",
        "envoye", "envoyee", "supprime", "supprimee", "supprimes", "supprimees", "supprimera", "supprimerez", "efface",
        "effacee", "achat", "installe",
        "inviato", "inviata", "eliminato", "eliminata", "eliminati", "eliminate", "cancellato", "cancellata",
        "rimosso", "rimossa", "installato",
        "excluido", "excluida", "excluidos", "excluidas", "apagado", "apagada", "apagados", "removido", "removida"
    ])

    private static func folded(_ terms: [String]) -> [String] {
        terms.map(AskWords.fold)
    }

    static func contains(_ terms: [String], in folded: String) -> Bool {
        let words = AskWords.split(folded)
        let spaced = " " + words.joined(separator: " ") + " "
        return terms.contains { term in
            isUnspaced(term) ? folded.contains(term) : spaced.contains(" \(term) ")
        }
    }

    static func isUnspaced(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3040 ... 0x30FF).contains(scalar.value)
                || (0x3400 ... 0x9FFF).contains(scalar.value)
                || (0xAC00 ... 0xD7AF).contains(scalar.value)
        }
    }
}
