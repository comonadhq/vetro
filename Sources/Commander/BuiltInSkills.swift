import Foundation

public extension SkillBook {
    static let builtIn: [Skill] = files.compactMap { try? Skill(json: Data($0.utf8)) }

    static let files = [notes, mail, calendar, finder, preview, safari, reference]

    private static let notes = """
    {
      "format": 1, "id": "notes", "name": "Notes", "summary": "Write a note from any app.",
      "apps": { "com.apple.Notes": "Notes" },
      "permissions": ["app.open", "menu.run", "text.append"],
      "tasks": [
        {
          "id": "write", "title": "Write a note",
          "say": ["note down {text}", "take a note {text}", "make a note {text}", "add a note {text}",
                  "add {text} to my notes", "new note {text}"],
          "steps": [
            { "do": "app.open", "app": "com.apple.Notes" },
            { "do": "menu.run", "name": {
              "en": "New Note", "de": "Neue Notiz", "es": "Nueva nota", "fr": "Nouvelle note",
              "it": "Nuova nota", "pt": "Nova Nota", "ja": "新規メモ", "ko": "새로운 메모", "zh": "新建备忘录" } },
            { "do": "text.append", "text": "{text}" }
          ]
        },
        {
          "id": "blank", "title": "Start an empty note",
          "say": ["start a note", "take a note", "make a new note"],
          "steps": [
            { "do": "app.open", "app": "com.apple.Notes" },
            { "do": "menu.run", "name": {
              "en": "New Note", "de": "Neue Notiz", "es": "Nueva nota", "fr": "Nouvelle note",
              "it": "Nuova nota", "pt": "Nova Nota", "ja": "新規メモ", "ko": "새로운 메모", "zh": "新建备忘录" } }
          ]
        }
      ]
    }
    """

    private static let mail = """
    {
      "format": 1, "id": "mail", "name": "Mail", "summary": "Start a draft or fetch new mail. You send it yourself.",
      "apps": { "com.apple.mail": "Mail" },
      "permissions": ["app.open", "menu.run", "text.append"],
      "tasks": [
        {
          "id": "draft", "title": "Draft an email",
          "say": ["email {person} about {subject} saying {text}", "write to {person} about {subject} saying {text}"],
          "steps": [
            { "do": "app.open", "app": "com.apple.mail" },
            { "do": "menu.run", "name": {
              "en": "New Message", "de": "Neue E-Mail", "es": "Nuevo mensaje", "fr": "Nouveau message",
              "it": "Nuovo messaggio", "pt": "Nova Mensagem", "ja": "新規メッセージ", "ko": "새로운 메시지", "zh": "新建邮件" } },
            { "do": "text.append", "text": "{person}", "field": "To" },
            { "do": "text.append", "text": "{subject}", "field": "Subject" },
            { "do": "text.append", "text": "{text}", "field": "Body" }
          ]
        },
        {
          "id": "fetch", "title": "Check for new mail",
          "say": ["check my mail", "check my email", "check for new mail", "get my mail"],
          "steps": [
            { "do": "app.open", "app": "com.apple.mail" },
            { "do": "menu.run", "name": {
              "en": "Get All New Mail", "de": "Alle neuen E-Mails empfangen", "es": "Descargar todo el correo nuevo",
              "fr": "Relever tout le courrier", "it": "Ricevi tutti i nuovi messaggi",
              "pt": "Obter Todas as Novas Mensagens", "ja": "新規メールをすべて受信",
              "ko": "모든 새로운 메일 가져오기", "zh": "收取所有新邮件" } }
          ]
        }
      ]
    }
    """

    private static let calendar = """
    {
      "format": 1, "id": "calendar", "name": "Calendar", "summary": "See a day, a week or a month.",
      "apps": { "com.apple.iCal": "Calendar" },
      "permissions": ["app.open", "control.press", "window.read"],
      "tasks": [
        {
          "id": "today", "title": "Show today",
          "say": ["show my day", "show today in my calendar", "what is on today", "what's on today"],
          "steps": [
            { "do": "app.open", "app": "com.apple.iCal" },
            { "do": "control.press", "name": {
              "en": "Today", "de": "Heute", "es": "Hoy", "fr": "Aujourd’hui", "it": "Oggi", "pt": "Hoje",
              "ja": "今日", "ko": "오늘", "zh": "今天" } },
            { "do": "window.read" }
          ]
        },
        {
          "id": "week", "title": "Show this week",
          "say": ["show my week", "show the week in my calendar"],
          "steps": [
            { "do": "app.open", "app": "com.apple.iCal" },
            { "do": "control.press", "name": {
              "en": "Week", "de": "Woche", "es": "Semana", "fr": "Semaine", "it": "Settimana", "pt": "Semana",
              "ja": "週", "ko": "주", "zh": "周" } }
          ]
        },
        {
          "id": "month", "title": "Show this month",
          "say": ["show my month", "show the month in my calendar"],
          "steps": [
            { "do": "app.open", "app": "com.apple.iCal" },
            { "do": "control.press", "name": {
              "en": "Month", "de": "Monat", "es": "Mes", "fr": "Mois", "it": "Mese", "pt": "Mês",
              "ja": "月", "ko": "월", "zh": "月" } }
          ]
        }
      ]
    }
    """

    private static let finder = """
    {
      "format": 1, "id": "finder", "name": "Finder", "summary": "Go to your usual folders.",
      "apps": { "com.apple.finder": "Finder" },
      "permissions": ["app.open", "menu.run"],
      "tasks": [
        {
          "id": "desktop", "title": "Go to Desktop",
          "say": ["show my desktop", "open my desktop", "go to my desktop",
                  "show desktop", "open desktop", "go to desktop"],
          "steps": [
            { "do": "app.open", "app": "com.apple.finder" },
            { "do": "menu.run", "name": {
              "en": "Desktop", "de": "Schreibtisch", "es": "Escritorio", "fr": "Bureau",
              "it": "Scrivania", "pt": "Mesa", "ja": "デスクトップ", "ko": "데스크탑", "zh": "桌面" } }
          ]
        },
        {
          "id": "downloads", "title": "Go to Downloads",
          "say": ["show my downloads", "open my downloads", "go to my downloads",
                  "show downloads", "open downloads", "go to downloads"],
          "steps": [
            { "do": "app.open", "app": "com.apple.finder" },
            { "do": "menu.run", "name": {
              "en": "Downloads", "de": "Downloads", "es": "Descargas", "fr": "Téléchargements",
              "it": "Download", "pt": "Transferências", "ja": "ダウンロード", "ko": "다운로드", "zh": "下载" } }
          ]
        },
        {
          "id": "documents", "title": "Go to Documents",
          "say": ["show my documents", "open my documents", "go to my documents",
                  "show documents", "open documents", "go to documents"],
          "steps": [
            { "do": "app.open", "app": "com.apple.finder" },
            { "do": "menu.run", "name": {
              "en": "Documents", "de": "Dokumente", "es": "Documentos", "fr": "Documents",
              "it": "Documenti", "pt": "Documentos", "ja": "書類", "ko": "문서", "zh": "文稿" } }
          ]
        },
        {
          "id": "recents", "title": "Show recent files",
          "say": ["show my recent files", "open my recent files", "show recent files"],
          "steps": [
            { "do": "app.open", "app": "com.apple.finder" },
            { "do": "menu.run", "name": "Recents" }
          ]
        },
        {
          "id": "window", "title": "Open a new Finder window",
          "say": ["open a finder window", "new finder window", "open a new finder window"],
          "steps": [
            { "do": "app.open", "app": "com.apple.finder" },
            { "do": "menu.run", "name": "New Finder Window" }
          ]
        }
      ]
    }
    """

    private static let preview = """
    {
      "format": 1, "id": "preview", "name": "Preview", "summary": "Move through a document.",
      "apps": { "com.apple.Preview": "Preview" },
      "permissions": ["menu.run"],
      "tasks": [
        {
          "id": "fit", "title": "Fit the page to the window",
          "say": ["fit the page", "fit to window", "show the whole page"],
          "steps": [{ "do": "menu.run", "name": {
            "en": "Zoom to Fit", "de": "Größe an Fenster anpassen", "es": "Ajustar a la ventana",
            "fr": "Adapter à la fenêtre", "it": "Adatta alla finestra", "pt": "Ajustar à Janela",
            "ja": "ウインドウに合わせる", "ko": "크기에 맞게 확대/축소", "zh": "缩放至窗口大小" } }]
        },
        {
          "id": "next", "title": "Next page or picture",
          "say": ["next one", "next picture", "next image", "next item"],
          "steps": [{ "do": "menu.run", "name": {
            "en": "Next Item", "de": "Nächstes Objekt", "es": "Ítem siguiente", "fr": "Élément suivant",
            "it": "Elemento successivo", "pt": "Item Seguinte", "ja": "次の項目", "ko": "다음 항목", "zh": "下一项" } }]
        },
        {
          "id": "previous", "title": "Previous page or picture",
          "say": ["previous one", "previous picture", "previous image", "previous item"],
          "steps": [{ "do": "menu.run", "name": {
            "en": "Previous Item", "de": "Vorheriges Objekt", "es": "Ítem anterior", "fr": "Élément précédent",
            "it": "Elemento precedente", "pt": "Item Anterior", "ja": "前の項目", "ko": "이전 항목", "zh": "上一项" } }]
        }
      ]
    }
    """

    private static let safari = """
    {
      "format": 1, "id": "safari", "name": "Safari", "summary": "Tabs and pages in Safari.",
      "apps": { "com.apple.Safari": "Safari" },
      "permissions": ["menu.run"],
      "tasks": [
        {
          "id": "reopen", "title": "Reopen the last closed tab",
          "say": ["reopen that tab", "bring back that tab", "reopen the last tab", "open the last closed tab"],
          "steps": [{ "do": "menu.run", "name": "Reopen Last Closed Tab" }]
        },
        {
          "id": "reader", "title": "Show Reader",
          "say": ["make this easier to read", "show reader", "reader view"],
          "steps": [{ "do": "menu.run", "name": "Show Reader" }]
        }
      ]
    }
    """

    private static let reference = """
    {
      "format": 1, "id": "reference", "name": "Look Up", "summary": "Search a site. It gets your words.",
      "apps": {},
      "sites": ["en.wikipedia.org", "www.openstreetmap.org", "en.wiktionary.org"],
      "permissions": ["web.open"],
      "tasks": [
        {
          "id": "article", "title": "Look up on Wikipedia",
          "say": ["look up {query} on wikipedia", "look up {query}"],
          "steps": [{ "do": "web.open", "site": "en.wikipedia.org", "path": "/w/index.php",
                      "query": "search", "text": "{query}" }]
        },
        {
          "id": "map", "title": "Find on a map",
          "say": ["find {place} on a map", "find {place} on the map", "show {place} on the map"],
          "steps": [{ "do": "web.open", "site": "www.openstreetmap.org", "path": "/search",
                      "query": "query", "text": "{place}" }]
        },
        {
          "id": "word", "title": "Define a word",
          "say": ["define {word}", "look up the word {word}"],
          "steps": [{ "do": "web.open", "site": "en.wiktionary.org", "path": "/w/index.php",
                      "query": "search", "text": "{word}" }]
        }
      ]
    }
    """
}
