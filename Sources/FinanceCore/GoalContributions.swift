import Foundation

public struct GoalContributionSuggestion: Sendable, Equatable {
    public let amount: Money
    public let percent: Double
    public let remaining: Money
    public let accountName: String
}

public extension Ledger {
    func suggestedGoalContribution(
        for goalID: UUID,
        from entry: Entry,
        now: Date = Date(),
        days: Int = 30,
        calendar: Calendar = .current
    ) -> GoalContributionSuggestion? {
        guard entry.kind == .income, let goal = goals.first(where: { $0.id == goalID }),
              let source = accounts.first(where: { $0.id == entry.accountID }) else { return nil }

        var receipt = entry
        receipt.goalContribution = nil
        var baseline = self
        baseline.accrueInterest(through: now, calendar: calendar)
        guard (try? baseline.add(receipt, calendar: calendar)) != nil else { return nil }

        let account = destination(for: goal, now: now)
        let progressDate = max(now, receipt.date)
        let remaining = max(0, goal.target - baseline.goalProgress(goal, through: progressDate, calendar: calendar))
        let forecast = baseline.forecast(now: now, days: days, calendar: calendar)
        let amount = savingsCapacity(
            for: receipt, from: source, to: account, forecast: forecast,
            upperBound: min(remaining, receipt.incomeAvailableForGoal), now: now, calendar: calendar
        )
        return GoalContributionSuggestion(
            amount: amount, percent: Double(amount) * 100 / Double(receipt.amount),
            remaining: remaining, accountName: account.name
        )
    }

    @discardableResult
    mutating func addIncome(
        _ entry: Entry,
        to goalID: UUID,
        contribution amount: Money,
        now: Date = Date(),
        days: Int = 30,
        calendar: Calendar = .current
    ) throws -> Entry {
        guard let goalIndex = goals.firstIndex(where: { $0.id == goalID }) else { throw LedgerError.goal }
        guard entry.kind == .income, amount > 0 else { throw LedgerError.goalContribution }
        var receipt = entry
        let goal = goals[goalIndex]

        if let previous = entries.first(where: { $0.id == entry.id }),
           let contribution = previous.goalContribution,
           contribution.goalID == goalID, contribution.amount == amount,
           previous.amount == receipt.amount, previous.accountID == receipt.accountID,
           previous.allocations == receipt.allocations,
           calendar.isDate(previous.date, inSameDayAs: receipt.date) {
            receipt.goalContribution = contribution
            try add(receipt, calendar: calendar)
            return receipt
        }

        guard let suggestion = suggestedGoalContribution(for: goalID, from: receipt, now: now, days: days, calendar: calendar),
              amount <= suggestion.amount else { throw LedgerError.goalContribution }
        let account = destination(for: goal, now: now)
        var updated = self
        updated.accrueInterest(through: now, calendar: calendar)
        if !updated.accounts.contains(where: { $0.id == account.id }) {
            updated.accounts.append(account)
            updated.goals[goalIndex].savingsAccountID = account.id
        }
        receipt.goalContribution = GoalContribution(goalID: goalID, accountID: account.id, amount: amount)
        try updated.add(receipt, calendar: calendar)
        self = updated
        return receipt
    }

    private func destination(for goal: Goal, now: Date) -> Account {
        if let account = accounts.first(where: { $0.id == goal.savingsAccountID }) {
            return account
        }
        if let account = accounts.first(where: { $0.id == goal.accountID }), !account.isSpendable,
           !goals.contains(where: { $0.id != goal.id && $0.accountID == account.id }) {
            return account
        }
        return Account(
            name: "Цель · \(goal.name)", icon: goal.icon, color: goal.color,
            isSpendable: false, interestStart: now
        )
    }

    private func savingsCapacity(
        for entry: Entry, from source: Account, to account: Account, forecast: Forecast,
        upperBound: Money, now: Date, calendar: Calendar
    ) -> Money {
        guard upperBound > 0, forecast.firstShortfall == nil else { return 0 }
        guard source.id != account.id else { return upperBound }

        var capacity = upperBound
        // Keep at least 90% of the limit that the same receipt affords before saving.
        let minimumDaily = forecast.safeDaily - forecast.safeDaily / 10
        let reducesAvailableBalance = source.countsTowardFreeBalance && !account.countsTowardFreeBalance
        let postingDay = calendar.startOfDay(for: entry.date)
        if postingDay <= calendar.startOfDay(for: now) {
            capacity = min(capacity, forecast.startingAccountBalances[source.id, default: 0])
            if reducesAvailableBalance {
                capacity = min(capacity, forecast.startingBalance - minimumDaily)
            }
        }
        for (index, day) in forecast.days.enumerated() where day.date >= postingDay {
            let sourceBalance = day.accountBalances[source.id, default: 0] - day.projectedInterest[source.id, default: 0]
            capacity = min(capacity, sourceBalance)
            if reducesAvailableBalance {
                let plannedSpending = minimumDaily * Money(index + 1)
                capacity = min(capacity, day.availableBeforeInterest - plannedSpending)
            }
        }
        return max(0, capacity)
    }
}
