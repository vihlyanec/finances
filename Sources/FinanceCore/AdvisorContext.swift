import Foundation

public enum AdvisorPurchase {
    /// Finds the price of one prospective purchase today when the question gives an unambiguous ruble amount.
    public static func amount(in question: String, following previousQuestion: String? = nil) -> Money? {
        let source = question as NSString
        let range = NSRange(location: 0, length: source.length)
        guard ambiguousTerms.firstMatch(in: question, range: range) == nil else { return nil }
        if purchaseWords.firstMatch(in: question, range: range) == nil {
            guard followUp.firstMatch(in: question, range: range) != nil,
                  let previousQuestion, amount(in: previousQuestion) != nil else { return nil }
        }

        let candidates = price.matches(in: question, range: range).filter { match in
            let prefix = source.substring(to: match.range.location)
            return match.range(at: 2).location != NSNotFound || match.range(at: 3).location != NSNotFound
                || pricePrefix.firstMatch(in: prefix, range: NSRange(location: 0, length: match.range.location)) != nil
        }
        guard candidates.count == 1, let match = candidates.first else { return nil }
        let digits = source.substring(with: match.range(at: 1))
            .filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        guard let rubles = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let amount = rubles * (match.range(at: 2).location == NSNotFound ? 100 : 100_000)
        guard amount > 0, amount <= Decimal(Money.max) else { return nil }
        return NSDecimalNumber(decimal: amount).int64Value
    }

    private static let purchaseWords = try! NSRegularExpression(
        pattern: #"\b(?:купить|куплю|купим|покупк[ауеи]|приобрести|позволить\s+себе|потратить|обойд[её]тся)\b"#,
        options: .caseInsensitive
    )
    private static let ambiguousTerms = try! NSRegularExpression(
        pattern: [
            #"[$€£¥]|\b(?:usd|eur|cny|доллар\w*|евро|юан\w*)\b"#,
            #"\b(?:рассроч\w*|кредит\w*|ежемесяч\w*|в\s+долг|(?:в|на)\s+(?:день|недел\w*|месяц))\b"#,
            #"\b(?:вчера|позавчера|завтра|послезавтра|через|(?:на|в)\s+следующ\w*|(?:до|после)\s+(?:зарплат\w*|аванс\w*))\b"#,
            #"\b(?:в\s+|[0-9]\s+)(?:январ|феврал|март|апрел|ма[ейя]|июн|июл|август|сентябр|октябр|ноябр|декабр)\w*\b"#,
            #"\b(?:на|к)\s+[0-9]{1,2}[./][0-9]{1,2}\b"#,
            #"\b(?:до|или|по|плюс)\s+[0-9]+\b|\+\s*[0-9]|[0-9]\s*[–—-]\s*[0-9]"#
        ].joined(separator: "|"),
        options: .caseInsensitive
    )
    private static let pricePrefix = try! NSRegularExpression(
        pattern: #"\b(?:за|стоит|ценой|цена|потратить|на\h+сумму)\h*$"#,
        options: .caseInsensitive
    )
    private static let pricePattern = #"(?<![\p{L}\p{N}_.,/−+\-])((?:[0-9]{1,3}(?:\h[0-9]{3})+|[0-9]+)(?:[.,][0-9]{1,2})?)"#
        + #"(?:\h*(тыс(?:яч(?:[ауие])?)?\.?|[кk]))?(?:\h*(₽|руб(?:лей|ля|ль)?\.?|rub|р\.?))?"#
        + #"(?![\p{L}\p{N}_/−\-]|[.,][0-9]|\h*%)"#
    private static let price = try! NSRegularExpression(pattern: pricePattern, options: .caseInsensitive)
    private static let followUp = try! NSRegularExpression(
        pattern: #"^\s*(?:а\h+)?(?:если\h+)?за\h+"# + pricePattern + #"(?:\h+сегодня)?\h*[?.!]*\s*$"#,
        options: .caseInsensitive
    )
}

public extension Ledger {
    /// Builds the financial facts for the assistant. This method never saves a ledger or adds a purchase to it.
    func advisorContext(asOf: Date, purchaseAmount: Money?, calendar: Calendar = .current) -> String {
        var ledger = self
        ledger.accrueInterest(through: asOf, calendar: calendar)
        let horizon = 30
        let forecast = ledger.forecast(now: asOf, days: horizon, calendar: calendar)
        let today = calendar.startOfDay(for: asOf)
        let balances = forecast.startingAccountBalances
        let includedAccounts = ledger.accounts.filter(\.countsTowardFreeBalance)
        let reserved = ledger.accounts.lazy.filter { !$0.countsTowardFreeBalance }
            .reduce(0) { $0 + max(0, balances[$1.id, default: 0]) }
        let includedBalance = includedAccounts.reduce(0) { $0 + balances[$1.id, default: 0] }
        let entries = ledger.entries.filter { calendar.startOfDay(for: $0.date) <= today }
        let hasFacts = !entries.isEmpty || ledger.accounts.contains { $0.openingBalance != 0 }
            || !ledger.plans.isEmpty || !ledger.goals.isEmpty || !ledger.debts.isEmpty
        let format = AdvisorFormat(calendar: calendar)
        var sections = [
            "Дата расчёта \(format.date(today)). Суммы в российских рублях.",
            "В свободном остатке учитывается \(includedAccounts.count) из \(accounts.count) счетов. "
                + "Сумма на этих счетах \(format.money(includedBalance)). "
                + "Положительные остатки на остальных счетах \(format.money(reserved)). "
                + "Доступно сейчас с учётом минусов на всех счетах \(format.money(forecast.startingBalance))."
        ]
        if !hasFacts {
            sections.append("В учёте пока нет данных о финансах. Фактическую платёжеспособность оценить нельзя.")
        }
        sections.append(ledger.advisorHistory(entries: entries, today: today, format: format))
        sections.append(ledger.advisorBehavior(asOf: asOf, calendar: calendar))
        sections.append(ledger.advisorObligations(entries: entries, today: today, format: format))
        sections.append(forecast.advisorSummary(format: format))
        if let purchaseAmount {
            sections.append(ledger.advisorPurchase(
                amount: purchaseAmount, today: today, forecast: forecast, horizon: horizon, format: format
            ))
        }
        return sections.joined(separator: "\n\n")
    }
}

private extension Ledger {
    func advisorHistory(entries: [Entry], today: Date, format: AdvisorFormat) -> String {
        let calendar = format.calendar
        guard let currentMonth = calendar.dateInterval(of: .month, for: today)?.start else { return "" }
        let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let months = (0...3).compactMap { calendar.date(byAdding: .month, value: -$0, to: currentMonth) }
        let facts = months.map { month -> String in
            let end = calendar.date(byAdding: .month, value: 1, to: month) ?? today
            let recorded = entries.filter { $0.date >= month && $0.date < end }
            let title = format.month(month) + (month == currentMonth ? " (по дату расчёта)" : "")
            guard !recorded.isEmpty else { return "\(title). Операций в учёте нет." }

            var incoming: Money = 0
            var outgoing: Money = 0
            var spendByCategory: [UUID?: Money] = [:]
            for entry in recorded {
                let net = entry.postings.reduce(0) { $0 + $1.amount }
                incoming += max(0, net)
                outgoing -= min(0, net)
                if entry.kind == .expense {
                    spendByCategory[entry.categoryID, default: 0] += entry.amount
                }
            }
            let labeled: [(label: String, total: Money)] = spendByCategory.map { id, total in
                var label = "Без категории"
                if let id, let name = categoryNames[id] {
                    label = format.category(name)
                }
                return (label: label, total: total)
            }
            let categoryTotals = labeled.sorted { lhs, rhs in
                lhs.total == rhs.total ? lhs.label < rhs.label : lhs.total > rhs.total
            }
            var details = categoryTotals.prefix(6).map { "\($0.label) \(format.money($0.total))" }
            let other = categoryTotals.dropFirst(6).reduce(0) { $0 + $1.total }
            if other > 0 { details.append("Остальные категории \(format.money(other))") }
            let categoryDetail = details.isEmpty ? "" : " Расходы по категориям — " + details.joined(separator: ", ") + "."
            return "\(title). Приток \(format.money(incoming)), отток \(format.money(outgoing))." + categoryDetail
        }
        return (["Фактическое движение денег. Переводы между своими счетами дают нулевой итог. Приток и отток включают погашения, заёмные средства, проценты и корректировки. Категории относятся к внесённым расходам."] + facts)
            .joined(separator: "\n")
    }

    func advisorObligations(entries: [Entry], today: Date, format: AdvisorFormat) -> String {
        var paidAndReceived: [UUID: [EntryKind: Money]] = [:]
        for entry in entries {
            guard let debtID = entry.debtID else { continue }
            paidAndReceived[debtID, default: [:]][entry.kind, default: 0] += entry.amount
        }
        let existingDebts = debts.filter { format.calendar.startOfDay(for: $0.date) <= today }
        var dueToPay: Money = 0
        var dueToReceive: Money = 0
        for debt in existingDebts {
            let settled = paidAndReceived[debt.id]?[debt.direction.repaymentKind] ?? 0
            let remaining = max(0, debt.amount - settled)
            switch debt.direction {
            case .iOwe: dueToPay += remaining
            case .owedToMe: dueToReceive += remaining
            }
        }
        let completed = goals.filter { goalProgress($0, through: today, calendar: format.calendar) >= $0.target }.count
        let target = goals.reduce(0) { $0 + $1.target }
        let includedAccountIDs = Set(accounts.lazy.filter(\.countsTowardFreeBalance).map(\.id))
        let hasIncludedGoal = goals.contains { goal in
            [goal.accountID, goal.savingsAccountID].compactMap { $0 }.contains(where: includedAccountIDs.contains)
        }
        let linked = hasIncludedGoal
            ? " Остатки на некоторых счетах, связанных с целями, входят в свободный остаток."
            : ""
        return "Непогашенные долги. К выплате \(format.money(dueToPay)), к получению \(format.money(dueToReceive)). "
            + "Целей \(goals.count), из них достигнуто \(completed). Сумма целей \(format.money(target))." + linked
    }

    func advisorPurchase(amount: Money, today: Date, forecast: Forecast, horizon: Int, format: AdvisorFormat) -> String {
        let title = "Пробная разовая покупка сегодня на \(format.money(amount))."
        guard amount > 0 else { return "\(title) Сумма должна быть положительной." }
        let eligible = activeAccounts.filter { account in
            account.isSpendable && account.countsTowardFreeBalance
                && forecast.startingAccountBalances[account.id, default: 0] >= amount
        }

        func headroom(_ account: Account) -> Money {
            let minimum = forecast.days.map { day in
                day.accountBalances[account.id, default: 0] - day.projectedInterest[account.id, default: 0]
            }.min() ?? 0
            return min(minimum, forecast.startingAccountBalances[account.id, default: 0])
        }

        guard let source = eligible.max(by: { headroom($0) < headroom($1) }) else {
            if forecast.startingBalance < amount {
                let missing = Decimal(amount) - Decimal(forecast.startingBalance)
                return "\(title) Доступных сейчас денег не хватает на \(format.money(missing)). Сценарий платежа с одного счёта недоступен."
            }
            return "\(title) Сумма доступна по общему остатку. Для сценария оплаты нужно определить переводы между счетами или разбивку платежа."
        }

        var candidate = self
        let purchase = Entry(kind: .expense, title: "Пробная покупка", amount: amount, date: today, accountID: source.id)
        guard (try? candidate.add(purchase, calendar: format.calendar)) != nil else {
            return "\(title) Сумма выходит за допустимый диапазон операции."
        }
        let scenario = candidate.forecast(now: today, days: horizon, calendar: format.calendar)
        let immediately = scenario.startingAccountBalances[source.id, default: 0]
        let sourceRisk = scenario.days.first { $0.accountBalances[source.id, default: 0] < 0 }
        let sourceStatus = sourceRisk.map { "Первый минус на счёте оплаты \(format.date($0.date))." }
            ?? "На выбранном счёте оплаты минуса по прогнозу нет."
        return "\(title) Выбран расходный счёт с наибольшим минимальным остатком по прогнозу без будущих процентов. "
            + "Сразу после покупки доступно \(format.money(scenario.startingBalance)), на счёте оплаты \(format.money(immediately)). "
            + scenario.advisorBalances(format: format) + " " + sourceStatus
            + " После покупки ориентир для одинаковых ежедневных трат сверх внесённого плана "
            + "по общему остатку — \(format.money(scenario.safeDaily)) в день без будущих процентов."
    }
}

private extension Forecast {
    func advisorSummary(format: AdvisorFormat) -> String {
        var flows: [String] = []
        var previousInterest: Money = 0
        var income: Money = 0
        var expense: Money = 0
        for day in days {
            let interest = day.projectedInterest.values.reduce(0, +)
            let dayIncome = day.income - (interest - previousInterest)
            previousInterest = interest
            income += dayIncome
            expense += day.expense
            if flows.count < 6, dayIncome > 0 || day.expense > 0 {
                flows.append("\(format.date(day.date)) — входящие \(format.money(dayIncome)), исходящие \(format.money(day.expense)).")
            }
        }
        let start = days.first.map { format.date($0.date) } ?? ""
        let end = days.last.map { format.date($0.date) } ?? ""
        return ([
            "Прогноз на \(days.count) дней с \(start) по \(end), включая дату расчёта. Учтены внесённые будущие операции, планы и платежи по долгам с датой и счётом.",
            advisorBalances(format: format),
            "Ожидается входящих \(format.money(income)) и исходящих \(format.money(expense)) без расчётных процентов. Будущих процентов в прогнозе \(format.money(previousInterest)).",
            "Ориентир для одинаковых трат каждый день по расчёту приложения — \(format.money(safeDaily)). Он исключает будущие проценты."
        ] + flows).joined(separator: "\n")
    }

    func advisorBalances(format: AdvisorFormat) -> String {
        let minimumDate = lowestDay.map { " на \(format.date($0.date))" } ?? ""
        let noInterest = min(startingBalance, days.map(\.availableBeforeInterest).min() ?? startingBalance)
        let shortage: String
        if let overall = firstShortfall {
            shortage = "Первая общая нехватка на конец дня \(format.date(overall))."
        } else {
            shortage = "Общей нехватки на конец дня не ожидается."
        }
        let accountRisk = firstAccountShortfall.map { " Первый минус по отдельному счёту \(format.date($0))." } ?? ""
        return "Минимальный доступный остаток на конец дня \(format.money(lowestBalance))\(minimumDate). "
            + "Минимум с учётом текущего остатка и без будущих процентов \(format.money(noInterest)). "
            + "К концу периода \(format.money(endingBalance)). " + shortage + accountRisk
    }
}

struct AdvisorFormat {
    let calendar: Calendar
    private let locale = Locale(identifier: "ru_RU")

    func money(_ kopecks: Money) -> String { money(Decimal(kopecks)) }

    func money(_ kopecks: Decimal) -> String {
        let value = kopecks / 100
        let wholeRubles = Decimal(NSDecimalNumber(decimal: value).int64Value)
        let fractionLength = value == wholeRubles ? 0 : 2
        return value.formatted(.currency(code: "RUB").locale(locale).precision(.fractionLength(fractionLength)))
    }

    func date(_ value: Date) -> String {
        value.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    func month(_ value: Date) -> String {
        value.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide).year())
    }

    func category(_ value: String) -> String {
        let clipped = String(value.unicodeScalars.prefix(48))
        let label = clipped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return label.isEmpty ? "Без категории" : String(reflecting: label)
    }
}
