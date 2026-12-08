import FinanceCore
import Foundation
import Testing

private let skipCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func skipDate(_ day: Int) -> Date {
    skipCalendar.date(from: DateComponents(year: 2026, month: 2, day: day))!
}

@Test func skippingAPartiallyPaidExpenseRemovesOnlyTheOutstandingAmount() throws {
    let account = Account(name: "Основной", openingBalance: 12_000)
    var ledger = Ledger()
    ledger.accounts = [account]
    let plan = Plan(kind: .expense, title: "Оплата", amount: 20_000, date: skipDate(7), accountID: account.id)
    let occurrence = PlanOccurrence(plan: plan, date: plan.date, calendar: skipCalendar)
    try ledger.add(plan, calendar: skipCalendar)
    try ledger.add(Entry(
        kind: .expense, title: "Аванс", amount: 3_000, date: skipDate(6), accountID: account.id,
        planID: plan.id, planOccurrenceDate: plan.date
    ), calendar: skipCalendar)

    let before = ledger.forecast(now: skipDate(8), days: 2, calendar: skipCalendar)
    #expect(before.firstShortfall == skipDate(8))
    #expect(before.days.first?.expense == 17_000)
    #expect(ledger.reminders(from: skipDate(7), through: skipDate(7), calendar: skipCalendar).first?.amount == 17_000)

    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)

    let after = ledger.forecast(now: skipDate(8), days: 2, calendar: skipCalendar)
    #expect(after.firstShortfall == nil)
    #expect(after.safeDaily == 4_500)
    #expect(after.startingBalance == 9_000)
    #expect(after.days.map(\.expense) == [0, 0])
    #expect(ledger.monthlyCashFlow(for: skipDate(1), now: skipDate(8), calendar: skipCalendar).last?.expenseTotal == 3_000)
    #expect(ledger.reminders(from: skipDate(7), through: skipDate(7), calendar: skipCalendar).isEmpty)
}

@Test func skippingOnePlannedIncomeKeepsSurroundingRepeatsAndCanBeRestored() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let plan = Plan(
        kind: .income, title: "Проект", amount: 12_000, date: skipDate(3), accountID: account.id,
        recurrence: .weekly
    )
    try ledger.add(plan, calendar: skipCalendar)
    let occurrence = PlanOccurrence(plan: plan, date: skipDate(10), calendar: skipCalendar)
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)

    let forecast = ledger.forecast(now: skipDate(3), days: 15, calendar: skipCalendar)
    #expect(forecast.days.filter { $0.income > 0 }.map(\.date) == [skipDate(3), skipDate(17)])
    #expect(forecast.endingBalance == 24_000)
    #expect(ledger.monthlyCashFlow(for: skipDate(1), now: skipDate(3), calendar: skipCalendar).last?.incomeTotal == 36_000)
    #expect(ledger.reminders(from: skipDate(3), through: skipDate(17), calendar: skipCalendar).map(\.date)
            == [skipDate(3), skipDate(17)])

    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: false, calendar: skipCalendar)

    #expect(ledger.forecast(now: skipDate(3), days: 15, calendar: skipCalendar).endingBalance == 36_000)
    #expect(ledger.reminders(from: skipDate(10), through: skipDate(10), calendar: skipCalendar).first?.amount == 12_000)
}

@Test func skippingTheLatestOverdueRepeatDoesNotReviveOlderHypotheticalExpenses() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let plan = Plan(
        kind: .expense, title: "Подписка", amount: 12_000, date: skipDate(1), accountID: account.id,
        recurrence: .weekly
    )
    try ledger.add(plan, calendar: skipCalendar)
    let occurrence = PlanOccurrence(plan: plan, date: skipDate(8), calendar: skipCalendar)
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)

    let forecast = ledger.forecast(now: skipDate(14), days: 2, calendar: skipCalendar)
    #expect(forecast.days.map(\.expense) == [0, 12_000])
    #expect(forecast.firstShortfall == skipDate(15))
}
