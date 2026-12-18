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

public struct QuickEntryNaturalResult: Equatable, Sendable {
    public let title: String
    public let amount: Money?
    public let kind: EntryKind?
    public let date: Date?
    public let categoryID: UUID?
    public let accountID: UUID?
    public let destinationAccountID: UUID?
    public let requiresSourceAccount: Bool
    public let hasAmbiguousAmount: Bool
}

fileprivate struct QuickEntrySegment: Equatable, Sendable {
    let command: QuickEntryCommand?
    let value: String

    var text: String { (command?.rawValue ?? "") + value }
    var query: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
}

public enum QuickEntryParser {
    /// Interprets a free-form operation without rewriting the field's editable text.
    /// A trailing category must exactly match an existing category and follow the amount.
    /// An unmarked account name must follow an explicit account phrase, such as «со счёта» or «с … на …» in a transfer.
    /// A phrase containing several possible amounts without `=` has no inferred amount.
    public static func parseNatural(
        _ text: String,
        categories: [Category],
        accounts: [Account],
        defaultKind: EntryKind = .expense,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> QuickEntryNaturalResult {
        let parsed = parse(text, now: now, calendar: calendar, completeTrailingToken: true)
        let kind = parsed.kind ?? defaultKind
        let categories = categories.filter { $0.kind.entryKind == kind }.map { (id: $0.id, name: $0.name) }
        let accounts = accounts.filter { !$0.isArchived }.map { (id: $0.id, name: $0.name) }
        let explicitCategory = parsed.categoryQuery.flatMap { exactID($0, in: categories) }
        let explicitAccount = parsed.accountQuery.flatMap { exactID($0, in: accounts) }
        let requiresSource = parsed.accountQuery != nil || kind == .transfer
            || parsed.text.range(of: kind == .income ? incomingAccountPhrase : outgoingAccountPhrase,
                                 options: .regularExpression) != nil

        if parsed.accountQuery != nil || parsed.categoryQuery != nil || parsed.segments.count > 2 {
            return QuickEntryNaturalResult(
                title: parsed.title, amount: parsed.amount, kind: parsed.kind, date: parsed.date,
                categoryID: explicitCategory, accountID: explicitAccount, destinationAccountID: nil,
                requiresSourceAccount: requiresSource, hasAmbiguousAmount: false
            )
        }

        if kind == .transfer,
           let transfer = naturalTransfer(in: parsed.segments[0].query, accounts: accounts, now: now, calendar: calendar) {
            return QuickEntryNaturalResult(
                title: "", amount: parsed.amountQuery == nil ? transfer.amount : parsed.amount,
                kind: parsed.kind, date: parsed.date, categoryID: nil, accountID: transfer.sourceID,
                destinationAccountID: transfer.destinationID, requiresSourceAccount: true,
                hasAmbiguousAmount: parsed.amountQuery == nil && transfer.ambiguousAmount
            )
        }

        let account = matchingAccountSuffix(in: parsed.text, accounts: accounts, income: kind == .income)
        let body = account?.prefix ?? parsed.text
        let category = matchingCategorySuffix(in: body, categories: categories, now: now, calendar: calendar)
        if let category {
            return QuickEntryNaturalResult(
                title: category.title, amount: category.amount, kind: parsed.kind, date: parsed.date,
                categoryID: category.id, accountID: account?.id, destinationAccountID: nil,
                requiresSourceAccount: requiresSource, hasAmbiguousAmount: false
            )
        }
        let amount = naturalAmount(in: body, now: now, calendar: calendar)
        if amount?.ambiguous == true {
            return QuickEntryNaturalResult(
                title: body.trimmingCharacters(in: .whitespacesAndNewlines), amount: nil, kind: parsed.kind, date: parsed.date,
                categoryID: nil, accountID: account?.id, destinationAccountID: nil,
                requiresSourceAccount: requiresSource, hasAmbiguousAmount: true
            )
        }
        let title = amount?.title ?? account?.prefix ?? parsed.title
        return QuickEntryNaturalResult(
            title: title, amount: account == nil ? amount?.amount ?? parsed.amount : amount?.amount,
            kind: parsed.kind, date: parsed.date,
            categoryID: exactID(title, in: categories), accountID: account?.id, destinationAccountID: nil,
            requiresSourceAccount: requiresSource, hasAmbiguousAmount: false
        )
    }

    private struct AccountMatch {
        let id: UUID?
        let priority: Int
    }

    private static func naturalTransfer(
        in text: String, accounts: [(id: UUID, name: String)], now: Date, calendar: Calendar
    ) -> (sourceID: UUID?, destinationID: UUID?, amount: Money?, ambiguousAmount: Bool)? {
        guard let from = text.range(of: transferSourceCue, options: .regularExpression) else { return nil }
        let names = accounts.map { (id: $0.id, words: accountWords($0.name)) }
        let body = String(text[from.upperBound...])
        let source = body as NSString
        let splits = transferDestinationCue.matches(in: body, range: NSRange(location: 0, length: source.length)).map {
            (name: source.substring(to: $0.range.location), remainder: source.substring(from: NSMaxRange($0.range)))
        }
        let candidates = splits.map { (match: accountMatch($0.name, names: names), split: $0) }
        let sourceMatch = candidates.max {
            ($0.match?.priority ?? 0, $0.split.name.count) < ($1.match?.priority ?? 0, $1.split.name.count)
        }
        guard let sourceMatch else {
            return (accountMatch(body, names: names)?.id, nil, nil, false)
        }

        let target = sourceMatch.split.remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        // The account with the longer name wins at the same priority, including names ending in digits.
        let matches = target.split(whereSeparator: \.isWhitespace).reversed().compactMap { word -> (AccountMatch, String)? in
            let name = String(target[..<word.endIndex])
            guard let match = accountMatch(name, names: names) else { return nil }
            return (match, String(target[word.endIndex...]))
        }
        guard let destination = matches.max(by: { $0.0.priority < $1.0.priority }) else {
            return (sourceMatch.match?.id, nil, nil, false)
        }
        let amount = parseAmount(destination.1)
        let ambiguous = amount == nil && naturalAmount(in: destination.1, now: now, calendar: calendar)?.ambiguous == true
        return (sourceMatch.match?.id, destination.0.id, amount, ambiguous)
    }

    private static func accountMatch(_ query: String, names: [(id: UUID, words: [Substring])]) -> AccountMatch? {
        let words = accountWords(query)
        guard !words.isEmpty else { return nil }
        for query in [words, Array(words.dropFirst())] {
            guard !query.isEmpty else { continue }
            let exact = names.filter { $0.words == query }
            if !exact.isEmpty { return AccountMatch(id: exact.count == 1 ? exact[0].id : nil, priority: 3) }
            let inflected = names.filter { $0.words.count == query.count && zip($0.words, query).allSatisfy(accountWordsMatch) }
            if !inflected.isEmpty { return AccountMatch(id: inflected.count == 1 ? inflected[0].id : nil, priority: 2) }
            if !accountLabels.contains(query[0]) {
                let abbreviated = names.filter {
                    query.count < $0.words.count && zip($0.words, query).allSatisfy(accountWordsMatch)
                }
                if !abbreviated.isEmpty {
                    return AccountMatch(id: abbreviated.count == 1 ? abbreviated[0].id : nil, priority: 1)
                }
            }
            if !accountLabels.contains(words[0]) { break }
        }
        return nil
    }

    private static func accountWords(_ text: String) -> [Substring] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split { !$0.isLetter && !$0.isNumber }
    }

    private static func accountWordsMatch(_ name: Substring, _ query: Substring) -> Bool {
        if name == query { return true }
        let prefix = zip(name, query).prefix { $0.0 == $0.1 }.map { $0.0 }
        guard prefix.count >= 4, prefix.allSatisfy(\.isLetter) else { return false }
        return (max(4, prefix.count - 2)...prefix.count).contains { stemLength in
            let nameEnding = name.dropFirst(stemLength)
            let queryEnding = query.dropFirst(stemLength)
            return nounEndings.contains(nameEnding) && nounEndings.contains(queryEnding)
                || adjectiveEndings.contains(nameEnding) && adjectiveEndings.contains(queryEnding)
        }
    }

    private static func exactID(_ name: String, in choices: [(id: UUID, name: String)]) -> UUID? {
        let matches = choices.filter { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
        return matches.count == 1 ? matches[0].id : nil
    }

    private static func matchingAccountSuffix(
        in text: String, accounts: [(id: UUID, name: String)], income: Bool
    ) -> (id: UUID, prefix: String)? {
        let cue = income ? incomingAccountCue : outgoingAccountCue
        let matches = accounts.compactMap { account -> (UUID, String)? in
            guard let prefix = prefix(before: account.name, in: text),
                  let cueRange = prefix.range(of: cue, options: .regularExpression) else { return nil }
            return (account.id, trimNaturalSeparator(prefix[..<cueRange.lowerBound]))
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func matchingCategorySuffix(
        in text: String, categories: [(id: UUID, name: String)], now: Date, calendar: Calendar
    ) -> (id: UUID, title: String, amount: Money)? {
        let matches = categories.compactMap { category -> (UUID, String, Money)? in
            guard let prefix = prefix(before: category.name, in: text),
                  let value = naturalAmount(in: trimNaturalSeparator(prefix), now: now, calendar: calendar),
                  value.endsInput, !value.ambiguous else { return nil }
            return (category.id, value.title, value.amount)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func prefix(before name: String, in text: String) -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let suffix = body.range(of: name, options: [.anchored, .backwards, .caseInsensitive]) else { return nil }
        let prefix = body[..<suffix.lowerBound]
        guard prefix.last?.isWhitespace == true else { return nil }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func trimNaturalSeparator(_ text: some StringProtocol) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",:;")))
    }

    private static func naturalAmount(
        in text: String, now: Date, calendar: Calendar
    ) -> (amount: Money, title: String, endsInput: Bool, ambiguous: Bool)? {
        let input = segments(in: text)
        let body = input[0]
        if input.count == 2, input[1].command == .amount, let amount = parseAmount(input[1].query) {
            return (amount, body.query, true, false)
        }
        guard input.count == 1 else { return nil }
        let tokens = analyze(body, now: now, calendar: calendar, completeTrailingToken: true, allowsImplicitAmount: true)
        guard let amount = tokens.implicitAmount else { return nil }
        let title = removing([amount.range], from: body.value).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = (body.value as NSString).substring(from: NSMaxRange(amount.range))
        return (amount.amount, title, rest.allSatisfy(\.isWhitespace), tokens.implicitAmountCount > 1)
    }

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
        let enteredAmount = amountQuery == nil ? implicitAmount?.amount : amountQuery.flatMap(parseAmount)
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
        let implicitAmountCount: Int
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
        let amountMatches = allowsImplicitAmount ? amountPattern.matches(in: text, range: range).filter { match in
            !candidates.contains { NSIntersectionRange(match.range, $0.range).length > 0 }
        } : []
        let amounts = amountMatches.compactMap {
            match -> (amount: Money, range: NSRange, currency: Bool)? in
            guard let value = amount(in: source, match: match) else { return nil }
            let hasUnit = match.range(at: 2).location != NSNotFound || match.range(at: 3).location != NSNotFound
            return (value, match.range, hasUnit)
        }
        let implicit = amounts.last(where: \.currency) ?? amounts.last
        return SegmentTokens(
            types: types, dates: completed, implicitAmount: implicit.map { ($0.amount, $0.range) },
            implicitAmountCount: amountMatches.count,
            explicitAmountPrefix: amountPrefix
        )
    }

    /// Reads a positive ruble amount with up to two decimal digits and optional unit and currency suffixes.
    public static func parseAmount(_ input: String) -> Money? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        guard let match = amountPattern.firstMatch(in: text, range: range),
              match.range == range else { return nil }
        return amount(in: source, match: match)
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

    private static func amount(in source: NSString, match: NSTextCheckingResult) -> Money? {
        let text = source.substring(with: match.range(at: 1))
        let normalized = text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard let integer = parts.first, let rubles = Money(integer) else { return nil }
        let (base, overflow) = rubles.multipliedReportingOverflow(by: 100)
        guard !overflow else { return nil }

        let fraction = parts.count == 2 ? parts[1] : ""
        let kopecks = (Money(fraction) ?? 0) * (fraction.count == 1 ? 10 : 1)
        let (amount, sumOverflow) = base.addingReportingOverflow(kopecks)
        guard !sumOverflow else { return nil }

        let unit = match.range(at: 2)
        let multiplier = unit.location == NSNotFound ? 1 : multipliers[source.substring(with: unit).lowercased()] ?? 1
        let (scaled, scaleOverflow) = amount.multipliedReportingOverflow(by: multiplier)
        return !scaleOverflow && Ledger.validAmount(scaled) ? scaled : nil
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
    private static let multipliers: [String: Money] = [
        "тыс": 1_000, "тыс.": 1_000, "тысяча": 1_000, "тысячи": 1_000, "тысяч": 1_000,
        "млн": 1_000_000, "млн.": 1_000_000, "миллион": 1_000_000, "миллиона": 1_000_000, "миллионов": 1_000_000
    ]
    private static let multiplierPattern = alternatives(multipliers.keys)
    private static let moneyUnit = "(?:" + multiplierPattern + "|" + currency + ")" + wordEnd
    private static let incomingAccountPhrase = #"(?i)(?:^|\s)на\s+(?:сч[её]т|карту)"# + wordEnd
    private static let outgoingAccountPhrase = #"(?i)(?:^|\s)с(?:о)?\s+(?:сч[её]та|карты)"# + wordEnd
    private static let incomingAccountCue = incomingAccountPhrase + "$"
    private static let outgoingAccountCue = outgoingAccountPhrase + "$"
    private static let transferSourceCue = #"(?i)^с(?:о)?(?:\s+|$)"#
    private static let transferDestinationCue = regex(#"\s+(?:на|в)(?:\s+|$)"#)
    private static let accountLabels: Set<Substring> = ["счет", "счета", "карта", "карты", "карту"]
    private static let nounEndings: Set<Substring> = [
        "", "а", "я", "у", "ю", "е", "ы", "и", "о", "ом", "ем", "ов", "ев", "ей", "ам", "ям", "ах", "ях", "ами", "ями"
    ]
    private static let adjectiveEndings: Set<Substring> = [
        "ый", "ий", "ая", "яя", "ое", "ее", "ые", "ие", "ых", "их", "ого", "его", "ой", "ей",
        "ым", "им", "ую", "юю", "ыми", "ими"
    ]
    private static let kinds: [String: EntryKind] = [
        "доход": .income, "расход": .expense, "перевод": .transfer, "долг": .debtIn
    ]
    private static let typePattern = regex(wordStart + alternatives(kinds.keys) + wordEnd)
    private static let markerPattern = regex("[!/=]")
    private static let incompleteSlashDatePattern = regex(#"(?<![\p{L}\p{N}_./-])(?:[0-9]{1,2}/)?[0-9]{1,2}/$"#)
    private static let relativeDatePattern = regex(wordStart + alternatives(relativeOffsets.keys) + wordEnd)
    private static let numericDatePattern = regex(
        #"(?<![\p{L}\p{N}_.,/−-])([0-9]{1,2})([./-])([0-9]{1,2})(?:\2([0-9]{4}|[0-9]{2}))?(?![\p{L}\p{N}_./-])"#
            + #"(?!\h*"# + moneyUnit + ")"
    )
    private static let namedDatePattern = regex(
        wordStart + #"([0-9]{1,2}(?:-го|-е|-й)?|(?:(?:двадцать|тридцать)\h+)?"# + alternatives(ordinals.keys)
            + #")\h+("# + alternatives(months.keys) + #")\.?(?:\h+((?:19|20)[0-9]{2})(?:\h*г(?:ода|од|\.)?)?(?!\h*"#
            + moneyUnit + "))?" + wordEnd
    )
    private static let amountPattern = regex(
        #"(?<![\p{L}\p{N}_.,/−+\-])((?:[0-9]{1,3}(?:[ \u00A0\u202F][0-9]{3})+|[0-9]+)(?:[.,][0-9]{1,2})?)(?:\h*("#
            + multiplierPattern + ")" + wordEnd + #")?(?:\h*("# + currency + #"))?(?![\p{L}\p{N}_/−\-]|[.,][0-9])(?!\h*"#
            + multiplierPattern + wordEnd + ")"
    )

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static func alternatives(_ words: some Sequence<String>) -> String {
        let patterns = words.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }
        return "(?:" + patterns.joined(separator: "|") + ")"
    }
}
