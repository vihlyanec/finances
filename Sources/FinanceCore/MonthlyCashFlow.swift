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
    /// Available funds carried in from before the first day of the month.
    public let openingBalance: Money
    /// The opening balance and all subsequent inflows into the available pool.
    public let fundsTotal: Money
    /// All outflows from the available pool since the start of the month.
    public let outflowTotal: Money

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
        var actualByDay: [Date: [Entry]] = [:]
        for entry in entries {
            let date = calendar.startOfDay(for: entry.date)
            guard date >= period.start, date < period.end, date <= today else { continue }
            actualByDay[date, default: []].append(entry)
        }

        let forecastLength = calendar.dateComponents([.day], from: today, to: period.end).day ?? 0
        let upcoming = today < period.end
            ? forecast(now: now, days: forecastLength + 1, calendar: calendar)
            : nil
        let forecastDays = upcoming?.days ?? []
        let forecastByDay = Dictionary(uniqueKeysWithValues: forecastDays.lazy
            .filter { $0.date >= period.start && $0.date < period.end }
            .map { ($0.date, $0) })

        var recordedBalances = period.start <= today
            ? balances(through: period.start.addingTimeInterval(-1), calendar: calendar)
            : [:]
        let openingBalance = forecastDays.last(where: { $0.date < period.start })?.balance
            ?? availableBalance(in: recordedBalances)
        let accountRules = planningAccountRules
        var days: [MonthlyCashFlowDay] = []
        var incomeTotal: Money = 0
        var expenseTotal: Money = 0
        var fundsTotal = Int128(openingBalance)
        var outflowTotal: Int128 = 0
        var date = period.start
        while date < period.end, let end = calendar.dateInterval(of: .day, for: date)?.end {
            let projected = forecastByDay[date]
            var activity = AvailableCashActivity()
            var income = projected?.income ?? 0
            var expense = projected?.expense ?? 0
            for entry in actualByDay[date, default: []] {
                let postings = entry.postings
                let amount = postings.reduce(Money(0)) { $0 + $1.amount }
                income += max(0, amount)
                expense -= min(0, amount)
                activity.apply(postings, to: &recordedBalances, accountRules: accountRules)
            }
            if date == today, let upcoming {
                // Forecast starts from all recorded operations and any interest accrued since the ledger was saved.
                activity.record(Int128(upcoming.startingBalance) - Int128(availableBalance(in: recordedBalances)))
            }
            fundsTotal += activity.inflow + (projected?.availableCashActivity.inflow ?? 0)
            outflowTotal += activity.outflow + (projected?.availableCashActivity.outflow ?? 0)
            incomeTotal += income
            expenseTotal += expense
            let accountBalances = projected?.accountBalances ?? recordedBalances
            let accountShortfall = accountBalances.values.reduce(into: Int128.zero) { total, balance in
                total -= Int128(min(0, balance))
            }
            days.append(MonthlyCashFlowDay(
                date: date, end: end, incomeTotal: incomeTotal, expenseTotal: expenseTotal,
                income: income, expense: expense,
                balance: projected?.balance ?? availableBalance(in: accountBalances),
                accountShortfall: Money(clamping: accountShortfall),
                openingBalance: openingBalance, fundsTotal: Money(clamping: fundsTotal),
                outflowTotal: Money(clamping: outflowTotal)
            ))
            date = end
        }
        return days
    }
}
