import FinanceCore
import Foundation
import Testing

private let operationCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 10_800)!
    return calendar
}()

private let operationNow = operationCalendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 21))!

@Test func quickIncomeSavesTheSplitAsOneEntry() throws {
    let main = Account(name: "Основной")
    let reserve = Account(name: "Резерв")
    let bills = Account(name: "Платежи")
    let category = Category(name: "Проекты", kind: .income, icon: "briefcase", color: "blue")
    var ledger = Ledger()
    ledger.accounts = [main, reserve, bills]
    ledger.categories = [category]
    let allocations = [Allocation(accountID: reserve.id, percent: 10), Allocation(accountID: bills.id, percent: 15)]
    let draft = QuickOperationDraft(
        kind: .income, date: operationCalendar.startOfDay(for: operationNow), title: "",
        amount: 120_000, accountID: main.id, categoryID: category.id, allocations: allocations,
        rememberAllocations: true
    )

    try draft.save(to: &ledger, now: operationNow, calendar: operationCalendar)

    let entry = try #require(ledger.entries.first)
    #expect(ledger.entries.count == 1)
    #expect(entry.date == operationNow)
    #expect(entry.title == category.name)
    #expect(entry.categoryID == category.id)
    #expect(ledger.allocations == allocations)
    #expect(ledger.balances(through: operationNow, calendar: operationCalendar) == [
        main.id: 90_000, reserve.id: 12_000, bills.id: 18_000
    ])
}

@Test func quickTransferRequiresDifferentAccountsAndKeepsTotalUnchanged() throws {
    let main = Account(name: "Основной", openingBalance: 120_000)
    let reserve = Account(name: "Резерв", openingBalance: 5_000)
    var ledger = Ledger()
    ledger.accounts = [main, reserve]
    let invalid = QuickOperationDraft(
        kind: .transfer, date: operationNow, title: "", amount: 20_000,
        accountID: main.id, destinationID: main.id
    )
    let original = ledger
    #expect(throws: (any Error).self) { try invalid.save(to: &ledger, now: operationNow, calendar: operationCalendar) }
    #expect(ledger == original)

    let transfer = QuickOperationDraft(
        kind: .transfer, date: operationNow, title: "", amount: 20_000,
        accountID: main.id, destinationID: reserve.id
    )
    try transfer.save(to: &ledger, now: operationNow, calendar: operationCalendar)

    #expect(ledger.entries.count == 1)
    #expect(ledger.entries.first?.destinationID == reserve.id)
    #expect(ledger.balances(through: operationNow, calendar: operationCalendar) == [main.id: 100_000, reserve.id: 25_000])
}

@Test(arguments: [EntryKind.debtIn, .debtOut])
func quickDebtSavesThePrincipalAndLinksItToTheDebt(kind: EntryKind) throws {
    let account = Account(name: "Основной", openingBalance: 90_000)
    var ledger = Ledger()
    ledger.accounts = [account]
    let due = operationCalendar.date(byAdding: .day, value: 10, to: operationNow)!
    let draft = QuickOperationDraft(
        kind: kind, date: operationNow, title: "Олег", amount: 50_000, accountID: account.id, dueDate: due
    )

    try draft.save(to: &ledger, now: operationNow, calendar: operationCalendar)

    let debt = try #require(ledger.debts.first)
    #expect(debt.direction.principalKind == kind)
    #expect(debt.dueDate == due)
    #expect(ledger.entries.count == 1)
    #expect(ledger.entries.first?.debtID == debt.id)
    let expected: Money = kind == .debtIn ? 140_000 : 40_000
    #expect(ledger.balances(through: operationNow, calendar: operationCalendar)[account.id] == expected)
}

@Test func aFailedQuickDebtDoesNotLeaveAnOrphan() {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let original = ledger
    let draft = QuickOperationDraft(
        kind: .debtOut, date: operationNow, title: "Олег", amount: Money.max, accountID: account.id
    )

    #expect(throws: LedgerError.amount) { try draft.save(to: &ledger, now: operationNow, calendar: operationCalendar) }
    #expect(ledger == original)
}

@Test func aFutureQuickExpenseIsSavedToThePlan() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let tomorrow = operationCalendar.date(byAdding: .day, value: 1, to: operationNow)!
    let draft = QuickOperationDraft(
        kind: .expense, date: tomorrow, title: "Продукты", amount: 85_000, accountID: account.id
    )

    try draft.save(to: &ledger, now: operationNow, calendar: operationCalendar)

    #expect(ledger.entries.isEmpty)
    #expect(ledger.plans.count == 1)
    #expect(ledger.plans.first?.date == tomorrow)
    #expect(ledger.plans.first?.amount == 85_000)
}
