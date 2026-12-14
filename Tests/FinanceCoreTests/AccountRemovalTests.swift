import FinanceCore
import Foundation
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Test func deletingAnUnusedAccountRemovesItsOpeningBalanceAndSidebarMembership() throws {
    let active = Account(name: "Тестовый основной счёт", openingBalance: 30_000)
    let mistaken = Account(name: "Тестовый лишний счёт", openingBalance: 1_000)
    var ledger = Ledger()
    ledger.accounts = [active, mistaken]
    ledger.accountSidebarSettings = AccountSidebarSettings(
        hiddenAccountIDs: [mistaken.id], groups: [SidebarAccountGroup(name: "Счета", accountIDs: [active.id, mistaken.id])]
    )

    #expect(try ledger.accountRemoval(for: mistaken.id, on: now) == .delete)
    try ledger.removeAccount(mistaken.id, as: .delete, on: now)

    #expect(ledger.accounts == [active])
    #expect(ledger.balances(through: now) == [active.id: 30_000])
    #expect(ledger.accountSidebarSettings?.hiddenAccountIDs.isEmpty == true)
    #expect(ledger.accountSidebarSettings?.groups.first?.accountIDs == [active.id])
}

@Test func archivingAUsedAccountRetainsHistoryBalancesAndAccountOrdering() throws {
    let first = Account(name: "Тестовый основной счёт")
    let savings = Account(name: "Тестовый накопительный счёт", openingBalance: 1_000)
    let last = Account(name: "Тестовый другой счёт")
    var ledger = Ledger()
    ledger.accounts = [first, savings, last]
    var transfer = Entry(kind: .transfer, title: "Тестовый перевод", amount: 1_000, date: now,
                         accountID: savings.id, destinationID: last.id)
    try ledger.add(transfer)

    #expect(try ledger.accountRemoval(for: savings.id, on: now) == .archive)
    #expect(throws: AccountRemovalError.changed) { try ledger.removeAccount(savings.id, as: .delete, on: now) }
    try ledger.removeAccount(savings.id, as: .archive, on: now)
    ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))

    #expect(ledger.accounts[1].isArchived)
    #expect(ledger.entries == [transfer])
    #expect(ledger.activeAccounts.map(\.id) == [first.id, last.id])
    #expect(ledger.selectableAccounts(including: savings.id).map(\.id) == [first.id, savings.id, last.id])
    ledger.moveAccount(first.id, up: false)
    #expect(ledger.activeAccounts.map(\.id) == [last.id, first.id])
    #expect(ledger.accounts[1].id == savings.id)

    let newEntry = Entry(kind: .income, title: "Тестовый доход", amount: 500, date: now, accountID: savings.id)
    #expect(throws: AccountRemovalError.archived) { try ledger.add(newEntry) }
    transfer.amount = 500
    try ledger.add(transfer)
    #expect(ledger.balance(for: savings.id, through: now) == 500)
    #expect(ledger.balance(for: last.id, through: now) == 500)
    #expect(ledger.forecast(now: now, days: 1).startingBalance == 1_000)
    try ledger.restoreAccount(savings.id)
    #expect(ledger.activeAccounts.map(\.id) == [last.id, savings.id, first.id])
}

@Test func accountRemovalProtectsOutstandingBalancesPlansAndDistributions() throws {
    let account = Account(name: "Тестовый счёт")
    var ledger = Ledger()
    ledger.accounts = [account]
    let plan = Plan(kind: .expense, title: "Тестовый платёж", amount: 100, date: now, accountID: account.id)
    try ledger.add(plan)
    #expect(throws: AccountRemovalError.plannedOperations) { try ledger.accountRemoval(for: account.id, on: now) }

    ledger.plans = []
    ledger.allocations = [Allocation(accountID: account.id, percent: 5)]
    #expect(throws: AccountRemovalError.incomeDistribution) { try ledger.accountRemoval(for: account.id, on: now) }

    ledger.allocations = []
    let entry = Entry(kind: .income, title: "Тестовый доход", amount: 100, date: now, accountID: account.id)
    try ledger.add(entry)
    #expect(throws: AccountRemovalError.balance) { try ledger.removeAccount(account.id, as: .archive, on: now) }
    #expect(ledger.activeAccounts == [account])
    #expect(ledger.entries == [entry])
}

@Test func archiveStatusMergesWithAnAccountRenameAndOlderClientEdits() throws {
    let first = Account(name: "Тестовый основной счёт", openingBalance: 100)
    let old = Account(name: "Тестовый старый счёт", openingBalance: 1_000)
    var baseline = Ledger()
    baseline.accounts = [first, old]
    try baseline.add(Entry(kind: .expense, title: "Тестовый расход", amount: 1_000, date: now, accountID: old.id))
    var local = baseline
    try local.removeAccount(old.id, as: .archive, on: now)
    var remote = baseline
    remote.accounts[1].name = "Тестовый закрытый счёт"

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.accounts[1].isArchived)
    #expect(merged.accounts[1].name == remote.accounts[1].name)
    #expect(merged.entries == baseline.entries)

    // An older device omits the archive setting while recording an independent operation.
    try remote.add(Entry(kind: .expense, title: "Тестовый платёж", amount: 50, date: now, accountID: first.id))
    let retained = try Ledger.reconcilingSync(local: merged, remote: remote, baseline: merged)
    #expect(retained.accounts[1].isArchived)
    #expect(retained.entries == remote.entries)
}
