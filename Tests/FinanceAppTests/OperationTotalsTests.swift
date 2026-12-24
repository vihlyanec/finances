@testable import FinanceApp
import FinanceCore
import Foundation
import Testing

@Test func journalTotalsCountEachDisplayedOperationOnce() {
    let main = UUID()
    let reserve = UUID()
    let entries = [
        Entry(kind: .expense, title: "Кофе", amount: 12_345, accountID: main),
        Entry(kind: .expense, title: "Такси", amount: 9_999, accountID: main),
        Entry(kind: .income, title: "Проект", amount: 120_000, accountID: main,
              allocations: [Allocation(accountID: reserve, percent: 30)]),
        Entry(kind: .interest, title: "Проценты", amount: 53, accountID: reserve),
        Entry(kind: .transfer, title: "В резерв", amount: 15_000, accountID: main, destinationID: reserve),
        Entry(kind: .transfer, title: "Из резерва", amount: 5_000, accountID: reserve, destinationID: main),
        Entry(kind: .adjustment, title: "Сверка", amount: -600, accountID: main),
        Entry(kind: .debtIn, title: "Заём", amount: 70_000, accountID: main),
        Entry(kind: .debtOut, title: "Погашение", amount: 25_000, accountID: main)
    ]
    let totals = OperationTotals(entries)
    #expect(totals.expense == 22_344)
    #expect(totals.income == 120_053)
    #expect(totals.transfers == 20_000)

    let filtered = OperationTotals(entries.filter { $0.title == "Кофе" })
    #expect(filtered.expense == 12_345)
    #expect(filtered.income == 0)
    #expect(filtered.transfers == 0)
}
