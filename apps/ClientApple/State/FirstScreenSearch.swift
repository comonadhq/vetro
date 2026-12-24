import Foundation

struct FirstScreenSearch: Equatable, Sendable {
    let macs: [PairedHostRecord]
    let functions: [FunctionHit]

    init(query: String, macs: [PairedHostRecord], facts: FunctionFacts) {
        let words = query.split(whereSeparator: \.isWhitespace)
        self.macs = words.isEmpty ? [] : macs.filter { mac in
            words.allSatisfy(mac.hostName.localizedStandardContains)
        }
        functions = VetroFunction.hits(for: query, macs: macs, facts: facts)
    }

    var isEmpty: Bool {
        macs.isEmpty && functions.isEmpty
    }
}
