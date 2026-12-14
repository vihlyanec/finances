import Foundation

public enum AccountRemoval: Sendable, Equatable {
    case delete, archive
}

public enum AccountRemovalError: LocalizedError, Equatable, Sendable {
    case changed, archived, balance, plannedOperations, futureOperations, goal, debt, incomeDistribution

    public var errorDescription: String? {
        switch self {
        case .changed: "Этот счёт изменился. Откройте его заново."
        case .archived: "Выберите активный счёт или верните архивный счёт в список."
        case .balance: "Перед закрытием переведите остаток или сверьте счёт до нуля."
        case .plannedOperations: "Выберите другой счёт для связанных планов или удалите эти планы."
        case .futureOperations: "Выберите другой счёт для операций с будущей датой."
        case .goal: "Выберите другой счёт для связанной цели."
        case .debt: "Выберите другой счёт для связанного непогашенного долга."
        case .incomeDistribution: "Уберите счёт из распределения доходов."
        }
    }
}

public extension Ledger {
    var activeAccounts: [Account] { accounts.filter { !$0.isArchived } }

    /// Keep a historic account available when editing an operation that already references it.
    func selectableAccounts(including currentID: UUID?) -> [Account] {
        accounts.filter { !$0.isArchived || $0.id == currentID }
    }

    func accountRemoval(
        for id: UUID, on date: Date = .now, calendar: Calendar = .current
    ) throws -> AccountRemoval {
        guard accounts.contains(where: { $0.id == id && !$0.isArchived }) else { throw AccountRemovalError.changed }

        let linkedEntries = entries.filter { $0.linkedAccountIDs.contains(id) }
        let linkedPlans = plans.filter { $0.linkedAccountIDs.contains(id) }
        let linkedDebts = debts.filter { $0.accountID == id }
        let today = calendar.startOfDay(for: date)
        guard !linkedEntries.contains(where: { calendar.startOfDay(for: $0.date) > today }) else {
            throw AccountRemovalError.futureOperations
        }
        let occurrences = linkedPlans.map { PlanOccurrence(plan: $0, date: $0.date, calendar: calendar) }
        guard !linkedPlans.contains(where: { $0.recurrence != nil }),
              pendingPlanOccurrences(occurrences, calendar: calendar).isEmpty else {
            throw AccountRemovalError.plannedOperations
        }
        guard !goals.contains(where: { $0.accountID == id || $0.savingsAccountID == id }) else {
            throw AccountRemovalError.goal
        }
        guard !linkedDebts.contains(where: { remaining(for: $0, through: date) > 0 }) else {
            throw AccountRemovalError.debt
        }
        guard !allocations.contains(where: { $0.accountID == id }) else {
            throw AccountRemovalError.incomeDistribution
        }

        var current = self
        current.accrueInterest(through: date, calendar: calendar)
        let hasHistory = !linkedEntries.isEmpty || !linkedPlans.isEmpty || !linkedDebts.isEmpty
            || current.entries.contains { $0.accountID == id }
        guard hasHistory else { return .delete }
        guard current.balances(through: date, calendar: calendar)[id, default: 0] == 0 else {
            throw AccountRemovalError.balance
        }
        return .archive
    }

    mutating func removeAccount(
        _ id: UUID, as removal: AccountRemoval, on date: Date = .now, calendar: Calendar = .current
    ) throws {
        let currentRemoval = try accountRemoval(for: id, on: date, calendar: calendar)
        guard currentRemoval == removal, let index = accounts.firstIndex(where: { $0.id == id }) else {
            throw AccountRemovalError.changed
        }

        switch removal {
        case .delete:
            accounts.remove(at: index)
            if let settings = accountSidebarSettings {
                accountSidebarSettings = settings.normalized(for: accounts)
            }
        case .archive:
            accrueInterest(through: date, calendar: calendar)
            accounts[index].archiveStatus = true
        }
    }

    mutating func restoreAccount(_ id: UUID) throws {
        guard let index = accounts.firstIndex(where: { $0.id == id && $0.isArchived }) else {
            throw AccountRemovalError.changed
        }
        accounts[index].archiveStatus = false
    }
}

extension Ledger {
    func validateActiveAccounts(_ ids: Set<UUID>, preserving previous: Set<UUID> = []) throws {
        let newLinks = ids.subtracting(previous)
        if accounts.contains(where: { $0.isArchived && newLinks.contains($0.id) }) {
            throw AccountRemovalError.archived
        }
    }
}

extension Entry {
    var linkedAccountIDs: Set<UUID> {
        var ids = Set(allocations.map(\.accountID))
        ids.insert(accountID)
        if let destinationID { ids.insert(destinationID) }
        if let goalContribution { ids.insert(goalContribution.accountID) }
        return ids
    }
}

extension Plan {
    var linkedAccountIDs: Set<UUID> { Set(allocations.map(\.accountID)).union([accountID]) }
}
