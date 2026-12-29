public enum SpokenPlace {
    private static let ordinals = ["first", "second", "third", "fourth", "fifth"]
    private static let numbers = ["one", "two", "three", "four", "five"]

    public static func index(in said: String, of count: Int) -> Int? {
        guard count > 1 else { return nil }
        let text = said.folded().replacing(/[.!?]+$/, with: "")
        if text.wholeMatch(of: /(?:the )?last(?: one)?/) != nil { return count - 1 }
        let form = /(?:(?:choose|select|click|press|take|use) )?(?:(?:the )?([a-z]+)(?: one)?|(?:number|option) (.+))/
        guard let match = text.wholeMatch(of: form) else { return nil }
        let index: Int? = if let number = match.2 {
            Int(number).map { $0 - 1 } ?? numbers.firstIndex(of: String(number))
        } else {
            match.1.flatMap { ordinals.firstIndex(of: String($0)) }
        }
        return index.flatMap { (0 ..< count).contains($0) ? $0 : nil }
    }
}
