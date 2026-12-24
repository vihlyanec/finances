import CryptoKit
import Foundation

public struct LedgerSyncBaseline: Codable, Equatable, Sendable {
    public let accountID: String
    public let ledger: Ledger

    public init(accountID: String, ledger: Ledger) {
        self.accountID = accountID
        self.ledger = ledger
    }

    /// Older clients could save a baseline without entry-deletion metadata from its revision.
    public func matchesRevision(_ revision: Ledger) -> Bool {
        if ledger == revision { return true }
        guard ledger.deletedEntryIDs == nil else { return false }
        var legacyRevision = revision
        legacyRevision.deletedEntryIDs = nil
        return ledger == legacyRevision
    }
}

public enum LedgerSyncConflict: LocalizedError, Equatable, Sendable {
    case independentBooks
    case missingCloudBook
    case overlappingChange(section: String)
    case inconsistentBook(section: String)

    public var errorDescription: String? {
        switch self {
        case .independentBooks:
            "На устройстве и в iCloud уже есть разные книги. Обе сохранены. Синхронизация пока приостановлена."
        case .missingCloudBook:
            "Общая книга больше недоступна в iCloud. Локальная книга сохранена."
        case .overlappingChange(let section):
            "На двух устройствах одновременно изменились данные в разделе «\(section)». Обе версии сохранены."
        case .inconsistentBook(let section):
            "Изменения в разделе «\(section)» нельзя безопасно объединить. Обе версии сохранены."
        }
    }
}

public extension Ledger {
    /// A device with no recorded local data may adopt an existing cloud book, but never publishes its starter data.
    static func preparingSync(
        local: Ledger, hasLocalData: Bool, remote: Ledger?, baseline: Ledger?
    ) throws -> Ledger? {
        if let baseline {
            guard let remote else { throw LedgerSyncConflict.missingCloudBook }
            return try reconcilingSync(local: hasLocalData ? local : baseline, remote: remote, baseline: baseline)
        }

        let localDeletions = Set(local.deletedEntryIDs ?? [])
        guard let remote else { return hasLocalData ? local.normalizingForSync(entryDeletions: localDeletions) : nil }
        let remoteDeletions = Set(remote.deletedEntryIDs ?? [])
        guard hasLocalData else { return remote.normalizingForSync(entryDeletions: remoteDeletions) }
        let deletions = localDeletions.union(remoteDeletions)
        let normalizedRemote = remote.normalizingForSync(entryDeletions: deletions)
        guard local.normalizingForSync(entryDeletions: deletions) == normalizedRemote else {
            throw LedgerSyncConflict.independentBooks
        }
        return normalizedRemote
    }

    static func reconcilingSync(local: Ledger, remote: Ledger, baseline: Ledger) throws -> Ledger {
        // Older clients omit these fields when writing a revised book.
        let knownBalanceSettings = baseline.accounts.reduce(into: [UUID: Bool]()) { settings, account in
            settings[account.id] = account.countsTowardFreeBalanceOverride
        }
        let knownArchiveStatuses = baseline.accounts.reduce(into: [UUID: Bool]()) { statuses, account in
            statuses[account.id] = account.archiveStatus
        }
        let knownPlanDeletions = baseline.plans.reduce(into: [UUID: [Date]]()) { deletions, plan in
            deletions[plan.id] = plan.deletedDates
        }
        // A deletion made on any device wins over stale copies and concurrent edits of that entry.
        let entryDeletions = Set(baseline.deletedEntryIDs ?? [])
            .union(local.deletedEntryIDs ?? [])
            .union(remote.deletedEntryIDs ?? [])
        let baseline = baseline.normalizingForSync(entryDeletions: entryDeletions)
        let local = local.retainingAccountSettings(balance: knownBalanceSettings, archive: knownArchiveStatuses)
            .retainingPlanDeletions(knownPlanDeletions)
            .normalizingForSync(entryDeletions: entryDeletions)
        let remote = remote.retainingAccountSettings(balance: knownBalanceSettings, archive: knownArchiveStatuses)
            .retainingPlanDeletions(knownPlanDeletions)
            .normalizingForSync(entryDeletions: entryDeletions)

        // A single-sided edit cannot introduce a cross-device inconsistency.
        if local == remote || remote == baseline { return local }
        if local == baseline { return remote }

        var merged = baseline
        merged.accounts = try mergeRecords(baseline.accounts, local.accounts, remote.accounts,
                                           section: "Счета", key: \.id, resolve: mergeAccount,
                                           preserveSecondaryInsertions: true)
        merged.categories = try mergeRecords(baseline.categories, local.categories, remote.categories,
                                             section: "Категории", key: \.id)
        merged.plans = try mergeRecords(baseline.plans, local.plans, remote.plans,
                                        section: "План-факт", key: \.id, resolve: mergePlan)
        let removedPlans = Set(baseline.plans.map(\.id)).subtracting(merged.plans.map(\.id))
        do {
            merged.entries = try mergeRecords(
                baseline.entriesWithoutPlanLinks(to: removedPlans),
                local.entriesWithoutPlanLinks(to: removedPlans),
                remote.entriesWithoutPlanLinks(to: removedPlans),
                section: "Операции", key: LedgerEntrySyncKey.init, resolve: mergeEntry
            )
        } catch LedgerSyncConflict.overlappingChange {
            // An offline device can accrue interest on stale balances before seeing new postings.
            // Only a fully reproducible, already covered accrual may yield to the other book.
            if local.onlyAccruedInterest(since: baseline, coveredBy: remote) { return remote }
            if remote.onlyAccruedInterest(since: baseline, coveredBy: local) { return local }
            throw LedgerSyncConflict.overlappingChange(section: "Операции")
        }
        merged.goals = try mergeRecords(baseline.goals, local.goals, remote.goals,
                                        section: "Цели", key: \.id)
        merged.debts = try mergeRecords(baseline.debts, local.debts, remote.debts,
                                        section: "Долги", key: \.id)
        merged.allocations = try mergeRecords(baseline.allocations, local.allocations, remote.allocations,
                                              section: "Распределение доходов", key: \.id)
        merged.accountSidebarSettings = try mergeSidebarSettings(
            baseline.accountSidebarSettings, local.accountSidebarSettings, remote.accountSidebarSettings
        )
        try merged.validateCombinedChanges()
        try merged.validateMergedDebtPostings(local: local, remote: remote)
        return merged
    }
}

extension Ledger {
    /// Both devices produce the same identity when accruing interest for the same account and civil day.
    static func interestEntryID(accountID: UUID, date: Date, calendar: Calendar) -> UUID {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.era, .year, .month, .day], from: date)
        let value = "finances.interest:\(accountID.uuidString):\(day.era ?? 1):\(day.year ?? 0):\(day.month ?? 0):\(day.day ?? 0)"
        return deterministicEntryID(value)
    }

    /// Old versions could assign different IDs to the same interest entry.
    static func interestDeletionID(accountID: UUID, date: Date) -> UUID {
        let timestamp = date.timeIntervalSinceReferenceDate
        let bits = timestamp == 0 ? 0 : timestamp.bitPattern
        return deterministicEntryID("finances.interest-deletion:\(accountID.uuidString):\(bits)")
    }

    static func debtPrincipalEntryID(debtID: UUID, generation: Int) -> UUID {
        deterministicEntryID("finances.debt-principal:\(debtID.uuidString):\(generation)")
    }

    static func goalSavingsAccountID(goalID: UUID) -> UUID {
        deterministicEntryID("finances.goal-savings:\(goalID.uuidString)")
    }

    private static func deterministicEntryID(_ value: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        // RFC 9562 custom UUID version and variant.
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

private func mergeRecords<Row: Equatable, Key: Hashable>(
    _ base: [Row], _ local: [Row], _ remote: [Row], section: String, key: (Row) -> Key,
    resolve: ((Row?, Row?, Row?) -> Row?)? = nil, preserveSecondaryInsertions: Bool = false
) throws -> [Row] {
    func index(_ rows: [Row]) throws -> [Key: Row] {
        var result: [Key: Row] = [:]
        for row in rows {
            guard result.updateValue(row, forKey: key(row)) == nil else {
                throw LedgerSyncConflict.inconsistentBook(section: section)
            }
        }
        return result
    }

    let b = try index(base)
    let l = try index(local)
    let r = try index(remote)
    var values: [Key: Row] = [:]
    for id in Set(b.keys).union(l.keys).union(r.keys) {
        if l[id] == r[id] || r[id] == b[id] {
            values[id] = l[id]
        } else if l[id] == b[id] {
            values[id] = r[id]
        } else if let combined = resolve?(b[id], l[id], r[id]) {
            values[id] = combined
        } else {
            throw LedgerSyncConflict.overlappingChange(section: section)
        }
    }

    let baselineOrder = base.map(key).filter { values[$0] != nil }
    let localOrder = local.map(key).filter { b[$0] != nil && values[$0] != nil }
    let remoteOrder = remote.map(key).filter { b[$0] != nil && values[$0] != nil }
    let localMoved = localOrder != baselineOrder
    let remoteMoved = remoteOrder != baselineOrder
    guard !localMoved || !remoteMoved || localOrder == remoteOrder else {
        throw LedgerSyncConflict.overlappingChange(section: section)
    }
    let primary = localMoved && !remoteMoved ? local : remote
    let secondary = localMoved && !remoteMoved ? remote : local
    let ordered = primary.compactMap { values.removeValue(forKey: key($0)) }
    guard preserveSecondaryInsertions else {
        return ordered + secondary.compactMap { values.removeValue(forKey: key($0)) }
    }

    // Keep an inserted account ahead of its next surviving neighbor, even before its first sync.
    let primaryKeys = Set(ordered.map(key))
    var nextNeighbor: Key?
    var insertions: [Key?: [Row]] = [:]
    for row in secondary.reversed() {
        let id = key(row)
        if primaryKeys.contains(id) {
            nextNeighbor = id
        } else if let value = values.removeValue(forKey: id) {
            insertions[nextNeighbor, default: []].append(value)
        }
    }

    var result: [Row] = []
    for row in ordered {
        result.append(contentsOf: insertions[key(row), default: []].reversed())
        result.append(row)
    }
    result.append(contentsOf: insertions[nil, default: []].reversed())
    return result
}

private enum LedgerEntrySyncKey: Hashable {
    case recorded(UUID)
    case interest(UUID, Date)

    init(_ entry: Entry) {
        self = entry.kind == .interest ? .interest(entry.accountID, entry.date) : .recorded(entry.id)
    }
}

private func mergeEntry(_ base: Entry?, _ local: Entry?, _ remote: Entry?) -> Entry? {
    guard var local, var remote, local.kind == .interest, remote.kind == .interest else { return nil }
    local.id = remote.id
    guard local == remote else { return nil }
    if let base { remote.id = base.id }
    return remote
}

private func mergePlan(_ base: Plan?, _ local: Plan?, _ remote: Plan?) -> Plan? {
    guard var local, var remote else { return nil }
    let deletions = Set(local.deletedDates ?? []).union(remote.deletedDates ?? []).sorted()
    var baseline = base
    baseline?.deletedDates = nil
    local.deletedDates = nil
    remote.deletedDates = nil

    guard local == remote || local == baseline || remote == baseline else { return nil }
    var merged = remote == baseline ? local : remote
    merged.deletedDates = deletions.isEmpty ? nil : deletions
    return merged
}

private func mergeAccount(_ base: Account?, _ local: Account?, _ remote: Account?) -> Account? {
    guard var local, var remote else { return nil }
    let cursor = [local.interestProcessedThrough, remote.interestProcessedThrough].compactMap { $0 }.max()
    let baselineSetting = base?.countsTowardFreeBalanceOverride
    let localSetting = local.countsTowardFreeBalanceOverride
    let remoteSetting = remote.countsTowardFreeBalanceOverride
    guard localSetting == remoteSetting || localSetting == baselineSetting || remoteSetting == baselineSetting else {
        return nil
    }
    let setting = localSetting == baselineSetting ? remoteSetting : localSetting
    let baselineArchive = base?.archiveStatus
    let localArchive = local.archiveStatus
    let remoteArchive = remote.archiveStatus
    guard localArchive == remoteArchive || localArchive == baselineArchive || remoteArchive == baselineArchive else {
        return nil
    }
    let archive = localArchive == baselineArchive ? remoteArchive : localArchive

    var baseline = base
    baseline?.interestProcessedThrough = nil
    baseline?.countsTowardFreeBalanceOverride = nil
    baseline?.archiveStatus = nil
    local.interestProcessedThrough = nil
    remote.interestProcessedThrough = nil
    local.countsTowardFreeBalanceOverride = nil
    remote.countsTowardFreeBalanceOverride = nil
    local.archiveStatus = nil
    remote.archiveStatus = nil

    guard local == remote || local == baseline || remote == baseline else { return nil }
    var merged = remote == baseline ? local : remote
    merged.interestProcessedThrough = cursor
    merged.countsTowardFreeBalanceOverride = setting
    merged.archiveStatus = archive
    return merged
}

private func mergeSidebarSettings(
    _ base: AccountSidebarSettings?, _ local: AccountSidebarSettings?, _ remote: AccountSidebarSettings?
) throws -> AccountSidebarSettings? {
    let b = base ?? AccountSidebarSettings()
    let l = local ?? AccountSidebarSettings()
    let r = remote ?? AccountSidebarSettings()
    let hidden = l.hiddenAccountIDs.intersection(r.hiddenAccountIDs)
        .union(l.hiddenAccountIDs.subtracting(b.hiddenAccountIDs))
        .union(r.hiddenAccountIDs.subtracting(b.hiddenAccountIDs))
    let groups = try mergeRecords(b.groups, l.groups, r.groups, section: "Группы счетов", key: \.id)
    return hidden.isEmpty && groups.isEmpty ? nil : AccountSidebarSettings(hiddenAccountIDs: hidden, groups: groups)
}

private extension Ledger {
    func onlyAccruedInterest(since base: Ledger, coveredBy other: Ledger) -> Bool {
        let additions = entries.dropFirst(base.entries.count)
        guard entries.starts(with: base.entries), additions.allSatisfy({ $0.kind == .interest }),
              let through = additions.map(\.date).max(),
              other.entries.filter({ $0.kind != .interest }) != base.entries.filter({ $0.kind != .interest })
        else { return false }

        // One long catch-up groups new entries by account, daily launches group them by day.
        // Compare every field, ignoring just the ordering of the new, generated entries.
        var replay = base
        replay.accrueInterest(through: through)
        let generated = replay.entries.dropFirst(base.entries.count)
        guard Dictionary(grouping: additions, by: \.id) == Dictionary(grouping: generated, by: \.id) else {
            return false
        }
        replay.entries = entries
        guard replay == self else { return false }

        let postings = Dictionary(grouping: other.entries, by: \.id)
        for entry in additions {
            guard let matches = postings[entry.id], matches.count == 1, var posted = matches.first,
                  posted.amount > 0 else { return false }
            posted.amount = entry.amount
            guard posted == entry else { return false }
        }
        return true
    }

    func normalizingForSync(entryDeletions: Set<UUID>) -> Ledger {
        var ledger = retainingEntryDeletions(entryDeletions)
        // Align old and new representations before comparing changes to goals and accounts.
        ledger.materializeGoalAccounts()
        return ledger
    }

    func retainingEntryDeletions(_ deletions: Set<UUID>) -> Ledger {
        guard !deletions.isEmpty else { return self }
        var ledger = self
        ledger.deletedEntryIDs = deletions.sorted { $0.uuidString < $1.uuidString }
        ledger.entries.removeAll { entry in
            deletions.contains(entry.id)
                || entry.kind == .interest && deletions.contains(Self.interestDeletionID(accountID: entry.accountID, date: entry.date))
        }
        return ledger
    }

    func retainingPlanDeletions(_ knownDeletions: [UUID: [Date]]) -> Ledger {
        guard !knownDeletions.isEmpty else { return self }
        var ledger = self
        for index in ledger.plans.indices {
            guard let dates = knownDeletions[ledger.plans[index].id] else { continue }
            let deletions = Set(ledger.plans[index].deletedDates ?? []).union(dates)
            ledger.plans[index].deletedDates = deletions.isEmpty ? nil : deletions.sorted()
        }
        return ledger
    }

    func retainingAccountSettings(balance: [UUID: Bool], archive: [UUID: Bool]) -> Ledger {
        guard !balance.isEmpty || !archive.isEmpty else { return self }
        var ledger = self
        for index in ledger.accounts.indices {
            let id = ledger.accounts[index].id
            if ledger.accounts[index].countsTowardFreeBalanceOverride == nil {
                ledger.accounts[index].countsTowardFreeBalanceOverride = balance[id]
            }
            if ledger.accounts[index].archiveStatus == nil {
                ledger.accounts[index].archiveStatus = archive[id]
            }
        }
        return ledger
    }

    func validateCombinedChanges() throws {
        let accountIDs = Set(accounts.map(\.id))
        let categoryIDs = Set(categories.map(\.id))
        let planIDs = Set(plans.map(\.id))
        let debtDirections = Dictionary(uniqueKeysWithValues: debts.map { ($0.id, $0.direction) })
        let goalIDs = Set(goals.map(\.id))

        func contains(_ id: UUID?, in container: Set<UUID>) -> Bool {
            id.map(container.contains) ?? true
        }

        func allocationsAreValid(_ shares: [Allocation]) -> Bool {
            var total = Decimal.zero
            for share in shares {
                guard accountIDs.contains(share.accountID), let part = share.decimalPercent else { return false }
                total += part
            }
            return total <= 100
        }

        guard allocationsAreValid(allocations) else {
            throw LedgerSyncConflict.inconsistentBook(section: "Распределение доходов")
        }
        for plan in plans {
            guard accountIDs.contains(plan.accountID), contains(plan.categoryID, in: categoryIDs),
                  allocationsAreValid(plan.allocations) else {
                throw LedgerSyncConflict.inconsistentBook(section: "План-факт")
            }
        }
        for goal in goals {
            guard contains(goal.accountID, in: accountIDs), contains(goal.savingsAccountID, in: accountIDs) else {
                throw LedgerSyncConflict.inconsistentBook(section: "Цели")
            }
        }
        var repayments: [UUID: Int128] = [:]
        var interestIDs = Set<UUID>()
        for entry in entries {
            guard accountIDs.contains(entry.accountID), contains(entry.destinationID, in: accountIDs),
                  contains(entry.categoryID, in: categoryIDs), contains(entry.planID, in: planIDs),
                  allocationsAreValid(entry.allocations),
                  contains(entry.goalContribution?.goalID, in: goalIDs),
                  contains(entry.goalContribution?.accountID, in: accountIDs) else {
                throw LedgerSyncConflict.inconsistentBook(section: "Операции")
            }
            if let debtID = entry.debtID {
                guard let direction = debtDirections[debtID] else {
                    throw LedgerSyncConflict.inconsistentBook(section: "Долги")
                }
                if entry.kind == direction.repaymentKind {
                    repayments[debtID, default: 0] += Int128(entry.amount)
                }
            }
            if entry.kind == .interest, !interestIDs.insert(entry.id).inserted {
                // Deterministic identifiers protect against two different timestamps for the same civil day.
                throw LedgerSyncConflict.inconsistentBook(section: "Проценты на остаток")
            }
        }
        for debt in debts {
            guard contains(debt.accountID, in: accountIDs), repayments[debt.id, default: 0] <= Int128(debt.amount) else {
                throw LedgerSyncConflict.inconsistentBook(section: "Долги")
            }
        }
    }

    func validateMergedDebtPostings(local: Ledger, remote: Ledger) throws {
        let calendar = Calendar.current
        let debtsByID = Dictionary(uniqueKeysWithValues: debts.map { ($0.id, $0) })
        let sources = [local, remote].map { book in
            (book: book, debtsByID: Dictionary(uniqueKeysWithValues: book.debts.map { ($0.id, $0) }))
        }
        for entry in entries {
            guard let debtID = entry.debtID, let debt = debtsByID[debtID] else { continue }
            let principalDiffers = entry.kind == debt.direction.principalKind
                && (entry.amount != debt.amount || entry.date != debt.date)
            let repaymentBeforeLoan = entry.kind == debt.direction.repaymentKind
                && calendar.startOfDay(for: entry.date) < calendar.startOfDay(for: debt.date)
            if !principalDiffers, !repaymentBeforeLoan,
               sources.allSatisfy({ $0.debtsByID[debtID]?.direction == debt.direction }) { continue }

            // A merge must preserve the role and timing of linked postings. Previously recorded
            // mismatches can remain in older books.
            let existedBeforeMerge = sources.contains { source in
                guard let original = source.debtsByID[debtID], original.direction == debt.direction else { return false }
                if principalDiffers, original.amount != debt.amount || original.date != debt.date { return false }
                if repaymentBeforeLoan, !calendar.isDate(original.date, inSameDayAs: debt.date) { return false }
                return source.book.entries.contains(entry)
            }
            guard existedBeforeMerge else { throw LedgerSyncConflict.overlappingChange(section: "Долги") }
        }
    }
}
