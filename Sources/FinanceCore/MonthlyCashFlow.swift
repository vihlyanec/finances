import Foundation

public struct MonthlyCashFlowDay: Identifiable, Sendable, Equatable {
    public let date: Date
    public let end: Date
    public let incomeTotal: Money
    public let expenseTotal: Money
    public let income: Money
    public let expense: Money
    /// Available funds at the end of the day, after all recorded or projected movements.
    public let balance: Money
    /// The amount needed to bring every overdrawn account back to zero.
    public let accountShortfall: Money

    public var id: Date { date }
    public var shortfall: Money { Money(clamping: min(0, balance).magnitude) }
    public var expensesReachedIncome: Bool { expenseTotal > 0 && expenseTotal >= incomeTotal }
}

public extension Ledger {
    /// Returns daily cash movements, running totals, and the available balance at the end of each day.
    func monthlyCashFlow(
        for month: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [MonthlyCashFlowDay] {
        guard let period = calendar.dateInterval(of: .month, for: month) else { return [] }

        let today = calendar.startOfDay(for: now)
        var actualByDay: [Date: (income: Money, expense: Money)] = [:]
        var historicalPostings: [Date: [Posting]] = [:]
        for entry in entries {
            let date = calendar.startOfDay(for: entry.date)
            guard date >= period.start, date < period.end, date <= today else { continue }
            // Transfers and allocations between accounts leave the total cash unchanged.
            let postings = entry.postings
            let amount = postings.reduce(Money(0)) { $0 + $1.amount }
            actualByDay[date, default: (0, 0)].income += max(0, amount)
            actualByDay[date, default: (0, 0)].expense -= min(0, amount)
            if date < today {
                historicalPostings[date, default: []].append(contentsOf: postings)
            }
        }

        let forecastLength = calendar.dateComponents([.day], from: today, to: period.end).day ?? 0
        let upcoming = today < period.end
            ? forecast(now: now, days: forecastLength + 1, calendar: calendar).days
            : []
        let forecastByDay = Dictionary(uniqueKeysWithValues: upcoming.lazy
            .filter { $0.date >= period.start && $0.date < period.end }
            .map { ($0.date, $0) })

        var days: [MonthlyCashFlowDay] = []
        var incomeTotal: Money = 0
        var expenseTotal: Money = 0
        var historicalBalances = period.start < today
            ? balances(through: period.start.addingTimeInterval(-1), calendar: calendar)
            : [:]
        var date = period.start
        while date < period.end, let end = calendar.dateInterval(of: .day, for: date)?.end {
            let projected = forecastByDay[date]
            // Today's forecast includes only unsettled flows. Its recorded entries are in actualByDay.
            let income = (actualByDay[date]?.income ?? 0) + (projected?.income ?? 0)
            let expense = (actualByDay[date]?.expense ?? 0) + (projected?.expense ?? 0)
            incomeTotal += income
            expenseTotal += expense
            for posting in historicalPostings[date, default: []] {
                historicalBalances[posting.accountID, default: 0] += posting.amount
            }
            let accountBalances = projected?.accountBalances ?? historicalBalances
            let accountShortfall = accountBalances.values.reduce(into: Int128.zero) { total, balance in
                total -= Int128(min(0, balance))
            }
            days.append(MonthlyCashFlowDay(
                date: date, end: end, incomeTotal: incomeTotal, expenseTotal: expenseTotal,
                income: income, expense: expense,
                balance: projected?.balance ?? availableBalance(in: accountBalances),
                accountShortfall: Money(clamping: accountShortfall)
            ))
            date = end
        }
        return days
    }
}
