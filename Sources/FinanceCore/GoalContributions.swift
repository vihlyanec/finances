import Foundation

public struct GoalContributionSuggestion: Sendable, Equatable {
    public let amount: Money
    public let percent: Double
    public let remaining: Money
    public let accountName: String
}

public extension Ledger {
    func goalSpendingAccount(for goal: Goal) -> Account? {
        for id in [goal.savingsAccountID, goal.accountID].compactMap({ $0 }) {
            if let account = accounts.first(where: { $0.id == id && !$0.isArchived }) {
                return account
            }
        }
        return nil
    }

    /// Old manually tracked goals become reserve accounts without changing existing linked accounts.
    mutating func materializeGoalAccounts() {
        for id in goals.map(\.id) {
            _ = try? ensureGoalAccount(id)
        }
    }

    @discardableResult
    mutating func saveGoal(_ goal: Goal, expecting original: Goal? = nil) throws -> UUID {
        let index = goals.firstIndex { $0.id == goal.id }
        guard index.map({ goals[$0] }) == original else { throw GoalEditError.changed }
        guard goal.target > 0 else { throw LedgerError.amount }
        guard !goal.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LedgerError.title }
        if let id = goal.accountID {
            guard accounts.contains(where: { $0.id == id }) else { throw LedgerError.account }
            if original?.accountID != id {
                try validateActiveAccounts([id])
            }
        }

        var goal = goal
        if let original {
            goal.savingsAccountID = original.savingsAccountID
            if original.accountID != nil && goal.accountID == nil {
                // Manual amounts were ignored while a linked account supplied the balance.
                goal.saved = 0
            } else if original.savingsAccountID != nil {
                // Only account operations can change an already materialized balance.
                goal.saved = original.saved
            }
        }
        var updated = self
        if let index {
            updated.goals[index] = goal
            if let original, original.name != goal.name, let savingsID = original.savingsAccountID,
               savingsID != original.accountID,
               let accountIndex = updated.accounts.firstIndex(where: { $0.id == savingsID }),
               updated.accounts[accountIndex].name == Self.defaultGoalAccountName(original.name) {
                updated.accounts[accountIndex].name = Self.defaultGoalAccountName(goal.name)
            }
        } else {
            updated.goals.append(goal)
        }
        let accountID = try updated.ensureGoalAccount(goal.id)
        self = updated
        return accountID
    }

    @discardableResult
    mutating func ensureGoalAccount(_ goalID: UUID) throws -> UUID {
        guard let index = goals.firstIndex(where: { $0.id == goalID }) else { throw LedgerError.goal }
        let goal = goals[index]
        if let account = goalSpendingAccount(for: goal) {
            if goal.accountID == nil, goal.saved > 0, let accountIndex = accounts.firstIndex(where: { $0.id == account.id }),
               balances(through: .distantFuture)[account.id, default: 0] >= 0 {
                let corrected = account.openingBalance.addingReportingOverflow(goal.saved)
                guard !corrected.overflow else { throw LedgerError.amount }
                accounts[accountIndex].openingBalance = corrected.partialValue
                goals[index].saved = 0
            }
            return account.id
        }
        guard goal.accountID == nil && goal.savingsAccountID == nil else {
            // Preserve a historic goal's account link when all of its accounts are unavailable.
            if accounts.contains(where: { $0.id == goal.accountID || $0.id == goal.savingsAccountID }) {
                throw AccountRemovalError.archived
            }
            throw LedgerError.account
        }

        let account = Self.newGoalAccount(for: goal, openingBalance: max(0, goal.saved))
        if let existing = accounts.first(where: { $0.id == account.id }) {
            guard !existing.isArchived else { throw AccountRemovalError.archived }
        } else {
            accounts.append(account)
        }
        goals[index].savingsAccountID = account.id
        goals[index].saved = 0
        return account.id
    }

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

        let account = destination(for: goal)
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
        let account = destination(for: goal)
        var updated = self
        updated.accrueInterest(through: now, calendar: calendar)
        if !updated.accounts.contains(where: { $0.id == account.id }) {
            updated.accounts.append(account)
        }
        if account.id != goal.accountID {
            updated.goals[goalIndex].savingsAccountID = account.id
        }
        receipt.goalContribution = GoalContribution(goalID: goalID, accountID: account.id, amount: amount)
        try updated.add(receipt, calendar: calendar)
        self = updated
        return receipt
    }

    private func destination(for goal: Goal) -> Account {
        if let account = accounts.first(where: { $0.id == goal.savingsAccountID }) {
            return account
        }
        if let account = accounts.first(where: { $0.id == goal.accountID }), !account.isSpendable,
           !goals.contains(where: { $0.id != goal.id && $0.accountID == account.id }) {
            return account
        }
        return Self.newGoalAccount(for: goal)
    }

    private static func newGoalAccount(for goal: Goal, openingBalance: Money = 0) -> Account {
        Account(
            id: goalSavingsAccountID(goalID: goal.id), name: defaultGoalAccountName(goal.name),
            openingBalance: openingBalance, icon: goal.icon, color: goal.color,
            isSpendable: false, interestStart: .distantPast
        )
    }

    private static func defaultGoalAccountName(_ goalName: String) -> String {
        "Цель · \(goalName)"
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

private enum GoalEditError: LocalizedError {
    case changed

    var errorDescription: String? { "Цель изменилась. Откройте её заново." }
}
