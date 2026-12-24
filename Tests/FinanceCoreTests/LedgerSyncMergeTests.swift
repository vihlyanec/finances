import FinanceCore
import Foundation
import Testing

private let syncCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private let syncDate = Date(timeIntervalSince1970: 1_767_268_800)

@Test func freshInstallDownloadsCloudBookWithoutUploadingStarterAccounts() throws {
    let starter = Ledger.starter(now: syncDate)
    var existing = Ledger.starter(now: syncDate)
    let account = try #require(existing.accounts.first)
    try existing.add(Entry(kind: .income, title: "Зарплата", amount: 25_000, date: syncDate, accountID: account.id))

    #expect(try Ledger.preparingSync(local: starter, hasLocalData: false, remote: nil, baseline: nil) == nil)
    #expect(try Ledger.preparingSync(local: starter, hasLocalData: false, remote: existing, baseline: nil) == existing)
    #expect(try Ledger.preparingSync(local: existing, hasLocalData: true, remote: nil, baseline: nil) == existing)
    #expect(throws: LedgerSyncConflict.independentBooks) {
        try Ledger.preparingSync(local: starter, hasLocalData: true, remote: existing, baseline: nil)
    }
    #expect(throws: LedgerSyncConflict.missingCloudBook) {
        try Ledger.preparingSync(local: existing, hasLocalData: true, remote: nil, baseline: existing)
    }
}

@Test func syncMergesIndependentEntriesAndSidebarVisibility() throws {
    var base = Ledger.starter(now: syncDate)
    let main = base.accounts[0].id
    let reserve = base.accounts[2].id
    let group = SidebarAccountGroup(name: "Карты", accountIDs: [main, reserve])
    base.accountSidebarSettings = AccountSidebarSettings(hiddenAccountIDs: [main], groups: [group])

    let localIncome = Entry(kind: .income, title: "Выплата", amount: 35_000, date: syncDate, accountID: main)
    let remoteExpense = Entry(kind: .expense, title: "Интернет", amount: 9_000, date: syncDate, accountID: main)
    var local = base
    try local.add(localIncome)
    local.accountSidebarSettings?.hiddenAccountIDs.insert(reserve)
    var remote = base
    try remote.add(remoteExpense)
    remote.accountSidebarSettings?.hiddenAccountIDs.remove(main)
    remote.accountSidebarSettings?.groups[0].name = "Основные карты"

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    #expect(Set(merged.entries.map(\.id)) == [localIncome.id, remoteExpense.id])
    #expect(merged.balance(for: main, through: syncDate) == 26_000)
    #expect(merged.accountSidebarSettings?.hiddenAccountIDs == [reserve])
    #expect(merged.accountSidebarSettings?.groups.first?.name == "Основные карты")
}

@Test func syncingAMigratedGoalKeepsOfflineEditsAndMigratesItsBalanceOnce() throws {
    let checking = Account(name: "Счёт")
    let goal = Goal(name: "Поездка", target: 20_000, saved: 5_000)
    var baseline = Ledger()
    baseline.accounts = [checking]
    baseline.goals = [goal]

    var local = baseline
    local.materializeGoalAccounts()
    let savings = try #require(local.goals[0].savingsAccountID)
    let expense = Entry(kind: .expense, title: "Расход", amount: 1_000, date: syncDate, accountID: savings)
    try local.add(expense)

    var remote = baseline
    remote.goals[0].name = "Новая поездка"
    remote.goals[0].target = 25_000
    let income = Entry(kind: .income, title: "Доход", amount: 2_000, date: syncDate, accountID: checking.id)
    try remote.add(income)

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.accounts.filter { $0.id == savings }.map(\.openingBalance) == [5_000])
    #expect(merged.goals[0].name == "Новая поездка")
    #expect(merged.goals[0].target == 25_000)
    #expect(merged.goals[0].saved == 0)
    #expect(merged.goalProgress(merged.goals[0], through: syncDate, calendar: syncCalendar) == 4_000)
    #expect(Set(merged.entries.map(\.id)) == [expense.id, income.id])

    let repeated = try Ledger.reconcilingSync(local: merged, remote: remote, baseline: baseline)
    #expect(repeated == merged)
}

@Test func equivalentLegacyAndMigratedGoalsCanStartSyncWithoutABaseline() throws {
    var legacy = Ledger()
    legacy.goals = [Goal(name: "Поездка", target: 20_000, saved: 5_000)]
    var migrated = legacy
    migrated.materializeGoalAccounts()

    #expect(try Ledger.preparingSync(local: migrated, hasLocalData: true, remote: legacy, baseline: nil) == migrated)
    #expect(try Ledger.preparingSync(local: legacy, hasLocalData: true, remote: migrated, baseline: nil) == migrated)
    #expect(try Ledger.preparingSync(local: Ledger(), hasLocalData: false, remote: legacy, baseline: nil) == migrated)

    legacy.goals[0].target = 25_000
    #expect(throws: LedgerSyncConflict.independentBooks) {
        try Ledger.preparingSync(local: migrated, hasLocalData: true, remote: legacy, baseline: nil)
    }
}

@Test func goalMigrationDoesNotHideConflictingOfflineEdits() throws {
    var baseline = Ledger()
    baseline.goals = [Goal(name: "Поездка", target: 20_000, saved: 5_000)]
    var local = baseline
    local.materializeGoalAccounts()
    local.goals[0].target = 25_000
    var remote = baseline
    remote.goals[0].target = 30_000

    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Цели")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    }
}

@Test func syncPreservesAccountMovesAlongsideChangesOnAnotherDevice() throws {
    let base = Ledger.starter(now: syncDate)
    let main = base.accounts[0]
    let bills = base.accounts[1]
    let reserve = base.accounts[2]
    let preferred = Account(name: "Новый основной")
    let appended = Account(name: "Накопления")

    var local = base
    local.accounts.append(preferred)
    local.moveAccount(preferred.id, up: true)
    local.moveAccount(preferred.id, up: true)
    local.moveAccount(preferred.id, up: true)
    local.accounts.append(appended)

    let income = Entry(kind: .income, title: "Выплата", amount: 35_000, date: syncDate, accountID: main.id)
    var remote = base
    try remote.add(income)

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    #expect(merged.accounts == [preferred, main, bills, reserve, appended])
    #expect(merged.entries == [income])

    local.moveAccount(reserve.id, up: true)
    local.moveAccount(reserve.id, up: true)
    let moved = try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    #expect(moved.accounts == [preferred, reserve, main, bills, appended])
    #expect(moved.entries == [income])
}

@Test func syncPreservesPlanRemovalAndTheOtherDevicesOrder() throws {
    var base = Ledger.starter(now: syncDate)
    let main = base.accounts[0].id
    let one = Plan(kind: .income, title: "Раз", amount: 10_000, date: syncDate, accountID: main)
    let two = Plan(kind: .expense, title: "Два", amount: 20_000, date: syncDate, accountID: main)
    let three = Plan(kind: .expense, title: "Три", amount: 30_000, date: syncDate, accountID: main)
    let four = Plan(kind: .income, title: "Четыре", amount: 40_000, date: syncDate, accountID: main)
    base.plans = [one, two, three]
    var local = base
    local.plans.removeAll { $0.id == two.id }
    local.plans[0].title = "Уточнённая запись"
    var remote = base
    remote.plans = [three, two, one, four]

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    #expect(merged.plans.map(\.id) == [three.id, one.id, four.id])
    #expect(merged.plans[1].title == "Уточнённая запись")
}

@Test func syncKeepsFreeBalanceSettingAlongsideAccountRenameAndInterest() throws {
    let reserve = Account(name: "Резерв", openingBalance: 365_000, isSpendable: false,
                          annualRate: 10, accruesDaily: true, interestStart: syncDate)
    var base = Ledger()
    base.accounts = [reserve]
    var local = base
    local.accounts[0].countsTowardFreeBalanceOverride = true
    var remote = base
    remote.accounts[0].name = "Обязательные платежи"
    let next = syncCalendar.date(byAdding: .day, value: 1, to: syncDate)!
    remote.accrueInterest(through: next, calendar: syncCalendar)

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    #expect(merged.accounts[0].name == "Обязательные платежи")
    #expect(merged.accounts[0].countsTowardFreeBalance)
    #expect(!merged.accounts[0].isSpendable)
    #expect(merged.entries == remote.entries)
    var reloaded = merged
    reloaded.accrueInterest(through: next, calendar: syncCalendar)
    #expect(reloaded == merged)

    remote.accounts[0].countsTowardFreeBalanceOverride = false
    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Счета")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    }
}

@Test func syncingEditsFromOlderClientsPreservesTheLastFreeBalanceSetting() throws {
    var baseline = Ledger()
    let account = Account(name: "Обязательные платежи", isSpendable: false, countsTowardFreeBalanceOverride: true)
    baseline.accounts = [account]

    var legacyEdit = baseline
    legacyEdit.accounts[0].countsTowardFreeBalanceOverride = nil
    try legacyEdit.add(Entry(kind: .expense, title: "Платёж", amount: 5_000, date: syncDate, accountID: account.id))

    var expected = legacyEdit
    expected.accounts[0].countsTowardFreeBalanceOverride = true
    #expect(try Ledger.preparingSync(local: baseline, hasLocalData: true, remote: legacyEdit, baseline: baseline) == expected)
    #expect(try Ledger.preparingSync(local: Ledger(), hasLocalData: false, remote: legacyEdit, baseline: baseline) == expected)
    #expect(try Ledger.reconcilingSync(local: legacyEdit, remote: baseline, baseline: baseline) == expected)

    legacyEdit.accounts[0].countsTowardFreeBalanceOverride = false
    #expect(try Ledger.reconcilingSync(local: baseline, remote: legacyEdit, baseline: baseline) == legacyEdit)
}

@Test func syncRejectsDivergentEditsToOneOperation() throws {
    var base = Ledger.starter(now: syncDate)
    let entry = Entry(kind: .expense, title: "Такси", amount: 10_000, date: syncDate, accountID: base.accounts[0].id)
    try base.add(entry)
    var local = base
    var remote = base
    local.entries[0].amount = 12_000
    remote.entries[0].amount = 14_000

    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Операции")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    }
    #expect(local.entries[0].amount == 12_000)
    #expect(remote.entries[0].amount == 14_000)
}

@Test func deletingAnOperationWinsOverAnOfflineEditWithoutDroppingOtherChanges() throws {
    var baseline = Ledger()
    let account = Account(name: "Счёт", openingBalance: 20_000)
    baseline.accounts = [account]
    let expense = Entry(kind: .expense, title: "Расход", amount: 5_000, date: syncDate, accountID: account.id)
    try baseline.add(expense)

    var local = baseline
    try local.deleteEntry(expense.id)
    var remote = baseline
    remote.entries[0].amount = 6_000
    let income = Entry(kind: .income, title: "Доход", amount: 2_000, date: syncDate, accountID: account.id)
    try remote.add(income)

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.entries == [income])
    #expect(merged.balances(through: syncDate, calendar: syncCalendar)[account.id] == 22_000)
    #expect(try Ledger.reconcilingSync(local: remote, remote: local, baseline: baseline) == merged)
}

@Test func syncRemembersBothDeletionsWhenAnOlderClientOmitsTheMetadata() throws {
    var baseline = Ledger.starter(now: syncDate)
    let account = baseline.accounts[0].id
    let one = Entry(kind: .expense, title: "Первый", amount: 1_000, date: syncDate, accountID: account)
    let two = Entry(kind: .expense, title: "Второй", amount: 2_000, date: syncDate, accountID: account)
    try baseline.add(one)
    try baseline.add(two)

    var local = baseline
    try local.deleteEntry(one.id)
    var remote = baseline
    try remote.deleteEntry(two.id)
    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.entries.isEmpty)
    #expect(try Ledger.preparingSync(local: merged, hasLocalData: true, remote: baseline, baseline: nil) == merged)

    // The old application decodes and rewrites just the ordinary ledger fields.
    var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(merged)) as? [String: Any])
    fields.removeValue(forKey: "deletedEntryIDs")
    let legacy = try JSONDecoder().decode(Ledger.self, from: JSONSerialization.data(withJSONObject: fields))
    var stale = legacy
    try stale.add(one)
    try stale.add(two)
    #expect(try Ledger.reconcilingSync(local: legacy, remote: stale, baseline: merged) == merged)
}

@Test func aDeletedInterestEntryDoesNotReturnUnderALegacyRandomID() throws {
    var baseline = Ledger()
    let account = Account(name: "Резерв", openingBalance: 365_000, annualRate: 10,
                          accruesDaily: true, interestStart: syncDate)
    baseline.accounts = [account]
    let next = syncCalendar.date(byAdding: .day, value: 1, to: syncDate)!
    baseline.accrueInterest(through: next, calendar: syncCalendar)
    baseline.entries[0].id = UUID()
    var local = baseline
    try local.deleteEntry(baseline.entries[0].id, calendar: syncCalendar)
    var remote = baseline
    remote.entries[0].id = UUID()

    var merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    merged.accrueInterest(through: next, calendar: syncCalendar)
    #expect(merged.entries.isEmpty)
    #expect(merged.balances(through: next, calendar: syncCalendar)[account.id] == account.openingBalance)
}

@Test func syncRejectsConcurrentRepaymentsThatWouldExceedTheDebt() throws {
    var base = Ledger.starter(now: syncDate)
    let main = base.accounts[0].id
    let debt = Debt(name: "Долг", direction: .iOwe, amount: 10_000, date: syncDate, accountID: main)
    base.debts = [debt]
    let first = Entry(kind: .debtOut, title: "Погашение", amount: 8_000, date: syncDate, accountID: main, debtID: debt.id)
    let second = Entry(kind: .debtOut, title: "Погашение", amount: 7_000, date: syncDate, accountID: main, debtID: debt.id)
    var local = base
    try local.add(first)
    var remote = base
    try remote.add(second)

    #expect(throws: LedgerSyncConflict.inconsistentBook(section: "Долги")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    }
}

@Test func dailyInterestKeepsAStableIdentityAndDoesNotDoubleWhenSynced() throws {
    var base = Ledger()
    let account = Account(name: "Резерв", openingBalance: 365_000, annualRate: 10, accruesDaily: true, interestStart: syncDate)
    base.accounts = [account]
    let next = syncCalendar.date(byAdding: .day, value: 1, to: syncDate)!
    var local = base
    local.accrueInterest(through: next, calendar: syncCalendar)
    var remote = base
    remote.accrueInterest(through: next, calendar: syncCalendar)
    #expect(local.entries.map(\.id) == remote.entries.map(\.id))

    // Older versions generated a new random identifier on every device.
    remote.entries[0].id = UUID()
    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    #expect(merged.entries.count == 1)
    #expect(merged.balances(through: next, calendar: syncCalendar)[account.id] == 365_100)

    remote.entries[0].amount = 120
    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Операции")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: base)
    }
}

@Test func replacingStaleInterestRequiresAnExactReplayAndCompleteCoverage() throws {
    let calendar = Calendar.current
    let end = calendar.startOfDay(for: syncDate)
    let start = try #require(calendar.date(byAdding: .day, value: -2, to: end))
    let account = Account(name: "Резерв", openingBalance: 365_000, annualRate: 10,
                          accruesDaily: true, interestStart: start)
    var base = Ledger()
    base.accounts = [account]
    var stale = base
    stale.accrueInterest(through: end, calendar: calendar)
    var current = base
    try current.add(Entry(kind: .income, title: "Пополнение", amount: 365_000,
                          date: start, accountID: account.id))
    current.accrueInterest(through: end, calendar: calendar)
    #expect(stale.entries.count == 2)
    #expect(try Ledger.reconcilingSync(local: current, remote: stale, baseline: base) == current)
    #expect(try Ledger.reconcilingSync(local: stale, remote: current, baseline: base) == current)

    var manual = stale
    manual.entries[0].amount += 1
    var settings = stale
    settings.accountSidebarSettings = AccountSidebarSettings(hiddenAccountIDs: [account.id])
    var missingDay = current
    missingDay.entries.removeLast()
    var changedIdentity = current
    changedIdentity.entries[1].id = UUID()
    var noNewPostings = stale
    noNewPostings.entries[0].amount += 1
    for (left, right) in [(manual, current), (settings, current), (stale, missingDay),
                          (stale, changedIdentity), (stale, noNewPostings)] {
        #expect(throws: LedgerSyncConflict.overlappingChange(section: "Операции")) {
            try Ledger.reconcilingSync(local: left, remote: right, baseline: base)
        }
    }
}
