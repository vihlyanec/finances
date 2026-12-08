import Foundation

public struct MonthlyCashFlowDay: Identifiable, Sendable, Equatable {
    public let date: Date
    public let end: Date
    public let incomeTotal: Money
    public let expenseTotal: Money

    public var id: Date { date }
    public var expensesReachedIncome: Bool { expenseTotal > 0 && expenseTotal >= incomeTotal }
}

public extension Ledger {
    /// Returns each calendar day of the month, carrying running totals across days with no activity.
    func monthlyCashFlow(
        for month: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [MonthlyCashFlowDay] {
        guard let period = calendar.dateInterval(of: .month, for: month) else { return [] }

        let today = calendar.startOfDay(for: now)
        var actualByDay: [Date: (income: Money, expense: Money)] = [:]
        for entry in entries {
            let date = calendar.startOfDay(for: entry.date)
            guard date >= period.start, date < period.end, date <= today else { continue }
            // Transfers and allocations between accounts leave the total cash unchanged.
            let amount = entry.postings.reduce(Money(0)) { $0 + $1.amount }
            actualByDay[date, default: (0, 0)].income += max(0, amount)
            actualByDay[date, default: (0, 0)].expense -= min(0, amount)
        }

        let forecastLength = calendar.dateComponents([.day], from: today, to: period.end).day ?? 0
        let upcoming = today < period.end
            ? forecast(now: now, days: forecastLength + 1, calendar: calendar).days
            : []
        let forecastByDay = Dictionary(uniqueKeysWithValues: upcoming.lazy
            .filter { $0.date >= period.start && $0.date < period.end }
            .map { ($0.date, $0) })

        var days: [MonthlyCashFlowDay] = []
        var income: Money = 0
        var expense: Money = 0
        var date = period.start
        while date < period.end, let end = calendar.dateInterval(of: .day, for: date)?.end {
            // Today's forecast includes only unsettled flows. Its recorded entries are in actualByDay.
            income += (actualByDay[date]?.income ?? 0) + (forecastByDay[date]?.income ?? 0)
            expense += (actualByDay[date]?.expense ?? 0) + (forecastByDay[date]?.expense ?? 0)
            days.append(MonthlyCashFlowDay(date: date, end: end, incomeTotal: income, expenseTotal: expense))
            date = end
        }
        return days
    }
}
