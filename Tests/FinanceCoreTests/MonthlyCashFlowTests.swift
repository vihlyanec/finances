import FinanceCore
import Foundation
import Testing

private let flowCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    flowCalendar.date(from: DateComponents(year: year, month: month, day: day))!
}

@Test func monthlyCashFlowUsesEachDateAndCountsPartialPaymentsOnce() throws {
    let checking = Account(name: "Основной")
    let reserve = Account(name: "Резерв")
    var ledger = Ledger()
    ledger.accounts = [checking, reserve]
    let plan = Plan(
        kind: .income, title: "Проект", amount: 100_000, date: date(2026, 2, 14), accountID: checking.id
    )
    try ledger.add(plan)
    try ledger.add(Entry(
        kind: .income, title: "Аванс", amount: 40_000, date: date(2026, 2, 8),
        accountID: checking.id, planID: plan.id
    ))
    try ledger.add(Entry(
        kind: .transfer, title: "Между счетами", amount: 5_000, date: date(2026, 2, 6),
        accountID: checking.id, destinationID: reserve.id
    ))
    try ledger.add(Entry(
        kind: .expense, title: "Покупка", amount: 20_000, date: date(2026, 2, 5), accountID: checking.id
    ))
    try ledger.add(Plan(
        kind: .expense, title: "Платёж сегодня", amount: 5_000, date: date(2026, 2, 8), accountID: checking.id
    ))

    let days = ledger.monthlyCashFlow(for: date(2026, 2, 22), now: date(2026, 2, 8), calendar: flowCalendar)
    #expect(days.count == 28)
    #expect(days.first?.date == date(2026, 2, 1))
    #expect(days.last?.end == date(2026, 3, 1))
    #expect(days.first?.incomeTotal == 0)
    #expect(days[5].expenseTotal == 20_000)
    #expect(days[5].expensesReachedIncome)
    #expect(days[7].incomeTotal == 40_000)
    #expect(days[7].expenseTotal == 25_000)
    #expect(!days[7].expensesReachedIncome)
    #expect(days[13].incomeTotal == 100_000)
    #expect(days.last?.incomeTotal == 100_000)
    #expect(days.last?.expenseTotal == 25_000)
}

@Test func monthlyCashFlowUsesRecordedEntriesForAPastLeapMonth() throws {
    let checking = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [checking]
    try ledger.add(Plan(
        kind: .expense, title: "Невыполненный план", amount: 200_000, date: date(2024, 2, 25), accountID: checking.id
    ))
    try ledger.add(Entry(
        kind: .expense, title: "Покупка", amount: 35_000, date: date(2024, 2, 29), accountID: checking.id
    ))
    try ledger.add(Entry(
        kind: .income, title: "В следующем месяце", amount: 40_000, date: date(2024, 3, 1), accountID: checking.id
    ))

    let days = ledger.monthlyCashFlow(for: date(2024, 2, 8), now: date(2024, 3, 2), calendar: flowCalendar)
    #expect(days.count == 29)
    #expect(days.last?.date == date(2024, 2, 29))
    #expect(days.last?.expenseTotal == 35_000)
    #expect(days.last?.incomeTotal == 0)
}

@Test func monthlyCashFlowFinishesTheSelectedMonthBeyondForecastPresets() throws {
    let checking = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [checking]
    try ledger.add(Plan(
        kind: .income, title: "Последний день", amount: 70_000, date: date(2026, 7, 31), accountID: checking.id
    ))

    let days = ledger.monthlyCashFlow(for: date(2026, 7, 1), now: date(2026, 1, 1), calendar: flowCalendar)
    #expect(days.count == 31)
    #expect(days[29].incomeTotal == 0)
    #expect(days.last?.date == date(2026, 7, 31))
    #expect(days.last?.incomeTotal == 70_000)
}

@Test func monthlyCashFlowUsesLocalDayBoundariesWhenMidnightIsSkipped() throws {
    var calendar = flowCalendar
    calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    let transition = calendar.date(from: DateComponents(year: 2018, month: 11, day: 4, hour: 12))!
    let later = calendar.date(from: DateComponents(year: 2018, month: 11, day: 30, hour: 12))!
    let checking = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [checking]
    try ledger.add(Plan(
        kind: .income, title: "Конец месяца", amount: 70_000, date: later, accountID: checking.id
    ))

    let days = ledger.monthlyCashFlow(for: transition, now: transition, calendar: calendar)
    #expect(days.count == 30)
    #expect(days.allSatisfy { $0.date == calendar.startOfDay(for: $0.date) })
    #expect(days.last?.date == calendar.startOfDay(for: later))
    #expect(days.last?.incomeTotal == 70_000)
}
