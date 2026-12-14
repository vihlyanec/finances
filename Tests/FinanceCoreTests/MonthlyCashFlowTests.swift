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
    #expect(days[7].income == 40_000)
    #expect(days[7].expense == 5_000)
    #expect(days[7].balance == 15_000)
    #expect(!days[7].expensesReachedIncome)
    #expect(days[13].incomeTotal == 100_000)
    #expect(days[13].income == 60_000)
    #expect(days[13].balance == 75_000)
    #expect(days.last?.incomeTotal == 100_000)
    #expect(days.last?.expenseTotal == 25_000)
}

@Test func monthlyCashFlowShowsTheAmountMissingForANextMonthPayment() throws {
    let checking = Account(name: "Тестовый счёт", openingBalance: 1_100_000)
    let bills = Account(name: "Тестовый счёт для платежей")
    let reserve = Account(name: "Тестовый защищённый остаток", openingBalance: 1_300_000, isSpendable: false)
    var ledger = Ledger()
    ledger.accounts = [checking, bills, reserve]
    try ledger.add(Entry(kind: .income, title: "Тестовое поступление", amount: 200_000,
                         date: date(2026, 12, 8), accountID: checking.id))
    try ledger.add(Plan(kind: .income, title: "Тестовый доход перед оплатой", amount: 500_000,
                        date: date(2026, 12, 28), accountID: checking.id))
    try ledger.add(Plan(kind: .expense, title: "Тестовая крупная оплата", amount: 2_500_000,
                        date: date(2027, 1, 4), accountID: checking.id))
    try ledger.add(Plan(kind: .income, title: "Тестовый доход после оплаты", amount: 900_000,
                        date: date(2027, 1, 6), accountID: checking.id))
    try ledger.add(Plan(kind: .expense, title: "Тестовый отдельный платёж", amount: 100_000,
                        date: date(2027, 1, 7), accountID: bills.id))

    let days = ledger.monthlyCashFlow(for: date(2027, 1, 1), now: date(2026, 12, 9), calendar: flowCalendar)
    let first = try #require(days.first)
    let payment = try #require(days.first { $0.date == date(2027, 1, 4) })
    let recovery = try #require(days.first { $0.date == date(2027, 1, 6) })
    let localGap = try #require(days.first { $0.date == date(2027, 1, 7) })

    #expect(first.balance == 1_800_000)
    #expect(first.incomeTotal == 0)
    #expect(first.openingBalance == 1_800_000)
    #expect(first.fundsTotal == 1_800_000)
    #expect(first.outflowTotal == 0)
    #expect(payment.expense == 2_500_000)
    #expect(payment.fundsTotal == 1_800_000)
    #expect(payment.outflowTotal == 2_500_000)
    #expect(payment.balance == -700_000)
    #expect(payment.shortfall == 700_000)
    #expect(recovery.income == 900_000)
    #expect(recovery.fundsTotal == 2_700_000)
    #expect(recovery.outflowTotal == 2_500_000)
    #expect(recovery.balance == 200_000)
    #expect(recovery.shortfall == 0)
    #expect(localGap.balance == 100_000)
    #expect(localGap.shortfall == 0)
    #expect(localGap.accountShortfall == 100_000)
    #expect(days.allSatisfy { $0.fundsTotal - $0.outflowTotal == $0.balance })
}

@Test func monthlyCashFlowUsesOpeningCashAndPostedTransfersForPastDays() throws {
    let checking = Account(name: "Тестовый счёт", openingBalance: 3_000_000)
    let reserve = Account(name: "Тестовый резерв", isSpendable: false)
    var ledger = Ledger()
    ledger.accounts = [checking, reserve]
    try ledger.add(Entry(kind: .income, title: "Тестовый прошлый доход", amount: 500_000,
                         date: date(2026, 12, 31), accountID: checking.id))
    try ledger.add(Entry(kind: .expense, title: "Тестовая покупка", amount: 2_500_000,
                         date: date(2027, 1, 1), accountID: checking.id))
    try ledger.add(Entry(kind: .transfer, title: "Тестовый перевод", amount: 200_000,
                         date: date(2027, 1, 3), accountID: checking.id, destinationID: reserve.id))

    let days = ledger.monthlyCashFlow(for: date(2027, 1, 1), now: date(2027, 2, 1), calendar: flowCalendar)
    let purchase = try #require(days.first)
    let transfer = try #require(days.first { $0.date == date(2027, 1, 3) })
    #expect(purchase.expensesReachedIncome)
    #expect(purchase.balance == 1_000_000)
    #expect(purchase.shortfall == 0)
    #expect(purchase.accountShortfall == 0)
    #expect(purchase.fundsTotal == 3_500_000)
    #expect(purchase.outflowTotal == 2_500_000)
    #expect(transfer.income == 0)
    #expect(transfer.expense == 0)
    #expect(transfer.balance == 800_000)
    #expect(transfer.fundsTotal == 3_500_000)
    #expect(transfer.outflowTotal == 2_700_000)
    #expect(days.last?.balance == 800_000)
}

@Test func monthlyCashFlowCurvesShowEachMovementInTheAvailablePool() throws {
    let main = Account(name: "Основной", openingBalance: 100_000)
    let payments = Account(name: "Второй счёт", isSpendable: false, countsTowardFreeBalanceOverride: true)
    let reserve = Account(name: "Резерв", openingBalance: 100_000, isSpendable: false)
    var ledger = Ledger()
    ledger.accounts = [main, payments, reserve]
    try ledger.add(Entry(kind: .income, title: "Доход с распределением", amount: 20_000, date: date(2027, 1, 1),
                         accountID: main.id, allocations: [Allocation(accountID: reserve.id, percent: 50)]))
    try ledger.add(Entry(kind: .expense, title: "Оплата", amount: 25_000, date: date(2027, 1, 1), accountID: main.id))
    try ledger.add(Entry(kind: .transfer, title: "Между доступными счетами", amount: 5_000, date: date(2027, 1, 1),
                         accountID: main.id, destinationID: payments.id))
    try ledger.add(Entry(kind: .transfer, title: "Пополнение резерва", amount: 20_000, date: date(2027, 1, 2),
                         accountID: main.id, destinationID: reserve.id))
    try ledger.add(Entry(kind: .transfer, title: "Из резерва", amount: 5_000, date: date(2027, 1, 3),
                         accountID: reserve.id, destinationID: main.id))
    try ledger.add(Entry(kind: .expense, title: "Перерасход из резерва", amount: 200_000, date: date(2027, 1, 4),
                         accountID: reserve.id))
    ledger.debts = [Debt(name: "Платёж по долгу", direction: .iOwe, amount: 30_000, date: date(2026, 12, 25),
                         dueDate: date(2027, 1, 5), accountID: main.id)]

    let days = ledger.monthlyCashFlow(for: date(2027, 1, 1), now: date(2027, 1, 1), calendar: flowCalendar)
    #expect(days[0].openingBalance == 100_000)
    #expect(days[0].fundsTotal == 110_000)
    #expect(days[0].outflowTotal == 25_000)
    #expect(days[0].incomeTotal == 20_000)
    #expect(days[1].fundsTotal == 110_000)
    #expect(days[1].outflowTotal == 45_000)
    #expect(days[2].fundsTotal == 115_000)
    #expect(days[2].outflowTotal == 45_000)
    #expect(days[3].outflowTotal == 120_000)
    #expect(days[3].shortfall == 5_000)
    #expect(days[4].outflowTotal == 150_000)
    #expect(days[4].shortfall == 35_000)
    #expect(days.allSatisfy { $0.fundsTotal - $0.outflowTotal == $0.balance })
}

@Test func monthlyCashFlowCurvesIncludeAvailableInterestAndCanCarryAnExistingDeficit() {
    let main = Account(name: "Проценты", openingBalance: 365_000, annualRate: 10,
                       accruesDaily: true, interestStart: date(2027, 1, 1))
    let deficit = Account(name: "Дефицит", openingBalance: -366_000, isSpendable: false)
    let reserve = Account(name: "Резерв", openingBalance: 365_000, isSpendable: false,
                          annualRate: 10, accruesDaily: true, interestStart: date(2027, 1, 1))
    var ledger = Ledger()
    ledger.accounts = [main, deficit, reserve]

    let days = ledger.monthlyCashFlow(for: date(2027, 1, 1), now: date(2027, 1, 2), calendar: flowCalendar)
    #expect(days[0].openingBalance == -1_000)
    #expect(days[0].fundsTotal == -1_000)
    #expect(days[1].fundsTotal == -900)
    #expect(days[2].fundsTotal == -800)
    #expect(days.allSatisfy { $0.outflowTotal == 0 && $0.fundsTotal == $0.balance })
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
