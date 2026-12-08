import Foundation

public extension Ledger {
    /// Summarizes recorded spending habits across the eight completed calendar weeks before the current week.
    func advisorBehavior(asOf: Date, calendar: Calendar = .current) -> String {
        guard let end = calendar.dateInterval(of: .weekOfYear, for: asOf)?.start,
              let lastDay = calendar.date(byAdding: .day, value: -1, to: end) else {
            return "Пока мало истории для оценки привычек."
        }
        let weekStarts = (-8 ..< 0).compactMap { offset in
            calendar.date(byAdding: .weekOfYear, value: offset, to: end).map(calendar.startOfDay)
        }
        guard weekStarts.count == 8, let start = weekStarts.first else {
            return "Пока мало истории для оценки привычек."
        }
        let midpoint = weekStarts[4]
        let format = AdvisorFormat(calendar: calendar)
        let categoryNames = Dictionary(
            categories.lazy.filter { $0.kind == .expense }.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        var byCategory: [UUID?: ExpenseHistory] = [:]
        var coveredWeeks = Set<Int>()
        for entry in entries {
            guard entry.kind == .expense, entry.amount > 0, entry.debtID == nil,
                  start <= entry.date, entry.date < end,
                  let week = weekStarts.lastIndex(where: { $0 <= entry.date }) else { continue }
            let categoryID = entry.categoryID.flatMap { categoryNames[$0] == nil ? nil : $0 }
            byCategory[categoryID, default: ExpenseHistory()].record(entry, in: week)
            coveredWeeks.insert(week)
        }

        let coverage = "Записи о расходах есть в \(coveredWeeks.count) из 8 недель."
        guard coveredWeeks.count >= 6 else {
            return "Пока мало истории для оценки привычек. " + coverage
        }
        var lines = [
            "Привычки по учёту за восемь завершённых недель с \(format.date(start)) по \(format.date(lastDay)).",
            coverage,
            "Недели без записей оставляем без оценки. Связь операции с планом видна, обязательность покупки из неё не следует."
        ]
        let histories = byCategory.compactMap { id, history -> (label: String, history: ExpenseHistory)? in
            guard let id, let name = categoryNames[id] else { return nil }
            return (label: format.category(name), history: history)
        }
        let routines = histories.compactMap { $0.history.routine(label: $0.label) }.sorted {
            $0.weeklyMedian == $1.weeklyMedian ? $0.label < $1.label : $0.weeklyMedian > $1.weeklyMedian
        }
        if routines.isEmpty {
            lines.append("Устойчивых повторов по категориям пока не видно.")
        } else {
            lines.append("Расходы, повторившиеся хотя бы в пяти неделях.")
            lines.append(contentsOf: routines.prefix(5).map { $0.text(format: format) })
        }

        if coveredWeeks.count == 8 {
            let before = byCategory.values.reduce(Decimal.zero) { $0 + $1.earlier.total }
            let after = byCategory.values.reduce(Decimal.zero) { $0 + $1.recent.total }
            lines.append(
                "Сопоставление двух периодов по четыре завершённые недели. "
                    + "До \(format.date(midpoint)) записано расходов на \(format.money(before)), "
                    + "с этой даты на \(format.money(after))."
            )
            let changes = histories.compactMap { $0.history.change(label: $0.label) }.sorted {
                let left = abs($0.delta)
                let right = abs($1.delta)
                return left == right ? $0.label < $1.label : left > right
            }
            if !changes.isEmpty {
                lines.append("Изменения по категориям, которые видны за несколько недель.")
                lines.append(contentsOf: changes.prefix(5).map { $0.text(format: format) })
            }
        } else {
            lines.append("Для сравнения двух четырёхнедельных периодов пока не хватает записей.")
        }
        return lines.joined(separator: "\n")
    }
}

private struct ExpenseHistory {
    private var weeks = Array(repeating: WeekExpenses(), count: 8)

    var earlier: PeriodExpenses { PeriodExpenses(weeks.prefix(4)) }
    var recent: PeriodExpenses { PeriodExpenses(weeks.suffix(4)) }

    mutating func record(_ entry: Entry, in week: Int) {
        weeks[week].amounts.append(Decimal(entry.amount))
        if entry.planID != nil { weeks[week].linked += 1 }
    }

    func routine(label: String) -> ExpenseRoutine? {
        let active = weeks.filter { !$0.amounts.isEmpty }
        guard active.count >= 5 else { return nil }
        let amounts = active.flatMap(\.amounts)
        return ExpenseRoutine(
            label: label, activeWeeks: active.count, operationCount: amounts.count,
            weeklyMedian: median(active.map(\.total)), entryMedian: median(amounts),
            linkedCount: active.reduce(0) { $0 + $1.linked }
        )
    }

    func change(label: String) -> ExpenseChange? {
        let before = earlier
        let after = recent
        let delta = after.total - before.total
        let oneLargePurchase = delta > 0 ? after : before
        guard before.activeWeeks != 1, after.activeWeeks != 1,
              abs(delta) >= max(10_000, before.total / 5),
              oneLargePurchase.largest * 5 <= oneLargePurchase.total * 3 else { return nil }
        return ExpenseChange(label: label, before: before.total, after: after.total)
    }

    private func median(_ values: [Decimal]) -> Decimal {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}

private struct WeekExpenses {
    var amounts: [Decimal] = []
    var linked = 0
    var total: Decimal { amounts.reduce(0, +) }
}

private struct PeriodExpenses {
    let total: Decimal
    let largest: Decimal
    let activeWeeks: Int

    init(_ weeks: ArraySlice<WeekExpenses>) {
        var total: Decimal = 0
        var largest: Decimal = 0
        var activeWeeks = 0
        for week in weeks where !week.amounts.isEmpty {
            total += week.total
            largest = max(largest, week.amounts.max() ?? 0)
            activeWeeks += 1
        }
        self.total = total
        self.largest = largest
        self.activeWeeks = activeWeeks
    }
}

private struct ExpenseRoutine {
    let label: String
    let activeWeeks: Int
    let operationCount: Int
    let weeklyMedian: Decimal
    let entryMedian: Decimal
    let linkedCount: Int

    func text(format: AdvisorFormat) -> String {
        let linked = linkedCount > 0 ? " Связанных с планами операций \(linkedCount)." : ""
        return "\(label) — в \(activeWeeks) из 8 недель, операций \(operationCount), "
            + "медиана за неделю с расходами \(format.money(weeklyMedian)), "
            + "медиана операции \(format.money(entryMedian))." + linked
    }
}

private struct ExpenseChange {
    let label: String
    let before: Decimal
    let after: Decimal
    var delta: Decimal { after - before }

    func text(format: AdvisorFormat) -> String {
        let sign = delta > 0 ? "+" : ""
        return "\(label) — \(format.money(before)) → \(format.money(after)) (\(sign)\(format.money(delta)))."
    }
}
