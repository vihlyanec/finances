import Foundation

public struct ForecastDay: Identifiable, Sendable, Equatable {
    public var id: Date { date }
    public let date: Date
    public let balance: Money
    public let income: Money
    public let expense: Money
    public let accountBalances: [UUID: Money]
    let availableBeforeInterest: Money
    let projectedInterest: [UUID: Money]
    let availableCashActivity: AvailableCashActivity

    public var isShortfall: Bool { balance < 0 }

    public var overdrawnAccountIDs: [UUID] {
        accountBalances.filter { $0.value < 0 }.map(\.key).sorted { $0.uuidString < $1.uuidString }
    }
}

struct AvailableCashActivity: Sendable, Equatable {
    private(set) var inflow: Int128 = 0
    private(set) var outflow: Int128 = 0

    mutating func record(_ change: Int128) {
        inflow += max(0, change)
        outflow -= min(0, change)
    }

    mutating func apply(
        _ postings: [Posting], to balances: inout [UUID: Money], accountRules: [UUID: Bool]
    ) {
        var change: Int128 = 0
        for posting in postings {
            let before = balances[posting.accountID, default: 0]
            let after = before + posting.amount
            balances[posting.accountID] = after
            if let included = accountRules[posting.accountID] {
                change += Int128(Self.available(after, included: included)) - Int128(Self.available(before, included: included))
            }
        }
        record(change)
    }

    static func available(_ balance: Money, included: Bool) -> Money {
        included ? balance : min(0, balance)
    }
}

public struct Forecast: Sendable, Equatable {
    public let days: [ForecastDay]
    public let startingBalance: Money
    public let safeDaily: Money
    let startingAccountBalances: [UUID: Money]

    public var lowestBalance: Money { days.map(\.balance).min() ?? startingBalance }
    public var lowestDay: ForecastDay? { days.min { $0.balance < $1.balance } }
    public var endingBalance: Money { days.last?.balance ?? startingBalance }
    public var firstShortfall: Date? { days.first(where: \.isShortfall)?.date }
    public var firstAccountShortfall: Date? { days.first { !$0.overdrawnAccountIDs.isEmpty }?.date }
}

public extension Ledger {
    /// The common pool includes every deficit and only the positive balances selected for planning.
    func availableBalance(in balances: [UUID: Money]) -> Money {
        availableBalance(in: balances, excluding: [:])
    }

    func forecast(
        now: Date = Date(),
        days: Int = 30,
        adding draft: Entry? = nil,
        calendar: Calendar = .current
    ) -> Forecast {
        var ledger = self
        if let draft {
            try? ledger.add(draft, calendar: calendar)
        }
        ledger.accrueInterest(through: now, calendar: calendar)

        let today = calendar.startOfDay(for: now)
        let count = max(1, days)
        let last = calendar.date(byAdding: .day, value: count - 1, to: today)
            .map { calendar.startOfDay(for: $0) } ?? today
        var balances = ledger.balances(through: today, calendar: calendar)
        let startingAccountBalances = balances
        var projectedInterest: [UUID: Money] = [:]
        let startingBalance = ledger.availableBalance(in: balances)
        let pending = ledger.scheduledEntries(from: today, through: last, calendar: calendar)
        let accountRules = ledger.planningAccountRules

        var points: [ForecastDay] = []
        var safeDaily = max(0, startingBalance)

        for offset in 0..<count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { break }
            let date = calendar.startOfDay(for: day)
            var income: Money = 0
            var expense: Money = 0
            var availableCashActivity = AvailableCashActivity()

            if offset > 0 {
                for account in ledger.accounts where account.accruesDaily && !account.isArchived {
                    let start = calendar.startOfDay(for: account.interestStart)
                    guard date > start else { continue }
                    let interest = Ledger.dailyInterest(on: balances[account.id, default: 0], annualRate: account.annualRate)
                    availableCashActivity.apply([Posting(accountID: account.id, amount: interest)], to: &balances, accountRules: accountRules)
                    projectedInterest[account.id, default: 0] += interest
                    income += interest
                }
            }

            for entry in pending[date, default: []] {
                availableCashActivity.apply(entry.postings, to: &balances, accountRules: accountRules)
                switch entry.kind {
                case .income, .interest, .debtIn:
                    income += entry.amount
                case .expense, .debtOut:
                    expense += entry.amount
                case .adjustment:
                    income += max(0, entry.amount)
                    expense += max(0, -entry.amount)
                case .transfer:
                    break
                }
            }

            let available = ledger.availableBalance(in: balances)
            // Spending the same amount each day would have used (offset + 1) daily portions by this date.
            // Interest yet to be earned depends on how much the user spends, so exclude it from the limit.
            let availableBeforeInterest = ledger.availableBalance(in: balances, excluding: projectedInterest)
            points.append(ForecastDay(
                date: date, balance: available, income: income, expense: expense, accountBalances: balances,
                availableBeforeInterest: availableBeforeInterest, projectedInterest: projectedInterest,
                availableCashActivity: availableCashActivity
            ))
            safeDaily = min(safeDaily, max(0, availableBeforeInterest / Money(offset + 1)))
        }

        return Forecast(
            days: points, startingBalance: startingBalance, safeDaily: safeDaily,
            startingAccountBalances: startingAccountBalances
        )
    }

    internal var planningAccountRules: [UUID: Bool] {
        Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.countsTowardFreeBalance) })
    }

    private func availableBalance(in balances: [UUID: Money], excluding interest: [UUID: Money]) -> Money {
        accounts.reduce(into: 0) { total, account in
            let balance = balances[account.id, default: 0] - interest[account.id, default: 0]
            total += AvailableCashActivity.available(balance, included: account.countsTowardFreeBalance)
        }
    }

    private func scheduledEntries(from today: Date, through last: Date, calendar: Calendar) -> [Date: [Entry]] {
        var scheduled: [Date: [Entry]] = [:]
        var fulfilled: [PlanOccurrence.ID: Money] = [:]
        var repayments: [UUID: Money] = [:]
        let plans = plansByID
        let repaymentKinds = Dictionary(uniqueKeysWithValues: debts.map { ($0.id, $0.direction.repaymentKind) })

        for entry in entries {
            if let occurrence = occurrenceID(for: entry, plansByID: plans, calendar: calendar) {
                fulfilled[occurrence, default: 0] += entry.amount
            }
            if let debtID = entry.debtID, entry.kind == repaymentKinds[debtID] {
                repayments[debtID, default: 0] += entry.amount
            }
            let date = calendar.startOfDay(for: entry.date)
            if date > today && date <= last {
                scheduled[date, default: []].append(entry)
            }
        }

        for plan in self.plans {
            var dueDates = plan.scheduledDates(from: today, through: last, calendar: calendar)
            if plan.kind == .expense {
                if plan.recurrence == nil {
                    let anchor = calendar.startOfDay(for: plan.date)
                    if anchor < today { dueDates.append(anchor) }
                } else if let lastDueDate = plan.lastScheduledDate(before: today, calendar: calendar) {
                    // Consider only the closest missed repeat, not a growing backlog of hypothetical payments.
                    dueDates.append(lastDueDate)
                }
            }

            for due in dueDates where !plan.isExcluded(on: due, calendar: calendar) {
                let occurrence = PlanOccurrence.ID(planID: plan.id, date: due)
                let remaining = plan.amount - fulfilled[occurrence, default: 0]
                guard remaining > 0 else { continue }
                let date = max(due, today)
                scheduled[date, default: []].append(Entry(
                    id: plan.id,
                    kind: plan.kind.entryKind,
                    title: plan.title,
                    amount: remaining,
                    date: date,
                    accountID: plan.accountID,
                    categoryID: plan.categoryID,
                    allocations: plan.allocations
                ))
            }
        }

        for debt in debts {
            guard let dueDate = debt.dueDate, let accountID = debt.accountID else { continue }
            let remaining = debt.amount - repayments[debt.id, default: 0]
            let due = calendar.startOfDay(for: dueDate)
            guard remaining > 0, due <= last, due >= today || debt.direction == .iOwe else { continue }
            let date = max(due, today)
            scheduled[date, default: []].append(Entry(
                id: debt.id,
                kind: debt.direction.repaymentKind,
                title: debt.name,
                amount: remaining,
                date: date,
                accountID: accountID
            ))
        }

        return scheduled
    }
}
