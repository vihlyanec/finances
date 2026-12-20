import Foundation

public struct Ledger: Codable, Sendable, Equatable {
    public var accounts: [Account] = []
    public var categories: [Category] = []
    public var entries: [Entry] = []
    public var plans: [Plan] = []
    public var goals: [Goal] = []
    public var debts: [Debt] = []
    public var allocations: [Allocation] = []
    public var accountSidebarSettings: AccountSidebarSettings?
    var deletedEntryIDs: [UUID]?

    public init() {}

    public func balance(for accountID: UUID, through date: Date = Date()) -> Money {
        balances(through: date, calendar: .current)[accountID, default: 0]
    }

    public func actual(for planID: UUID, through date: Date = Date()) -> Money {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        return entries.reduce(into: 0) { total, entry in
            if entry.planID == planID && calendar.startOfDay(for: entry.date) <= day {
                total += entry.amount
            }
        }
    }

    public func goalProgress(_ goal: Goal, through date: Date = Date(), calendar: Calendar = .current) -> Money {
        guard goal.accountID != nil || goal.savingsAccountID != nil else { return max(0, goal.saved) }
        let accountBalances = balances(through: date, calendar: calendar)
        let base = goal.accountID.map { accountBalances[$0, default: 0] } ?? goal.saved
        let dedicated = goal.savingsAccountID.flatMap { $0 == goal.accountID ? nil : accountBalances[$0] } ?? 0
        return max(0, base) + max(0, dedicated)
    }

    public func remaining(for debt: Debt, through date: Date = Date()) -> Money {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let installments = entries.reduce(into: Money(0)) { total, entry in
            if entry.debtID == debt.id && entry.kind == debt.direction.repaymentKind
                && calendar.startOfDay(for: entry.date) <= day {
                total += entry.amount
            }
        }
        return max(0, debt.amount - installments)
    }

    public func debtPrincipal(for debt: Debt) -> Entry? {
        entries.first { $0.debtID == debt.id && $0.kind == debt.direction.principalKind }
    }

    /// Removes the confirmed loan and its postings together. Balances are derived from the remaining entries.
    public mutating func deleteDebt(_ debt: Debt, expectingEntries expected: [Entry], calendar: Calendar = .current) throws {
        guard let index = debts.firstIndex(where: { $0.id == debt.id }), debts[index] == debt else {
            throw DebtEditError.changed
        }
        let linkedEntries = entries.filter { $0.debtID == debt.id }
        guard Dictionary(grouping: linkedEntries, by: \.id) == Dictionary(grouping: expected, by: \.id) else {
            throw DebtEditError.changed
        }

        var updated = self
        for entry in linkedEntries {
            try updated.deleteEntry(entry.id, expecting: entry, calendar: calendar)
        }
        updated.debts.remove(at: index)
        self = updated
    }

    /// Saves the loan and optionally records its principal. The repayment account and past repayments are independent.
    public mutating func saveDebt(
        _ debt: Debt, principalAccountID: UUID?, expecting original: Debt? = nil,
        expectingPrincipal originalPrincipal: Entry? = nil, now: Date = .now, calendar: Calendar = .current
    ) throws {
        let index = debts.firstIndex { $0.id == debt.id }
        let existing = index.map { debts[$0] }
        guard existing == original else { throw DebtEditError.changed }
        let linkedEntries = entries.filter { $0.debtID == debt.id }
        let direction = existing?.direction ?? debt.direction
        let principals = linkedEntries.filter { $0.kind == direction.principalKind }
        guard principals.count <= 1 else { throw DebtEditError.multiplePrincipals }
        let principal = principals.first
        guard principal == originalPrincipal else { throw DebtEditError.changed }
        guard linkedEntries.isEmpty || direction == debt.direction else { throw DebtEditError.direction }
        guard Self.validAmount(debt.amount) else { throw LedgerError.amount }
        guard !debt.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LedgerError.title }
        guard debt.date.timeIntervalSinceReferenceDate.isFinite,
              debt.dueDate?.timeIntervalSinceReferenceDate.isFinite != false else { throw DebtEditError.date }

        let day = calendar.startOfDay(for: debt.date)
        if let dueDate = debt.dueDate, calendar.startOfDay(for: dueDate) < day { throw DebtEditError.date }
        if principalAccountID != nil, day > calendar.startOfDay(for: now) { throw DebtEditError.futurePrincipal }
        if let accountID = debt.accountID {
            guard accounts.contains(where: { $0.id == accountID }) else { throw LedgerError.account }
            try validateActiveAccounts([accountID], preserving: Set(existing.flatMap(\.accountID).map { [$0] } ?? []))
        }

        var repaid: Int128 = 0
        for payment in linkedEntries where payment.kind == debt.direction.repaymentKind {
            guard calendar.startOfDay(for: payment.date) >= day else { throw DebtEditError.repaymentBeforePrincipal }
            repaid += Int128(payment.amount)
        }
        guard repaid <= Int128(debt.amount) else { throw DebtEditError.repaidAmount }

        var updated = self
        if let index {
            updated.debts[index] = debt
        } else {
            updated.debts.append(debt)
        }
        if let accountID = principalAccountID {
            let entry = Entry(
                id: principal?.id ?? nextDebtPrincipalID(debt.id), kind: debt.direction.principalKind,
                title: debt.name, amount: debt.amount, date: debt.date, accountID: accountID,
                debtID: debt.id, note: debt.note
            )
            try updated.add(entry, calendar: calendar)
        } else if let principal {
            try updated.deleteEntry(principal.id, expecting: principal, calendar: calendar)
        }
        self = updated
    }

    private func nextDebtPrincipalID(_ debtID: UUID) -> UUID {
        // Two offline devices recording the same principal use the same ID. Re-enabling a deleted
        // principal uses a new deterministic generation so the old deletion remains authoritative.
        let deleted = Set(deletedEntryIDs ?? [])
        var generation = 0
        var id = Self.debtPrincipalEntryID(debtID: debtID, generation: generation)
        while deleted.contains(id) {
            generation += 1
            id = Self.debtPrincipalEntryID(debtID: debtID, generation: generation)
        }
        return id
    }

    public mutating func updateAccount(_ account: Account, through date: Date = Date()) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else {
            accounts.append(account)
            return
        }

        accrueInterest(through: date)
        let previous = accounts[index]
        var updated = account
        updated.interestProcessedThrough = previous.interestProcessedThrough
        if !previous.accruesDaily && updated.accruesDaily {
            updated.interestStart = max(updated.interestStart, date)
        }
        accounts[index] = updated
    }

    public mutating func moveAccount(_ id: UUID, up: Bool) {
        let visible = accounts.indices.filter { !accounts[$0].isArchived }
        guard let index = visible.firstIndex(where: { accounts[$0].id == id }) else { return }
        let destination = up ? index - 1 : index + 1
        guard visible.indices.contains(destination) else { return }
        accounts.swapAt(visible[index], visible[destination])
    }

    public mutating func add(_ entry: Entry, calendar: Calendar = .current) throws {
        guard deletedEntryIDs?.contains(entry.id) != true else { throw LedgerError.deletedEntry }
        let existingIndex = entries.firstIndex { $0.id == entry.id }
        try validateActiveAccounts(entry.linkedAccountIDs, preserving: existingIndex.map { entries[$0].linkedAccountIDs } ?? [])
        if entry.kind == .adjustment {
            guard entry.amount != 0 && entry.amount.magnitude <= UInt64(Self.maxAmount) else {
                throw LedgerError.amount
            }
        } else {
            guard Self.validAmount(entry.amount) else { throw LedgerError.amount }
        }
        try validateCommon(title: entry.title, accountID: entry.accountID, allocations: entry.allocations)

        if entry.kind == .transfer {
            guard let destinationID = entry.destinationID,
                  destinationID != entry.accountID,
                  accounts.contains(where: { $0.id == destinationID }) else {
                throw LedgerError.transfer
            }
        } else if entry.destinationID != nil {
            throw LedgerError.transfer
        }

        let kind: CategoryKind?
        switch entry.kind {
        case .income: kind = .income
        case .expense: kind = .expense
        default: kind = nil
        }
        if let categoryID = entry.categoryID,
           !categories.contains(where: { $0.id == categoryID && $0.kind == kind }) {
            throw LedgerError.category
        }

        if entry.kind != .income && !entry.allocations.isEmpty {
            throw LedgerError.allocation
        }
        if let contribution = entry.goalContribution {
            let previous = entries.first { $0.id == entry.id }?.goalContribution
            guard entry.kind == .income, contribution.amount > 0,
                  contribution.amount <= entry.incomeAvailableForGoal,
                  accounts.contains(where: { $0.id == contribution.accountID }),
                  let goal = goals.first(where: { $0.id == contribution.goalID }),
                  goal.accountID == contribution.accountID || goal.savingsAccountID == contribution.accountID
                    || previous?.goalID == goal.id && previous?.accountID == contribution.accountID
            else { throw LedgerError.goalContribution }
        }
        try validatePlanLink(for: entry, kind: kind, calendar: calendar)

        if entry.kind == .debtIn || entry.kind == .debtOut {
            guard let debtID = entry.debtID,
                  let debt = debts.first(where: { $0.id == debtID }) else {
                throw LedgerError.debt
            }
            if entry.kind == debt.direction.repaymentKind {
                let alreadyRepaid = entries.reduce(into: Money(0)) { total, installment in
                    if installment.id != entry.id && installment.debtID == debtID
                        && installment.kind == debt.direction.repaymentKind {
                        total += installment.amount
                    }
                }
                guard entry.amount <= debt.amount - alreadyRepaid else { throw LedgerError.repayment }
            }
        } else if entry.debtID != nil {
            throw LedgerError.debt
        }

        if let index = existingIndex {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }

    /// Removes the recorded operation and all its postings while keeping any linked plan, goal, or debt.
    public mutating func deleteEntry(_ id: UUID, expecting expected: Entry? = nil, calendar: Calendar = .current) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              expected.map({ entries[index] == $0 }) ?? true else { throw LedgerError.changedEntry }

        let removed = entries.remove(at: index)
        var deleted = Set(deletedEntryIDs ?? [])
        deleted.insert(id)
        if removed.kind == .interest {
            deleted.insert(Self.interestDeletionID(accountID: removed.accountID, date: removed.date))
            if let accountIndex = accounts.firstIndex(where: { $0.id == removed.accountID }) {
                // Older ledgers derive the accrual cursor from the last recorded interest.
                // Keep that boundary when deleting its entry so past days are not replayed.
                let day = calendar.startOfDay(for: removed.date)
                let lastPosting = entries.lazy.filter { $0.kind == .interest && $0.accountID == removed.accountID }
                    .map { calendar.startOfDay(for: $0.date) }.max() ?? day
                let cursor = accounts[accountIndex].interestProcessedThrough ?? lastPosting
                accounts[accountIndex].interestProcessedThrough = max(cursor, day)
            }
        }
        deletedEntryIDs = deleted.sorted { $0.uuidString < $1.uuidString }
    }

    public mutating func add(_ plan: Plan, calendar: Calendar = .current) throws {
        let existingIndex = plans.firstIndex { $0.id == plan.id }
        try validateActiveAccounts(plan.linkedAccountIDs, preserving: existingIndex.map { plans[$0].linkedAccountIDs } ?? [])
        guard Self.validAmount(plan.amount) else { throw LedgerError.amount }
        try validateCommon(title: plan.title, accountID: plan.accountID, allocations: plan.allocations)
        if let categoryID = plan.categoryID,
           !categories.contains(where: { $0.id == categoryID && $0.kind == plan.kind }) {
            throw LedgerError.category
        }
        if plan.kind != .income && !plan.allocations.isEmpty {
            throw LedgerError.allocation
        }
        if entries.contains(where: { $0.planID == plan.id && $0.kind != plan.kind.entryKind }) {
            throw LedgerError.plan
        }

        if let index = existingIndex {
            if plans[index].recurrence == nil && plan.recurrence != nil {
                let oldDueDate = calendar.startOfDay(for: plans[index].date)
                for entryIndex in entries.indices where entries[entryIndex].planID == plan.id
                    && entries[entryIndex].planOccurrenceDate == nil {
                    entries[entryIndex].planOccurrenceDate = oldDueDate
                }
            }
            var updated = plan
            updated.deletedDates = plans[index].deletedDates
            let skips = plans[index].skippedDates ?? []
            if plans[index].date == updated.date && plans[index].recurrence == updated.recurrence {
                updated.skippedDates = plans[index].skippedDates
            } else {
                let retainedDates = skips.filter { date in
                    let day = calendar.startOfDay(for: date)
                    return !updated.scheduledDates(from: day, through: day, calendar: calendar).isEmpty
                }
                updated.skippedDates = retainedDates.isEmpty ? nil : retainedDates
            }
            plans[index] = updated
        } else {
            plans.append(plan)
        }
    }

    /// Removes a plan while keeping the recorded operations it previously tracked.
    public mutating func deletePlan(_ id: UUID) {
        plans.removeAll { $0.id == id }
        entries = entriesWithoutPlanLinks(to: [id])
    }

    /// Removes one date from a repeating plan without changing its rule or recorded operations.
    public mutating func deletePlanOccurrence(_ occurrence: PlanOccurrence, calendar: Calendar = .current) throws {
        let day = calendar.startOfDay(for: occurrence.date)
        guard let index = plans.firstIndex(where: { $0.id == occurrence.plan.id }),
              plans[index].recurrence != nil,
              !plans[index].scheduledDates(from: day, through: day, calendar: calendar).isEmpty else {
            throw LedgerError.planOccurrence
        }
        guard !plans[index].isDeleted(on: day, calendar: calendar) else { return }
        plans[index].deletedDates = ((plans[index].deletedDates ?? []) + [day]).sorted()
    }

    func entriesWithoutPlanLinks(to removedPlans: Set<UUID>) -> [Entry] {
        guard !removedPlans.isEmpty else { return entries }
        return entries.map { entry in
            guard let id = entry.planID, removedPlans.contains(id) else { return entry }
            var unlinked = entry
            unlinked.planID = nil
            unlinked.planOccurrenceDate = nil
            return unlinked
        }
    }

    public mutating func setPlanOccurrenceSkipped(
        _ occurrence: PlanOccurrence,
        skipped: Bool,
        calendar: Calendar = .current
    ) throws {
        let day = calendar.startOfDay(for: occurrence.date)
        guard let index = plans.firstIndex(where: { $0.id == occurrence.plan.id }),
              !plans[index].scheduledDates(from: day, through: day, calendar: calendar).isEmpty else {
            throw LedgerError.planOccurrence
        }

        guard !plans[index].isDeleted(on: day, calendar: calendar) else { throw LedgerError.deletedPlanOccurrence }

        let current = PlanOccurrence(plan: plans[index], date: day, calendar: calendar)
        guard current.isSkipped != skipped else { return }
        var dates = current.plan.skippedDates ?? []
        if skipped {
            guard actual(for: current, through: .distantFuture, calendar: calendar) < current.plan.amount else {
                throw LedgerError.completedPlanOccurrence
            }
            dates.append(day)
            dates.sort()
        } else {
            dates.removeAll { calendar.isDate($0, inSameDayAs: day) }
        }
        plans[index].skippedDates = dates.isEmpty ? nil : dates
    }

    @discardableResult
    public mutating func reconcile(
        accountID: UUID,
        balance targetBalance: Money,
        date: Date = Date(),
        note: String = ""
    ) -> Entry? {
        guard activeAccounts.contains(where: { $0.id == accountID }) else { return nil }
        accrueInterest(through: date)
        let (difference, overflow) = targetBalance.subtractingReportingOverflow(balance(for: accountID, through: date))
        guard !overflow && difference != 0 else { return nil }
        let entry = Entry(
            kind: .adjustment,
            title: "Сверка остатка",
            amount: difference,
            date: date,
            accountID: accountID,
            note: note
        )
        guard (try? add(entry)) != nil else { return nil }
        return entry
    }

    public mutating func accrueInterest(through date: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: date)
        let dailyEntries = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
        let deleted = Set(deletedEntryIDs ?? [])
        for index in accounts.indices {
            let account = accounts[index]
            guard !account.isArchived, account.accruesDaily, account.annualRate.isFinite, account.annualRate > 0 else { continue }
            let start = calendar.startOfDay(for: account.interestStart)
            let lastPosting = entries.lazy.filter { $0.kind == .interest && $0.accountID == account.id }
                .map { calendar.startOfDay(for: $0.date) }
                .max()
            let cursor = max(start, account.interestProcessedThrough ?? lastPosting ?? start)
            guard cursor < today else { continue }

            var currentBalance = entries.reduce(into: account.openingBalance) { total, entry in
                if calendar.startOfDay(for: entry.date) <= cursor {
                    total += entry.postings.filter { $0.accountID == account.id }.reduce(0) { $0 + $1.amount }
                }
            }

            var day = cursor
            while day < today, let next = calendar.date(byAdding: .day, value: 1, to: day) {
                let interest = Self.dailyInterest(on: currentBalance, annualRate: account.annualRate)
                if interest > 0 {
                    let id = Self.interestEntryID(accountID: account.id, date: next, calendar: calendar)
                    if !deleted.contains(id) && (deleted.isEmpty || !deleted.contains(Self.interestDeletionID(accountID: account.id, date: next))) {
                        entries.append(Entry(id: id, kind: .interest, title: "Процент на остаток", amount: interest,
                                             date: next, accountID: account.id))
                        currentBalance += interest
                    }
                }
                for entry in dailyEntries[next, default: []] {
                    currentBalance += entry.postings.filter { $0.accountID == account.id }.reduce(0) { $0 + $1.amount }
                }
                day = next
            }
            accounts[index].interestProcessedThrough = day
        }
    }

    public func balances(through date: Date = Date(), calendar: Calendar = .current) -> [UUID: Money] {
        let day = calendar.startOfDay(for: date)
        var result: [UUID: Money] = [:]
        for account in accounts {
            result[account.id] = account.openingBalance
        }
        for entry in entries where calendar.startOfDay(for: entry.date) <= day {
            for posting in entry.postings {
                result[posting.accountID, default: 0] += posting.amount
            }
        }
        return result
    }

    static func dailyInterest(on balance: Money, annualRate: Double) -> Money {
        guard balance > 0, annualRate.isFinite, annualRate > 0, annualRate <= 100,
              let rate = Decimal(string: String(annualRate), locale: Locale(identifier: "en_US_POSIX")) else {
            return 0
        }
        var exact = Decimal(balance) * rate / 36_500
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    private func validatePlanLink(for entry: Entry, kind: CategoryKind?, calendar: Calendar) throws {
        guard let planID = entry.planID else {
            if entry.planOccurrenceDate != nil { throw LedgerError.planOccurrence }
            return
        }
        guard let plan = plans.first(where: { $0.id == planID && $0.kind == kind }) else {
            throw LedgerError.plan
        }
        if entry.planOccurrenceDate == nil && plan.recurrence != nil { throw LedgerError.planOccurrence }
        let day = calendar.startOfDay(for: entry.planOccurrenceDate ?? plan.date)
        if plan.isExcluded(on: day, calendar: calendar) {
            let retainsLink = entries.contains {
                $0.id == entry.id && $0.planID == planID &&
                    calendar.isDate($0.planOccurrenceDate ?? plan.date, inSameDayAs: day)
            }
            guard retainsLink else {
                if plan.isDeleted(on: day, calendar: calendar) { throw LedgerError.deletedPlanOccurrence }
                throw LedgerError.skippedPlanOccurrence
            }
        }

        if !plan.scheduledDates(from: day, through: day, calendar: calendar).isEmpty { return }
        let knownDate = entries.contains {
            $0.planID == planID && $0.planOccurrenceDate.map { calendar.isDate($0, inSameDayAs: day) } == true
        }
        if !knownDate { throw LedgerError.planOccurrence }
    }

    private func validateCommon(title: String, accountID: UUID, allocations: [Allocation]) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LedgerError.title }
        let accountIDs = Set(accounts.map(\.id))
        guard accountIDs.contains(accountID) else { throw LedgerError.account }

        var sum = Decimal(0)
        var destinations = Set<UUID>()
        for allocation in allocations {
            guard accountIDs.contains(allocation.accountID),
                  destinations.insert(allocation.accountID).inserted,
                  let percent = allocation.decimalPercent else {
                throw LedgerError.allocation
            }
            sum += percent
        }
        guard sum <= 100 else { throw LedgerError.allocation }
    }

    private static let maxAmount: Money = 1_000_000_000_000_000

    static func validAmount(_ amount: Money) -> Bool {
        amount > 0 && amount <= maxAmount
    }
}

public enum LedgerError: LocalizedError {
    case amount, title, account, transfer, category, allocation, plan, planOccurrence
    case completedPlanOccurrence, skippedPlanOccurrence, debt, repayment, goal, goalContribution
    case deletedPlanOccurrence, changedEntry, deletedEntry

    public var errorDescription: String? {
        switch self {
        case .amount: "Введите допустимую сумму."
        case .title: "Укажите название операции."
        case .account: "Выберите существующий счёт."
        case .transfer: "Выберите два разных счёта для перевода."
        case .category: "Выберите категорию для этого вида операции."
        case .allocation: "Укажите разные счета и положительные доли, в сумме до 100%."
        case .plan: "Выберите план того же вида, что и операция."
        case .planOccurrence: "Выберите конкретную дату из расписания плана."
        case .completedPlanOccurrence: "Этот план уже выполнен."
        case .skippedPlanOccurrence: "Восстановите пропущенный план, чтобы записать факт."
        case .deletedPlanOccurrence: "Этот повтор плана удалён."
        case .changedEntry: "Операция изменилась или уже удалена. Обновите список операций."
        case .deletedEntry: "Эта операция уже удалена."
        case .debt: "Свяжите операцию с существующим долгом."
        case .repayment: "Сумма погашения превышает остаток долга."
        case .goal: "Выберите существующую цель."
        case .goalContribution: "Сумма для цели превышает доступную долю дохода или безопасный лимит."
        }
    }
}

enum DebtEditError: LocalizedError, Equatable {
    case changed, multiplePrincipals, direction, date, futurePrincipal, repaymentBeforePrincipal, repaidAmount

    var errorDescription: String? {
        switch self {
        case .changed: "Долг или связанные операции изменились. Откройте долг заново."
        case .multiplePrincipals: "У этого долга несколько операций займа. Проверьте записи в разделе «Операции»."
        case .direction: "Направление долга нельзя изменить, пока с ним связаны операции."
        case .date: "Укажите дату займа. Срок возврата должен быть в этот день или позже."
        case .futurePrincipal: "Для записи операции выберите сегодня или прошедшую дату займа."
        case .repaymentBeforePrincipal: "Дата займа должна быть в день первого возврата или раньше."
        case .repaidAmount: "Сумма займа меньше уже возвращённой суммы."
        }
    }
}

public struct LedgerPersistence: Sendable {
    public var url: URL

    public init(url: URL = Self.defaultURL) {
        self.url = url
    }

    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Finances", directoryHint: .isDirectory)
            .appending(path: "ledger.json")
    }

    public func load() throws -> Ledger? {
        do {
            return try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ ledger: Ledger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(ledger).write(to: url, options: .atomic)
    }
}
