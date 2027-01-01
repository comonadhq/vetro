import AccessibilityReader
import AskEngine
import CoreGraphics
import CoreML
import Foundation
import ScreenCaptureKit
import Vision

struct DesktopReading: Equatable, Sendable {
    typealias Fragment = WindowInspection.Fragment

    struct Row: Equatable, Identifiable, Sendable {
        let id: Int
        let cells: [Fragment]
        var text: String { cells.map(\.text).joined(separator: "   ") }
        var box: CGRect { cells.reduce(.null) { $0.union($1.frame) } }
    }

    let rows: [Row]
    let isImage: Bool
    let isPartial: Bool
    var suggestion: Suggestion?
    var colors: DesktopColors?
    var usesVision = false

    var sourceTitle: String { isImage ? "One window image" : "Visible text" }

    struct Suggestion: Equatable, Sendable {
        let question: String
        let row: Row
    }

    init(_ fragments: [Fragment], image: Bool, partial: Bool) {
        isImage = image
        isPartial = partial || fragments.count > 180
        let lines = fragments.prefix(180).sorted { $0.frame.midY < $1.frame.midY }
        var groups: [[Fragment]] = []
        for line in lines {
            if let other = groups.last?.first,
               abs(other.frame.midY - line.frame.midY) < min(8, min(other.frame.height, line.frame.height) / 2) {
                groups[groups.count - 1].append(line)
            } else {
                groups.append([line])
            }
        }
        rows = groups.enumerated().map { index, group in
            Row(id: index, cells: group.sorted { $0.frame.minX < $1.frame.minX })
        }
    }

    static func searchTerms(_ text: String) -> String {
        let verb = /^(?:(?:show me|highlight|click(?: on)?|press|tap|locate|find|point to) +)?(?:the +)?/
        let object = /^(?:picture|photo|image|icon) of (?:a |an |the )?/
        return text.replacing(verb.ignoresCase(), with: "")
            .replacing(object.ignoresCase(), with: "")
            .replacing(/[ ](?:button|picture|photo|icon|image)[.!?]*$/.ignoresCase(), with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"“”.!?"))
    }

    static func recognizes(_ text: String) -> Bool {
        if Question(text) != nil || DesktopExplanation.recognizes(text) || DesktopVision.subject(text) != nil {
            return true
        }
        if DesktopColors.Query(text)?.explicit == true { return true }
        let query = text.lowercased()
        return [
            "read this window",
            "read the page",
            "read this page",
            "read the document",
            "read visible text",
            "what does this say",
            "what's on this page",
            "what is on this page",
            "what does this window say",
            "how many rows",
            "which row",
            "show rows"
        ].contains {
            query.hasPrefix($0)
        }
    }

    func answer(_ question: String) -> Answer {
        if let colors { return colors.answer(question) }
        if let query = Question(question) { return query.answer(in: self) }
        if let suggestion, suggestion.question == question {
            return Answer(
                title: "Suggested answer · Row \(suggestion.row.id + 1)",
                rows: [suggestion.row],
                speakRow: true
            )
        }
        let request = question.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
        let prefixPattern = /^(?:how many rows|which rows?|show rows) */.ignoresCase()
        var filter = request.replacing(prefixPattern, with: "")
        if filter != request {
            filter = filter.replacing(/^(?:of |for |with |contain(?:ing)? |match(?:ing)? )/.ignoresCase(), with: "")
        }
        if filter == request, Self.recognizes(request) { filter = "" }
        if ["amounts", "visible amounts", "all", "rows", "visible rows"].contains(filter.lowercased()) { filter = "" }
        filter = filter.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        let found = filter.isEmpty ? rows : rows.filter { $0.text.localizedStandardContains(filter) }
        if found.isEmpty { return Answer(title: "No matching rows in this window.", rows: []) }
        let prefix = isPartial ? "At least " : ""
        return Answer(title: "\(prefix)\(found.count) visible \(found.count == 1 ? "row" : "rows")", rows: found)
    }

    static func permitsSuggestion(_ query: String) -> Bool {
        query.utf8.count <= 512 && Question(query) == nil
    }

    func matching(_ query: String, app: String, model: any AskModel) async -> Suggestion? {
        guard Self.permitsSuggestion(query), model.state == .ready, !query.isEmpty else { return nil }
        let eligible = rows.filter { $0.text.utf8.count <= 300 }
        let choices = eligible.prefix(60).map(\.text)
        guard !choices.isEmpty, !Task.isCancelled,
              let hit = try? await model.select(.evidence, from: choices, for: query, in: app),
              choices.contains(hit), !Task.isCancelled,
              let second = try? await model.select(.evidence, from: choices.reversed(), for: query, in: app),
              hit == second, !Task.isCancelled else { return nil }
        let found = eligible.filter { $0.text == hit }
        guard found.count == 1, let row = found.first else { return nil }
        return Suggestion(question: query, row: row)
    }

    struct TableValue: Equatable {
        let name: String
        let heading: String
        let cell: Fragment

        var title: String { "\(heading) · \(cell.text)" }
    }

    struct Answer: Equatable {
        let title: String
        let rows: [Row]
        var speakRow = false
        var value: TableValue?

        var spoken: String {
            if let value { return String("\(value.name). \(title)".prefix(1200)) }
            return ([title] + rows.prefix(6).map(\.text)).joined(separator: ". ").prefix(1200).description
        }
    }
}

extension DesktopReading {
    private enum Calculation: String {
        case total, lowest, highest

        func answer(_ rows: [Row], partial: Bool) -> Answer {
            guard !rows.isEmpty else { return Answer(title: "No matching rows in this window.", rows: []) }
            let values = rows.compactMap { Amount($0.text) }
            guard !partial, values.count == rows.count, let unit = values.first?.unit,
                  values.allSatisfy({ $0.unit == unit }) else {
                return Answer(title: "Check the rows. I need one clear amount per row and one currency.", rows: rows)
            }
            let numbers = values.map(\.number)
            if self == .total {
                let sum = Amount.display(numbers.reduce(.zero, +), unit: unit)
                return Answer(
                    title: "\(sum) across \(rows.count) visible \(rows.count == 1 ? "row" : "rows")",
                    rows: rows
                )
            }
            guard let value = self == .highest ? numbers.max() : numbers.min() else {
                return Answer(title: "No amounts in this window.", rows: [])
            }
            let matches = zip(rows, numbers).compactMap { $1 == value ? $0 : nil }
            let price = Amount.display(value, unit: unit)
            return Answer(title: "\(rawValue.capitalized) visible amount · \(price)", rows: matches)
        }
    }

    private struct Amount {
        let unit: String
        let number: Decimal

        init?(_ text: String) {
            let words = text.replacing("−", with: "-").split(whereSeparator: \.isWhitespace)
            let normalized = words.joined(separator: " ")
            guard !normalized.contains(/\b(?:sub[ -]?)?totals?\b/.ignoresCase()),
                  words.count(where: { $0.contains(where: \.isNumber) }) == 1
            else { return nil }
            let pattern = /(?:^|\s)(-?) ?([£€$]?) ?([0-9]{1,12}(?:\.[0-9]{1,2})?)(?=\s|$)/
            guard let value = normalized.firstMatch(of: pattern),
                  let amount = Decimal(
                      string: String(value.1) + String(value.3),
                      locale: Locale(identifier: "en_US_POSIX")
                  )
            else { return nil }
            let rest = normalized.replacingCharacters(in: value.range, with: " ")
            guard !rest.contains(/[\p{Sc}()+-]/),
                  !rest.contains(/\b(?:GBP|EUR|USD|JPY|CNY|CAD|CHF|AUD)\b/.ignoresCase()) else { return nil }
            unit = String(value.2)
            number = amount
        }

        static func display(_ amount: Decimal, unit: String) -> String {
            let digits = unit.isEmpty ? 0 : 2
            let value = abs(amount).formatted(.number.precision(.fractionLength(digits ... 2)))
            return (amount < 0 ? "−" : "") + unit + value
        }
    }

    private enum Question {
        case row(Int), last, calculate(Calculation, String), schedule(Schedule), table(TableQuestion)

        init?(_ input: String) {
            let text = input.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!")).lowercased()
            if let row = Self.rowRequest(text) {
                self = row
                return
            }
            if let schedule = Schedule(text) {
                self = .schedule(schedule)
                return
            }
            let sum = /(?:what(?: is|['’]s) the total|total|sum|how much did i spend)(?: (.+))?/
            if let match = text.wholeMatch(of: sum) {
                self = .calculate(.total, Self.filter(match.1))
                return
            }
            let request = text.replacing(/^(?:(?:what|which) is |show (?:me )?)?(?:the )?/, with: "")
            let comparison = /(highest|largest|lowest|smallest) (?:amount|price|expense)(?: (.+))?/
            if let match = request.wholeMatch(of: comparison) {
                let high = match.1 == "largest" || match.1 == "highest"
                self = .calculate(high ? .highest : .lowest, Self.filter(match.2))
                return
            }
            guard let table = TableQuestion(text) else { return nil }
            self = .table(table)
        }

        private static func filter(_ match: Substring?) -> String {
            let prefix = /^(?:of |for |with |on |contain(?:ing)? |match(?:ing)? )/
            let text = String(match ?? "").replacing(prefix, with: "")
            if ["amounts", "visible amounts", "all", "rows", "visible rows"].contains(text) { return "" }
            return text.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        }

        private static func rowRequest(_ text: String) -> Self? {
            let start = /^(?:read|show(?: me)?|what does|what is (?:in|on)) (?:the )?/
            let request = text.replacing(start, with: "").replacing(/[ ]say$/, with: "")
            if request == "last row" || request == "last line" { return .last }
            if let order = request.wholeMatch(of: /([a-z]+) (?:row|line)/),
               let index = ["first", "second", "third", "fourth", "fifth"].firstIndex(of: String(order.1)) {
                return .row(index + 1)
            }
            guard let match = request.wholeMatch(of: /(?:row|line) (?:number )?([a-z0-9]+)/) else { return nil }
            if let number = Int(match.1) { return .row(number) }
            let names = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
            return names.firstIndex(of: String(match.1)).map { .row($0 + 1) }
        }

        func answer(in reading: DesktopReading) -> Answer {
            switch self {
            case let .table(table): return table.answer(in: reading)
            case let .schedule(schedule): return schedule.answer(in: reading)
            case let .calculate(action, search):
                let found = search.isEmpty ? reading.rows : reading.rows.filter {
                    $0.text.localizedStandardContains(search)
                }
                return action.answer(found, partial: reading.isPartial)
            case .last: return Self.row(reading.rows.count).answer(in: reading)
            case let .row(number):
                guard !reading.isPartial, number > 0, number <= reading.rows.count else {
                    return Answer(title: "I couldn’t verify that row. Check the visible list.", rows: [])
                }
                return Answer(title: "Visible row \(number)", rows: [reading.rows[number - 1]], speakRow: true)
            }
        }
    }
}

enum DesktopImageReader {
    private static let maximumDimension: CGFloat = 3000

    enum Detector: Sendable { case automatic, cpu, fast }
    typealias Scan = @Sendable (CGImage, Detector) throws -> [Line]?

    struct Line: Sendable {
        let text: String
        let box: CGRect
        let confidence: Float

        func agrees(with other: Line) -> Bool {
            guard confidence >= 0.5, other.confidence >= 0.5, text == other.text else { return false }
            let overlap = box.intersection(other.box)
            return !overlap.isEmpty && overlap.width >= 0.8 * max(box.width, other.box.width)
                && overlap.height >= 0.8 * max(box.height, other.box.height)
        }
    }

    @concurrent
    static func read(
        _ frame: CGRect,
        images: [CGRect],
        lookingForPictures: Bool,
        front: FrontApp,
        while allowed: @Sendable () -> Bool
    ) async -> DesktopReading? {
        guard let image = await capture(frame, front: front, limit: maximumDimension, while: allowed)
        else { return nil }
        let answer = await recognize(
            image, frame: frame, images: images, lookingForPictures: lookingForPictures, while: allowed
        )
        return allowed() ? answer : nil
    }

    @concurrent
    static func capture(
        _ frame: CGRect, front: FrontApp, limit: CGFloat, while allowed: @Sendable () -> Bool
    ) async -> CGImage? {
        guard allowed(), frame.width >= 20, frame.height >= 20,
              let sources = try? await AskScreen.list({
                  try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
              }),
              allowed(), sources.displays.contains(where: { $0.frame.contains(frame) }) else { return nil }
        let candidates = sources.windows.filter {
            $0.owningApplication?.processID == front.processID && $0.windowLayer == 0 && $0.frame == frame
        }
        guard candidates.count == 1, let window = candidates.first else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = min(2, limit / max(frame.width, frame.height))
        config.width = Int(frame.width * scale)
        config.height = Int(frame.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard allowed(), let image = try? await AskScreen.picture({
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }), allowed() else { return nil }
        return image
    }

    static func scan(_ image: CGImage, on detector: Detector) throws -> [Line]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = detector == .fast ? .fast : .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = detector != .fast
        if detector == .cpu {
            let devices = try request.supportedComputeStageDevices[.main] ?? []
            guard let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) else { return nil }
            request.setComputeDevice(cpu, for: .main)
        }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.map { observation in
            let candidate = observation.topCandidates(1).first
            return Line(
                text: candidate?.string ?? "",
                box: observation.boundingBox,
                confidence: candidate?.confidence ?? 0
            )
        }
    }

    private static func observations(
        in image: CGImage, using scan: Scan, while allowed: @Sendable () -> Bool
    ) -> (lines: [Line], partial: Bool)? {
        for detector in [Detector.automatic, .cpu] {
            guard allowed(), !Task.isCancelled else { return nil }
            do {
                guard let results = try scan(image, detector) else { continue }
                let lines = results.filter { $0.confidence >= 0.6 }
                return (lines, lines.count != results.count)
            } catch is CancellationError {
                return nil
            } catch {
                let failure = error as NSError
                if failure.domain == VNErrorDomain, failure.code == VNErrorCode.requestCancelled.rawValue { return nil }
            }
        }
        guard allowed(), !Task.isCancelled, let first = try? scan(image, .fast) else { return nil }
        if first.isEmpty { return ([], false) }
        guard allowed(), !Task.isCancelled, let scaled = verificationImage(image),
              allowed(), !Task.isCancelled, let second = try? scan(scaled, .fast),
              allowed(), !Task.isCancelled else { return nil }
        let lines = zip(first, second).compactMap { $0.agrees(with: $1) ? $0 : nil }
        return (lines, lines.count != first.count || lines.count != second.count)
    }

    private static func verificationImage(_ image: CGImage) -> CGImage? {
        let factor: CGFloat = 1.25
        let scale = CGFloat(max(image.width, image.height)) * factor <= maximumDimension ? factor : 1 / factor
        let width = Int(CGFloat(image.width) * scale)
        let height = Int(CGFloat(image.height) * scale)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    @concurrent
    static func recognize(
        _ image: CGImage,
        frame: CGRect,
        images: [CGRect] = [],
        lookingForPictures: Bool = false,
        using scan: Scan = scan,
        while allowed: @Sendable () -> Bool = { true }
    ) async -> DesktopReading? {
        guard frame.width > 0, frame.height > 0,
              let (results, partial) = observations(in: image, using: scan, while: allowed),
              allowed(), !Task.isCancelled else { return nil }
        var lines = results.map { line -> DesktopReading.Fragment in
            let box = line.box
            let rect = CGRect(
                x: frame.minX + frame.width * box.minX,
                y: frame.minY + frame.height * (1 - box.maxY),
                width: frame.width * box.width,
                height: frame.height * box.height
            )
            return .init(text: line.text, frame: rect)
        }
        var areas = images
        if lookingForPictures, allowed(), !Task.isCancelled {
            for rect in objects(image, in: frame) where !areas.contains(where: { $0.intersects(rect) }) {
                areas.append(rect)
            }
        }
        for box in areas.prefix(10) where frame.contains(box) {
            guard allowed(), !Task.isCancelled else { return nil }
            let scaleX = CGFloat(image.width) / frame.width
            let scaleY = CGFloat(image.height) / frame.height
            let crop = CGRect(
                x: (box.minX - frame.minX) * scaleX,
                y: (box.minY - frame.minY) * scaleY,
                width: box.width * scaleX,
                height: box.height * scaleY
            )
            guard let part = image.cropping(to: crop), let label = classify(part), allowed() else { continue }
            lines.append(.init(text: "Possible image of " + label, frame: box))
        }
        guard allowed(), !Task.isCancelled else { return nil }
        return DesktopReading(lines, image: true, partial: partial)
    }

    private static func objects(_ image: CGImage, in frame: CGRect) -> [CGRect] {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let regions = request.results?.first?.salientObjects else { return [] }
        return regions.prefix(3).compactMap { region in
            let rect = region.boundingBox
            let box = CGRect(
                x: frame.minX + frame.width * rect.minX,
                y: frame.minY + frame.height * (1 - rect.maxY),
                width: frame.width * rect.width,
                height: frame.height * rect.height
            )
            guard box.width >= 40, box.height >= 40, frame.contains(box) else { return nil }
            return box
        }
    }

    private static func classify(_ image: CGImage) -> String? {
        let request = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let best = request.results?.first, best.confidence >= 0.6 else { return nil }
        return best.identifier.replacingOccurrences(of: "_", with: " ")
    }
}
