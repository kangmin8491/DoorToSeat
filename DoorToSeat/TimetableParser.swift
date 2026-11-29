import CoreGraphics
import Foundation
import Vision

/// A class read from a timetable screenshot, before the student confirms it.
nonisolated struct ImportedClass: Identifiable, Sendable {
    var id = UUID()
    var include = true
    var title: String
    var roomText: String
    var weekday: Int
    var startMinute: Int
}

/// Reads a weekly timetable screenshot on the device (no server).
///
/// 1. Apple Vision recognizes each line of text and where it is. A line that starts
///    with an hour label ("1 의료인의리") is split so the label stays in the time column.
/// 2. Weekday headers (Mon…Sun, 월…일) give the x position of each day column.
/// 3. Hour labels on the left give a straight line from vertical position to time of day.
/// 4. Text in each column is split into class blocks: a new block starts after a gap
///    or where a larger (title) line follows smaller text. Title lines are joined into the
///    class name; the rest becomes the room (a campus prefix like "전주:" is dropped).
/// The student always confirms the result.
nonisolated enum TimetableParser {
    nonisolated struct Token: Sendable {
        let text: String
        /// Normalized 0…1, origin at the top-left.
        let rect: CGRect
        var midX: Double { Double(rect.midX) }
        var top: Double { Double(rect.minY) }
        var bottom: Double { Double(rect.maxY) }
        var height: Double { Double(rect.height) }

        /// Approximate font size: width per character. Box heights shift when an hour label
        /// shares the line, but widths stay reliable. Hangul counts as one unit, Latin and
        /// digits as about half.
        var fontSize: Double {
            let units = text.reduce(0.0) { sum, ch in
                if ch == " " { return sum + 0.3 }
                if ch.isASCII { return sum + (ch.isLetter || ch.isNumber ? 0.6 : 0.35) }
                return sum + 1.0
            }
            return units > 0 ? Double(rect.width) / units : 0
        }
    }

    nonisolated struct Report: Sendable {
        var classes: [ImportedClass]
        var weekdays: [Int]
        var hours: [Int]
    }

    nonisolated enum ParseError: LocalizedError {
        case noText, noWeekdays, noHours

        var errorDescription: String? {
            switch self {
            case .noText: return "No text was found in the image."
            case .noWeekdays: return "Couldn't find weekday headers (Mon, Tue… or 월, 화…). Try a screenshot that shows the whole week."
            case .noHours: return "Couldn't find the hour labels on the left side of the timetable."
            }
        }
    }

    // MARK: Text recognition

    static func recognize(_ image: CGImage) throws -> [Token] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.automaticallyDetectsLanguage = false
        // Language correction helps Korean words; class names and rooms are mostly real words.
        request.usesLanguageCorrection = true
        // The default skips text smaller than about 1/32 of the image height,
        // which drops almost everything inside timetable blocks.
        request.minimumTextHeight = 0
        let handler = VNImageRequestHandler(cgImage: enlarged(image), options: [:])
        try handler.perform([request])

        var tokens: [Token] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let raw = candidate.string
            let words = raw.split(separator: " ", omittingEmptySubsequences: true)
            // "1 의료인의리": the hour label and the class text share a line. Split them.
            if words.count >= 2, parseHour(String(words[0])) != nil {
                let labelRange = words[0].startIndex..<words[0].endIndex
                let restRange = words[1].startIndex..<raw.endIndex
                if let labelBox = try? candidate.boundingBox(for: labelRange)?.boundingBox,
                   let restBox = try? candidate.boundingBox(for: restRange)?.boundingBox {
                    // Sub-range boxes are only reliable horizontally; keep the line's own height.
                    let line = topLeft(observation.boundingBox)
                    let label = topLeft(labelBox)
                    let rest = topLeft(restBox)
                    tokens.append(Token(text: String(words[0]),
                                        rect: CGRect(x: label.minX, y: line.minY, width: label.width, height: line.height)))
                    tokens.append(Token(text: String(raw[restRange]).trimmingCharacters(in: .whitespaces),
                                        rect: CGRect(x: rest.minX, y: line.minY, width: rest.width, height: line.height)))
                    continue
                }
            }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                tokens.append(Token(text: text, rect: topLeft(observation.boundingBox)))
            }
        }
        return tokens
    }

    /// Vision uses a bottom-left origin; the parser uses top-left.
    static func topLeft(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    /// Screenshots have small, low-contrast text; doubling the size helps recognition.
    static func enlarged(_ image: CGImage) -> CGImage {
        let factor = image.width < 1600 ? 2 : 1
        guard factor > 1 else { return image }
        let width = image.width * factor
        let height = image.height * factor
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    // MARK: Parsing

    static func parse(_ tokens: [Token]) throws -> Report {
        let headers = try findWeekdayHeaders(tokens)
        let headerBottom = headers.map(\.bottom).max() ?? 0
        let columnXs = headers.map(\.x).sorted()
        let columnWidth = columnXs.count > 1
            ? zip(columnXs.dropFirst(), columnXs).map { $0 - $1 }.reduce(0, +) / Double(columnXs.count - 1)
            : 0.15
        let gridLeft = (columnXs.first ?? 0) - columnWidth / 2
        // Hour labels sit left of the grid; text inside the first column starts right of its edge.
        let inTimeColumn: (Token) -> Bool = { Double($0.rect.maxX) <= gridLeft + columnWidth * 0.05 }

        let below = tokens.filter { $0.top > headerBottom - 0.002 }
        let hourTokens = below.filter(inTimeColumn)
        let scale = try hourScale(hourTokens)

        let body = below.filter { !inTimeColumn($0) && !isHeader($0.text) }
        var results: [ImportedClass] = []
        for header in headers {
            let column = body
                .filter { abs($0.midX - header.x) < columnWidth * 0.55 }
                .sorted { $0.top < $1.top }
            let isTitle = titleTest(column)
            for block in groupIntoBlocks(column, isTitle: isTitle) {
                guard let first = block.first else { continue }
                let (title, room) = describe(block, isTitle: isTitle)
                let minute = roundToQuarter(scale.minutes(first.top))
                guard !title.isEmpty, minute >= 5 * 60, minute <= 23 * 60 else { continue }
                results.append(ImportedClass(title: title, roomText: room, weekday: header.weekday, startMinute: minute))
            }
        }

        // A short block may cut the room off ("공용관(치과", "정보화").
        // Same class elsewhere in the week: take its full room.
        // Another class: take only the building name — never borrow its room number.
        func squeezed(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        let original = results
        for i in results.indices {
            let short = squeezed(results[i].roomText)
            guard !short.isEmpty else { continue }
            let sameClass = original.filter { $0.title == results[i].title }.map(\.roomText)
            let longerSame = sameClass.filter { squeezed($0).count > short.count && squeezed($0).hasPrefix(short) }
            if let best = longerSame.max(by: { $0.count < $1.count }) {
                results[i].roomText = best
                continue
            }
            let buildings = original.map { splitRoom($0.roomText).building }
            let longerBuilding = buildings.filter { squeezed($0).count > short.count && squeezed($0).hasPrefix(short) }
            if let best = longerBuilding.max(by: { $0.count < $1.count }) {
                results[i].roomText = best
            }
        }

        var seen = Set<String>()
        let classes = results
            .filter { seen.insert("\($0.weekday)-\($0.startMinute)-\($0.title)").inserted }
            .sorted { ($0.weekday, $0.startMinute) < ($1.weekday, $1.startMinute) }
        return Report(classes: classes, weekdays: headers.map(\.weekday), hours: scale.hours)
    }

    // MARK: Weekday headers

    static let weekdayWords: [String: Int] = [
        "일": 1, "월": 2, "화": 3, "수": 4, "목": 5, "금": 6, "토": 7,
        "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7,
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
    ]

    static func weekday(of word: String) -> Int? {
        var w = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
        if w.hasSuffix("요일") { w = String(w.dropLast(2)) }
        return weekdayWords[w]
    }

    static func isHeader(_ text: String) -> Bool {
        let parts = text.split(separator: " ").map(String.init)
        return !parts.isEmpty && parts.allSatisfy { weekday(of: $0) != nil }
    }

    nonisolated struct Header { let weekday: Int; let x: Double; let top: Double; let bottom: Double }

    /// Finds the row of weekday labels. A token may hold several days ("월 화 수"),
    /// in which case they are spread evenly across its width.
    static func findWeekdayHeaders(_ tokens: [Token]) throws -> [Header] {
        var candidates: [Header] = []
        for t in tokens {
            let parts = t.text.split(separator: " ").map(String.init)
            let days = parts.compactMap { weekday(of: $0) }
            guard !days.isEmpty, days.count == parts.count else { continue }
            let step = Double(t.rect.width) / Double(days.count)
            for (i, day) in days.enumerated() {
                candidates.append(Header(weekday: day, x: Double(t.rect.minX) + step * (Double(i) + 0.5),
                                         top: t.top, bottom: t.bottom))
            }
        }
        var bestRow: [Header] = []
        for c in candidates {
            let row = candidates.filter { abs($0.top - c.top) < 0.02 }
            if Set(row.map(\.weekday)).count > Set(bestRow.map(\.weekday)).count {
                bestRow = row
            }
        }
        var byDay: [Int: Header] = [:]
        for h in bestRow where byDay[h.weekday] == nil { byDay[h.weekday] = h }
        guard byDay.count >= 2 else { throw ParseError.noWeekdays }
        return byDay.values.sorted { $0.x < $1.x }
    }

    // MARK: Hour labels

    nonisolated struct Scale: Sendable {
        let slope: Double
        let intercept: Double
        let hours: [Int]
        func minutes(_ y: Double) -> Double { intercept + slope * y }
    }

    /// Fits a straight line through the hour labels (vertical position → minutes after midnight),
    /// then drops labels more than 20 minutes off the line and fits again.
    static func hourScale(_ tokens: [Token]) throws -> Scale {
        var labels: [(y: Double, hour: Int, pm: Bool?)] = []
        for t in tokens.sorted(by: { $0.top < $1.top }) {
            if let parsed = parseHour(t.text) {
                labels.append((t.top, parsed.hour, parsed.pm))
            }
        }
        // Turn 12-hour labels into a rising 24-hour sequence: 9, 10, 11, 12, 1 → 13, 2 → 14 …
        var points: [(y: Double, minutes: Double, hour: Int)] = []
        var previous = -1
        for label in labels {
            var hour = label.hour
            if label.pm == true, hour < 12 { hour += 12 }
            if label.pm == false, hour == 12 { hour = 0 }
            if label.pm == nil {
                if previous < 0, hour < 7 { hour += 12 }
                while hour <= previous, hour < 24 { hour += 12 }
            }
            guard hour > previous, hour <= 24 else { continue }
            previous = hour
            points.append((label.y, Double(hour * 60), hour))
        }
        guard var fit = linearFit(points.map { ($0.y, $0.minutes) }) else { throw ParseError.noHours }
        let kept = points.filter { abs(fit.intercept + fit.slope * $0.y - $0.minutes) <= 20 }
        if kept.count >= 2, kept.count < points.count, let refit = linearFit(kept.map { ($0.y, $0.minutes) }) {
            fit = refit
        }
        guard fit.slope > 0 else { throw ParseError.noHours }
        return Scale(slope: fit.slope, intercept: fit.intercept, hours: kept.map(\.hour))
    }

    static func linearFit(_ points: [(Double, Double)]) -> (slope: Double, intercept: Double)? {
        guard points.count >= 2 else { return nil }
        let n = Double(points.count)
        let meanX = points.map(\.0).reduce(0, +) / n
        let meanY = points.map(\.1).reduce(0, +) / n
        let sxx = points.map { ($0.0 - meanX) * ($0.0 - meanX) }.reduce(0, +)
        let sxy = points.map { ($0.0 - meanX) * ($0.1 - meanY) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let slope = sxy / sxx
        return (slope, meanY - slope * meanX)
    }

    /// Accepts "9", "09", "9:00", "9시", "9AM", "9 PM", "오전 9시", "오후 1시".
    static func parseHour(_ text: String) -> (hour: Int, pm: Bool?)? {
        var s = text.lowercased().replacingOccurrences(of: " ", with: "")
        var pm: Bool?
        if s.hasPrefix("오전") { pm = false; s.removeFirst(2) }
        if s.hasPrefix("오후") { pm = true; s.removeFirst(2) }
        if s.hasSuffix("am") { pm = false; s.removeLast(2) }
        if s.hasSuffix("pm") { pm = true; s.removeLast(2) }
        if s.hasSuffix("시") { s.removeLast() }
        if s.hasSuffix(":00") { s.removeLast(3) }
        guard !s.isEmpty, s.count <= 2, s.allSatisfy(\.isNumber), let hour = Int(s), (0...24).contains(hour) else {
            return nil
        }
        return (hour, pm)
    }

    // MARK: Class blocks

    /// Class names are printed larger than the details under them.
    /// A line with a colon ("전주:자연과학") or only digits is a detail line, never a title.
    static func titleTest(_ column: [Token]) -> (Token) -> Bool {
        guard !column.isEmpty else { return { _ in false } }
        let sizes = column.map(\.fontSize).sorted()
        let bodySize = sizes[sizes.count / 4]
        return { t in
            let detail = t.text.contains(":") || t.text.contains("：") || t.text.allSatisfy { $0.isNumber || $0 == " " }
            return !detail && t.fontSize > bodySize * 1.12
        }
    }

    /// Splits a column's lines (top to bottom) into class blocks.
    static func groupIntoBlocks(_ column: [Token], isTitle: (Token) -> Bool) -> [[Token]] {
        guard !column.isEmpty else { return [] }
        let heights = column.map(\.height).sorted()
        let lineHeight = heights[heights.count / 2]
        var blocks: [[Token]] = []
        var previous: Token?
        for t in column {
            let gap = previous.map { t.top - $0.bottom } ?? .infinity
            let titleAfterDetails = isTitle(t) && !(previous.map(isTitle) ?? false)
            if blocks.isEmpty || gap > lineHeight * 0.9 || titleAfterDetails {
                blocks.append([t])
            } else {
                blocks[blocks.count - 1].append(t)
            }
            previous = t
        }
        return blocks
    }

    /// Leading title lines form the class name; the rest is the room.
    static func describe(_ block: [Token], isTitle: (Token) -> Bool) -> (title: String, room: String) {
        var titleLines: [String] = []
        var rest: [String] = []
        for t in block {
            if rest.isEmpty && (titleLines.isEmpty || isTitle(t)) {
                titleLines.append(t.text)
            } else {
                rest.append(t.text)
            }
        }
        return (joinLines(titleLines), cleanRoom(joinLines(rest)))
    }

    /// Text in narrow cells wraps anywhere, so lines are joined without a space,
    /// except before a line that is only a number ("…4호관)" + "214") or between English words.
    static func joinLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard let first = l.first else { continue }
            if let last = result.last {
                let numberLine = l.allSatisfy(\.isNumber)
                if (numberLine && !last.isNumber) || (last.isASCII && last.isLetter && first.isASCII && first.isLetter) {
                    result += " "
                }
            }
            result += l
        }
        return result
    }

    /// Drops a short campus prefix such as "전주:" and extra spaces.
    static func cleanRoom(_ text: String) -> String {
        var t = text
        if let colon = t.firstIndex(where: { $0 == ":" || $0 == "：" }), t.distance(from: t.startIndex, to: colon) <= 6 {
            t = String(t[t.index(after: colon)...])
        }
        return t.split(separator: " ").joined(separator: " ")
    }

    /// "의학계열공용관(치과대학 4호관) 214" → building "의학계열공용관(치과대학 4호관)", room "214".
    static func splitRoom(_ text: String) -> (building: String, name: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let space = t.lastIndex(of: " ") {
            let tail = t[t.index(after: space)...]
            if let f = tail.first, f.isNumber {
                return (String(t[..<space]).trimmingCharacters(in: .whitespaces), String(tail))
            }
        }
        let digits = t.reversed().prefix { $0.isNumber }
        if !digits.isEmpty, digits.count < t.count {
            return (String(t.dropLast(digits.count)), String(digits.reversed()))
        }
        return ("", t)
    }

    static func roundToQuarter(_ minutes: Double) -> Int {
        Int((minutes / 15).rounded()) * 15
    }
}
