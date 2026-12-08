import FinanceCore
import Foundation
import Testing

@Test func accountOrderPersistsAndFollowsAccountsInTheSidebar() throws {
    let main = Account(name: "Основной")
    let hidden = Account(name: "Скрытый")
    let added = Account(name: "Новый")
    var ledger = Ledger()
    ledger.accounts = [main, hidden, added]
    let settings = AccountSidebarSettings(hiddenAccountIDs: [hidden.id])
    ledger.accountSidebarSettings = settings

    ledger.moveAccount(main.id, up: true)
    ledger.moveAccount(added.id, up: false)
    #expect(ledger.accounts == [main, hidden, added])

    ledger.moveAccount(added.id, up: true)
    ledger.moveAccount(added.id, up: true)
    ledger.moveAccount(hidden.id, up: true)
    #expect(ledger.accounts == [added, hidden, main])
    ledger.moveAccount(hidden.id, up: false)
    let restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    #expect(restored.accounts == [added, main, hidden])
    #expect(restored.accountSidebarSettings == settings)
    #expect(settings.visibleAccounts(in: restored.accounts) == [added, main])
}

@Test func accountSidebarSettingsDecodeLegacyLedgersAndPersistPreferences() throws {
    let main = Account(name: "Основной")
    let reserve = Account(name: "Резерв")
    var ledger = Ledger()
    ledger.accounts = [main, reserve]

    let legacyData = try JSONEncoder().encode(ledger)
    #expect(!String(decoding: legacyData, as: UTF8.self).contains("accountSidebarSettings"))
    let decodedLegacy = try JSONDecoder().decode(Ledger.self, from: legacyData)
    #expect(decodedLegacy.accountSidebarSettings == nil)
    #expect(AccountSidebarSettings().visibleAccounts(in: decodedLegacy.accounts) == [main, reserve])

    let group = SidebarAccountGroup(name: "Карты", accountIDs: [main.id, reserve.id])
    let settings = AccountSidebarSettings(hiddenAccountIDs: [reserve.id], groups: [group])
    ledger.accountSidebarSettings = settings
    let data = try JSONEncoder().encode(ledger)
    let restored = try JSONDecoder().decode(Ledger.self, from: data)
    #expect(restored.accountSidebarSettings == settings)
    #expect(restored.accounts == [main, reserve])
}

@Test func accountSidebarGroupsSumAllSelectedBalancesRegardlessOfIndividualVisibility() throws {
    let primary = Account(name: "Основная карта", openingBalance: 200_000)
    let secondary = Account(name: "Дополнительная карта", openingBalance: -80_000)
    let unrelated = Account(name: "Резерв", openingBalance: 900_000)
    var ledger = Ledger()
    ledger.accounts = [primary, secondary, unrelated]
    let day = Date()
    try ledger.add(Entry(kind: .expense, title: "Продукты", amount: 25_000, date: day, accountID: primary.id))
    try ledger.add(Entry(kind: .transfer, title: "Между картами", amount: 10_000, date: day,
                         accountID: primary.id, destinationID: secondary.id))

    let group = SidebarAccountGroup(name: "Карты", accountIDs: [primary.id, secondary.id])
    let settings = AccountSidebarSettings(hiddenAccountIDs: [primary.id], groups: [group])
    #expect(settings.visibleAccounts(in: ledger.accounts) == [secondary, unrelated])
    #expect(group.balance(in: ledger.balances(through: day)) == 95_000)
}

@Test func accountSidebarNormalizationRemovesStaleAccountsAndInvalidGroups() {
    let a = Account(name: "Основной")
    let b = Account(name: "Резерв")
    let removed = UUID()
    let cards = SidebarAccountGroup(name: "  Карты\n", accountIDs: [a.id, removed])
    let savings = SidebarAccountGroup(name: "Копилки", accountIDs: [b.id])
    let settings = AccountSidebarSettings(
        hiddenAccountIDs: [a.id, removed],
        groups: [
            cards,
            SidebarAccountGroup(name: "   ", accountIDs: [b.id]),
            SidebarAccountGroup(name: "Старые", accountIDs: [removed]),
            SidebarAccountGroup(id: cards.id, name: "Дубликат", accountIDs: [b.id]),
            savings
        ]
    )

    let normalized = settings.normalized(for: [a, b])
    #expect(normalized.hiddenAccountIDs == [a.id])
    #expect(normalized.groups == [SidebarAccountGroup(id: cards.id, name: "Карты", accountIDs: [a.id]), savings])
    #expect(normalized.normalized(for: [a, b]) == normalized)
}

@Test func accountSidebarGroupClampsOnlyTheFinalTotalWhenItExceedsMoneyRange() {
    let a = UUID()
    let b = UUID()
    let c = UUID()
    let group = SidebarAccountGroup(name: "Карты", accountIDs: [a, b, c])

    #expect(group.balance(in: [a: .max, b: .max, c: .min]) == .max - 1)
    #expect(group.balance(in: [a: .max, b: 42]) == .max)
    #expect(group.balance(in: [a: .min, b: -42]) == .min)
}
