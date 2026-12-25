struct ProbeRow: Equatable {
    enum Kind: Equatable {
        case information
        case required
        case kill
    }

    let name: String
    let kind: Kind
    let hasPassed: Bool
    let detail: String

    var line: String {
        let result = kind == .information ? "info" : hasPassed ? "pass" : "FAIL"
        return "\(result)  \(name): \(detail)"
    }
}

struct ProbeVerdict: Equatable {
    static let requiredNames = ["on", "new sizes", "off", "normal end", "SIGTERM"]
    static let killCount = 3

    let rows: [ProbeRow]

    private var returnedKills: Int {
        rows.count { $0.kind == .kill && $0.hasPassed }
    }

    var hasPassed: Bool {
        returnedKills == Self.killCount && Self.requiredNames.allSatisfy { name in
            rows.contains { $0.name == name && $0.kind == .required && $0.hasPassed }
        }
    }

    private var summary: String {
        guard hasPassed else {
            return "read the rows above"
        }
        return rows.allSatisfy(\.hasPassed) ? "all other rows pass" : "all required rows pass, read the info rows"
    }

    var lastLine: String {
        "RESULT kill -9: returned \(returnedKills) of \(Self.killCount), \(summary)"
    }
}
