import Foundation

public enum QuickEntryCommand: String, Sendable {
    case category = "!"
    case account = "/"
    case amount = "="
}

public struct QuickEntryParseResult: Equatable, Sendable {
    public let text: String
    public let title: String
    public let kind: EntryKind?
    public let date: Date?
    public let amount: Money?
    public let categoryQuery: String?
    public let accountQuery: String?
    public let amountQuery: String?
    public let activeCommand: QuickEntryCommand?

    fileprivate let segments: [QuickEntrySegment]

    public func removingCommand(_ command: QuickEntryCommand, preservingTrailingSpace: Bool = false) -> String {
        let remainder = segments.filter { $0.command != command }.map(\.text).joined()
        let trimmed = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        if preservingTrailingSpace, !trimmed.isEmpty,
           segments.last?.command == command || remainder.last?.isWhitespace == true {
            return trimmed + " "
        }
        return trimmed
    }
}

fileprivate struct QuickEntrySegment: Equatable, Sendable {
    let command: QuickEntryCommand?
    let value: String

    var text: String { (command?.rawValue ?? "") + value }
    var query: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
}

public enum QuickEntryParser {
    /// Recognized dates and kinds are removed from the editable text. Amounts remain editable
    /// until finalization. Inline commands also expose their own queries independently.
    public static func parse(
        _ text: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        finalize: Bool = false,
        completeTrailingToken: Bool = false
    ) -> QuickEntryParseResult {
        let input = segments(in: text)
        let hasExplicitAmount = input.contains { $0.command == .amount }
        let tokens = input.enumerated().map { index, segment in
            analyze(
                segment, now: now, calendar: calendar,
                completeTrailingToken: finalize || completeTrailingToken || index < input.count - 1,
                allowsImplicitAmount: !hasExplicitAmount && segment.command == nil
            )
        }

        // “Доход перевод” still records income titled “перевод”.
        let hasIncomeOrExpense = tokens.contains { item in
            item.types.contains { $0.kind == .income || $0.kind == .expense }
        }
        let chosenTypes = tokens.map { item in
            hasIncomeOrExpense ? item.types.filter { $0.kind == .income || $0.kind == .expense } : item.types
        }
        let segments = input.indices.map { index -> QuickEntrySegment in
            let segment = input[index]
            let item = tokens[index]
            var ranges = chosenTypes[index].map(\.range) + item.dates.map(\.range)
            if finalize, let amount = item.implicitAmount { ranges.append(amount.range) }
            let amountRange = item.implicitAmount?.range ?? item.explicitAmountPrefix
            let value = removing(ranges, from: segment.value, preservingSeparatorAfter: finalize ? nil : amountRange)
            return QuickEntrySegment(command: segment.command, value: value)
        }

        let body = segments[0].value
        let implicitAmount = tokens[0].implicitAmount
        let title = finalize ? body : removing(
            chosenTypes[0].map(\.range) + tokens[0].dates.map(\.range) + (implicitAmount.map { [$0.range] } ?? []),
            from: input[0].value
        )
        let amountQuery = segments.last { $0.command == .amount }?.query
        let enteredAmount = amountQuery == nil ? implicitAmount?.amount : amountQuery.flatMap(explicitAmount)
        let visibleText = segments.map(\.text).joined()

        return QuickEntryParseResult(
            text: finalize ? visibleText.trimmingCharacters(in: .whitespacesAndNewlines) : visibleText,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: chosenTypes.joined().last?.kind,
            date: tokens.compactMap { $0.dates.last?.date }.last,
            amount: enteredAmount,
            categoryQuery: segments.last { $0.command == .category }?.query,
            accountQuery: segments.last { $0.command == .account }?.query,
            amountQuery: amountQuery,
            activeCommand: segments.last?.command,
            segments: segments
        )
    }

    private static func segments(in text: String) -> [QuickEntrySegment] {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        let incompleteDateSlash = incompleteSlashDatePattern.firstMatch(in: text, range: range)
            .map { NSMaxRange($0.range) - 1 }
        var result: [QuickEntrySegment] = []
        var command: QuickEntryCommand?
        var start = 0

        for marker in markerPattern.matches(in: text, range: range) {
            let location = marker.range.location
            guard let next = QuickEntryCommand(rawValue: source.substring(with: marker.range)) else { continue }
            if next == .account {
                let insideDate = location > 0 && location + 1 < source.length
                    && (48...57).contains(source.character(at: location - 1))
                    && (48...57).contains(source.character(at: location + 1))
                if insideDate || location == incompleteDateSlash { continue }
            }
            result.append(QuickEntrySegment(
                command: command,
                value: source.substring(with: NSRange(location: start, length: location - start))
            ))
            start = NSMaxRange(marker.range)
            command = next
        }

        result.append(QuickEntrySegment(command: command, value: source.substring(from: start)))
        return result
    }

    private struct SegmentTokens {
        let types: [(kind: EntryKind, range: NSRange)]
        let dates: [DateCandidate]
        let implicitAmount: (amount: Money, range: NSRange)?
        let explicitAmountPrefix: NSRange?
    }

    private static func analyze(
        _ segment: QuickEntrySegment,
        now: Date,
        calendar: Calendar,
        completeTrailingToken: Bool,
        allowsImplicitAmount: Bool
    ) -> SegmentTokens {
        let text = segment.value
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        let readsKind = segment.command == nil || segment.command == .amount
        let types = readsKind ? typePattern.matches(in: text, range: range).compactMap { match -> (EntryKind, NSRange)? in
            guard completeTrailingToken || NSMaxRange(match.range) < source.length,
                  let kind = kinds[source.substring(with: match.range).lowercased()] else { return nil }
            return (kind, match.range)
        } : []
        let amountPrefix: NSRange? = segment.command == .amount
            ? amountPattern.firstMatch(in: text, range: range).flatMap { match in
                source.substring(to: match.range.location).allSatisfy(\.isWhitespace) ? match.range : nil
            }
            : nil
        let scannedDates = dates(in: text, now: now, calendar: calendar)
        // After a category marker, a standalone date can be the whole category name.
        let isCategoryName = segment.command == .category && scannedDates.contains { candidate in
            source.substring(with: candidate.range) == segment.query
        }
        let candidates = isCategoryName ? [] : scannedDates.filter { candidate in
            amountPrefix.map { NSIntersectionRange($0, candidate.range).length == 0 } ?? true
        }
        let completed = candidates.filter {
            $0.date != nil && (completeTrailingToken || NSMaxRange($0.range) < source.length)
        }
        let amounts = allowsImplicitAmount ? amountPattern.matches(in: text, range: range).compactMap {
            match -> (amount: Money, range: NSRange, currency: Bool)? in
            guard !candidates.contains(where: { NSIntersectionRange(match.range, $0.range).length > 0 }),
                  let value = amount(from: source.substring(with: match.range(at: 1))) else { return nil }
            return (value, match.range, match.range(at: 2).location != NSNotFound)
        } : []
        let implicit = amounts.last(where: \.currency) ?? amounts.last
        return SegmentTokens(
            types: types, dates: completed, implicitAmount: implicit.map { ($0.amount, $0.range) },
            explicitAmountPrefix: amountPrefix
        )
    }

    private static func explicitAmount(_ text: String) -> Money? {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        guard let match = amountPattern.firstMatch(in: text, range: range),
              match.range == range else { return nil }
        return amount(from: source.substring(with: match.range(at: 1)))
    }

    private struct DateCandidate {
        let range: NSRange
        let date: Date?
    }

    private static let relativeOffsets = [
        "позавчера": -2, "вчера": -1, "сегодня": 0, "завтра": 1, "послезавтра": 2
    ]

    private static func dates(in text: String, now: Date, calendar: Calendar) -> [DateCandidate] {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        let today = calendar.startOfDay(for: now)

        let relative = relativeDatePattern.matches(in: text, range: range).map { match in
            let token = source.substring(with: match.range).lowercased()
            let date = relativeOffsets[token].flatMap { offset in
                calendar.date(byAdding: .day, value: offset, to: today).map { calendar.startOfDay(for: $0) }
            }
            return DateCandidate(range: match.range, date: date)
        }
        let numeric = numericDatePattern.matches(in: text, range: range).compactMap { match -> DateCandidate? in
            guard let day = Int(source.substring(with: match.range(at: 1))),
                  let month = Int(source.substring(with: match.range(at: 3))) else { return nil }
            let year = capturedYear(in: source, at: match.range(at: 4))
            // A decimal such as 13.95 is a price, not a calendar date.
            guard year != nil || ((1...31).contains(day) && (1...12).contains(month)) else { return nil }
            let date = calendarDate(day: day, month: month, year: year, near: today, calendar: calendar)
            return DateCandidate(range: match.range, date: date)
        }
        let named = namedDatePattern.matches(in: text, range: range).compactMap { match -> DateCandidate? in
            guard let day = namedDay(source.substring(with: match.range(at: 1))),
                  let month = months[source.substring(with: match.range(at: 2)).lowercased()] else { return nil }
            let year = capturedYear(in: source, at: match.range(at: 3))
            let date = calendarDate(day: day, month: month, year: year, near: today, calendar: calendar)
            return DateCandidate(range: match.range, date: date)
        }

        return (relative + numeric + named).sorted { $0.range.location < $1.range.location }
    }

    private static func capturedYear(in source: NSString, at range: NSRange) -> Int? {
        guard range.location != NSNotFound, let year = Int(source.substring(with: range)) else { return nil }
        return range.length == 2 ? 2000 + year : year
    }

    private static func calendarDate(
        day: Int, month: Int, year: Int?, near today: Date, calendar: Calendar
    ) -> Date? {
        func date(in year: Int) -> Date? {
            guard (1...9999).contains(year),
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else {
                return nil
            }
            let resolved = calendar.dateComponents([.year, .month, .day], from: date)
            guard resolved.year == year, resolved.month == month, resolved.day == day else { return nil }
            return calendar.startOfDay(for: date)
        }
        if let year { return date(in: year) }
        let currentYear = calendar.component(.year, from: today)
        return [currentYear, currentYear - 1, currentYear + 1]
            .compactMap { date(in: $0) }
            .min { abs($0.timeIntervalSince(today)) < abs($1.timeIntervalSince(today)) }
    }

    private static func namedDay(_ token: String) -> Int? {
        if let number = Int(token.prefix(while: { $0.isASCII && $0.isNumber })) { return number }
        let words = token.lowercased().split(whereSeparator: \.isWhitespace)
        guard let last = words.last, let ordinal = ordinals[String(last)] else { return nil }
        if words.count == 1 { return ordinal }
        if words.first == "двадцать", (1...9).contains(ordinal) { return 20 + ordinal }
        if words.first == "тридцать", ordinal == 1 { return 31 }
        return nil
    }

    private static func amount(from text: String) -> Money? {
        let normalized = text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard let integer = parts.first, let rubles = Money(integer) else { return nil }
        let (base, overflow) = rubles.multipliedReportingOverflow(by: 100)
        guard !overflow else { return nil }

        let fraction = parts.count == 2 ? parts[1] : ""
        let kopecks = (Money(fraction) ?? 0) * (fraction.count == 1 ? 10 : 1)
        let (amount, sumOverflow) = base.addingReportingOverflow(kopecks)
        return !sumOverflow && amount > 0 ? amount : nil
    }

    private static func removing(
        _ ranges: [NSRange], from text: String, preservingSeparatorAfter amountRange: NSRange? = nil
    ) -> String {
        guard !ranges.isEmpty else { return text }
        let remainder = NSMutableString(string: text)
        let spaces = CharacterSet.whitespaces
        var spans: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let previous = spans.last, range.location <= NSMaxRange(previous) {
                spans[spans.count - 1] = NSUnionRange(previous, range)
            } else {
                spans.append(range)
            }
        }

        func isSpace(at index: Int) -> Bool {
            Unicode.Scalar(remainder.character(at: index)).map(spaces.contains) ?? false
        }

        for range in spans.reversed() {
            var start = range.location
            var end = NSMaxRange(range)
            while start > 0 && isSpace(at: start - 1) { start -= 1 }
            if start == 0 {
                while end < remainder.length && isSpace(at: end) { end += 1 }
            } else if end == remainder.length, let amountRange, start == NSMaxRange(amountRange) {
                start = range.location
            }
            remainder.deleteCharacters(in: NSRange(location: start, length: end - start))
        }

        return remainder as String
    }

    private static let ordinalForms = [
        ["первого", "первое"], ["второго", "второе"], ["третьего", "третье"],
        ["четвёртого", "четвертого", "четвёртое", "четвертое"], ["пятого", "пятое"], ["шестого", "шестое"],
        ["седьмого", "седьмое"], ["восьмого", "восьмое"], ["девятого", "девятое"], ["десятого", "десятое"],
        ["одиннадцатого", "одиннадцатое"], ["двенадцатого", "двенадцатое"], ["тринадцатого", "тринадцатое"],
        ["четырнадцатого", "четырнадцатое"], ["пятнадцатого", "пятнадцатое"], ["шестнадцатого", "шестнадцатое"],
        ["семнадцатого", "семнадцатое"], ["восемнадцатого", "восемнадцатое"], ["девятнадцатого", "девятнадцатое"],
        ["двадцатого", "двадцатое"]
    ]

    private static let ordinals = Dictionary(uniqueKeysWithValues: ordinalForms.enumerated().flatMap { index, forms in
        forms.map { ($0, index + 1) }
    } + [("тридцатого", 30), ("тридцатое", 30)])

    private static let months = Dictionary(uniqueKeysWithValues: [
        ["янв", "январь", "января"], ["фев", "февр", "февраль", "февраля"], ["мар", "март", "марта"],
        ["апр", "апрель", "апреля"], ["май", "мая"], ["июн", "июнь", "июня"],
        ["июл", "июль", "июля"], ["авг", "август", "августа"], ["сен", "сент", "сентябрь", "сентября"],
        ["окт", "октябрь", "октября"], ["ноя", "нояб", "ноябрь", "ноября"], ["дек", "декабрь", "декабря"]
    ].enumerated().flatMap { index, names in
        (names + ordinalForms[index]).map { ($0, index + 1) }
    })

    private static let wordStart = #"(?<![\p{L}\p{M}\p{N}_])"#
    private static let wordEnd = #"(?![\p{L}\p{M}\p{N}_])"#
    private static let currency = #"(?:₽|руб(?:\.|ль|ля|лей)?|р\.?)"#
    private static let kinds: [String: EntryKind] = [
        "доход": .income, "расход": .expense, "перевод": .transfer, "долг": .debtIn
    ]
    private static let typePattern = regex(wordStart + alternatives(kinds.keys) + wordEnd)
    private static let markerPattern = regex("[!/=]")
    private static let incompleteSlashDatePattern = regex(#"(?<![\p{L}\p{N}_./-])(?:[0-9]{1,2}/)?[0-9]{1,2}/$"#)
    private static let relativeDatePattern = regex(wordStart + alternatives(relativeOffsets.keys) + wordEnd)
    private static let numericDatePattern = regex(
        #"(?<![\p{L}\p{N}_.,/−-])([0-9]{1,2})([./-])([0-9]{1,2})(?:\2([0-9]{4}|[0-9]{2}))?(?![\p{L}\p{N}_./-])"#
            + #"(?!\h*"# + currency + wordEnd + ")"
    )
    private static let namedDatePattern = regex(
        wordStart + #"([0-9]{1,2}(?:-го|-е|-й)?|(?:(?:двадцать|тридцать)\h+)?"# + alternatives(ordinals.keys)
            + #")\h+("# + alternatives(months.keys) + #")\.?(?:\h+((?:19|20)[0-9]{2})(?:\h*г(?:ода|од|\.)?)?(?!\h*"#
            + currency + wordEnd + "))?" + wordEnd
    )
    private static let amountPattern = regex(
        #"(?<![\p{L}\p{N}_.,/−+\-])((?:[0-9]{1,3}(?:[ \u00A0\u202F][0-9]{3})+|[0-9]+)(?:[.,][0-9]{1,2})?)(?:\h*("#
            + currency + #"))?(?![\p{L}\p{N}_.,/−\-])"#
    )

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static func alternatives(_ words: some Sequence<String>) -> String {
        let patterns = words.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }
        return "(?:" + patterns.joined(separator: "|") + ")"
    }
}
