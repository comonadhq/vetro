import Foundation

struct WindowHit: Equatable, Identifiable, Sendable {
    let window: RecentWindow
    let mac: PairedHostRecord

    var id: String {
        "\(mac.publicKeyHex).\(window.id)"
    }
}

struct FirstScreenSearch: Equatable, Sendable {
    let macs: [PairedHostRecord]
    let windows: [WindowHit]
    let functions: FunctionResults

    init(query: String, macs: [PairedHostRecord], windows: [WindowHit] = [], facts: FunctionFacts) {
        let words = query.split(whereSeparator: \.isWhitespace)
        self.macs = words.isEmpty ? [] : macs.filter { mac in
            words.allSatisfy(mac.hostName.localizedStandardContains)
        }
        self.windows = words.isEmpty ? [] : windows.filter { hit in
            words.allSatisfy("\(hit.window.title) \(hit.window.appName)".localizedStandardContains)
        }
        functions = FunctionResults(query: query, macs: macs, facts: facts)
    }

    var isEmpty: Bool {
        macs.isEmpty && windows.isEmpty && functions.all.isEmpty
    }
}
