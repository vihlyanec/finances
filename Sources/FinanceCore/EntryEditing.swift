import Foundation

public extension Ledger {
    /// Replaces the original posting in place, rejecting a save after a concurrent edit or deletion.
    @discardableResult
    mutating func updateEntry(
        _ entry: Entry, expecting original: Entry,
        contributingToGoal contribution: (goalID: UUID, amount: Money)? = nil,
        now: Date = .now, calendar: Calendar = .current
    ) throws -> Entry {
        guard entry.id == original.id, entries.first(where: { $0.id == original.id }) == original else {
            throw LedgerError.changedEntry
        }
        guard entry.date.timeIntervalSinceReferenceDate.isFinite else { throw EntryEditError.date }
        let editableKinds: Set<EntryKind> = [.income, .expense, .transfer]
        guard entry.kind == original.kind ||
                (editableKinds.contains(original.kind) && editableKinds.contains(entry.kind)) else {
            throw EntryEditError.kind
        }
        guard entry.debtID == original.debtID else { throw LedgerError.debt }

        if original.kind == .interest {
            // Interest is identified by its account and date for accrual and sync.
            guard entry.accountID == original.accountID, entry.date == original.date else {
                throw EntryEditError.interestPosition
            }
        }
        if let debtID = original.debtID {
            guard contribution == nil, let index = debts.firstIndex(where: { $0.id == debtID }) else {
                throw LedgerError.debt
            }
            let debt = debts[index]
            if entry.kind == debt.direction.principalKind {
                try updatePrincipal(entry, expecting: original, debtIndex: index, now: now, calendar: calendar)
                return entry
            }
            if entry.date != original.date, calendar.startOfDay(for: entry.date) < calendar.startOfDay(for: debt.date) {
                throw DebtEditError.repaymentBeforePrincipal
            }
        }
        if let contribution {
            return try addIncome(entry, to: contribution.goalID, contribution: contribution.amount,
                                 now: now, calendar: calendar)
        }
        try add(entry, calendar: calendar)
        return entry
    }

    private mutating func updatePrincipal(
        _ entry: Entry, expecting original: Entry, debtIndex: Int, now: Date, calendar: Calendar
    ) throws {
        let debt = debts[debtIndex]
        var revisedDebt = debt
        if entry.title != original.title { revisedDebt.name = entry.title }
        if entry.note != original.note { revisedDebt.note = entry.note }
        if entry.amount != original.amount { revisedDebt.amount = entry.amount }
        if entry.date != original.date { revisedDebt.date = entry.date }
        guard revisedDebt != debt else {
            try add(entry, calendar: calendar)
            return
        }

        var updated = self
        if revisedDebt.amount != debt.amount || revisedDebt.date != debt.date {
            try updated.saveDebt(revisedDebt, principalAccountID: entry.accountID,
                                 expecting: debt, expectingPrincipal: original, now: now, calendar: calendar)
        } else {
            guard entries.lazy.filter({ $0.debtID == debt.id && $0.kind == debt.direction.principalKind }).count == 1 else {
                throw DebtEditError.multiplePrincipals
            }
            updated.debts[debtIndex] = revisedDebt
        }
        // Keep the operation itself intact, including older entries with custom titles or notes.
        try updated.add(entry, calendar: calendar)
        self = updated
    }
}

enum EntryEditError: LocalizedError {
    case date, kind, interestPosition

    var errorDescription: String? {
        switch self {
        case .date: "Укажите дату операции."
        case .kind: "Для этой операции нельзя изменить тип."
        case .interestPosition: "Счёт и дата начисленного процента закреплены за начислением."
        }
    }
}
