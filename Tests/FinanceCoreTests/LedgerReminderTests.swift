import FinanceCore
import Foundation
import Testing

private let reminderCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return calendar
}()

private func reminderDay(_ day: Int, hour: Int = 0) -> Date {
    reminderCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
}

@Test func planRemindersUseOnlyTheRemainingAmountForEachScheduledOccurrence() throws {
    let account = Account(name: "Основной")
    let income = Plan(kind: .income, title: "Проект", amount: 10_000, date: reminderDay(1),
                      accountID: account.id, recurrence: .weekly)
    let expense = Plan(kind: .expense, title: "Интернет", amount: 2_500, date: reminderDay(9),
                       accountID: account.id)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(income, calendar: reminderCalendar)
    try ledger.add(expense, calendar: reminderCalendar)
    try ledger.add(Entry(kind: .income, title: "Аванс", amount: 4_000, date: reminderDay(5),
                         accountID: account.id, planID: income.id, planOccurrenceDate: reminderDay(8)),
                   calendar: reminderCalendar)
    try ledger.add(Entry(kind: .expense, title: "Интернет", amount: 2_500, date: reminderDay(6),
                         accountID: account.id, planID: expense.id),
                   calendar: reminderCalendar)

    let reminders = ledger.reminders(from: reminderDay(7, hour: 18), through: reminderDay(15),
                                     calendar: reminderCalendar)
    #expect(reminders.map(\.kind) == [.income, .income])
    #expect(reminders.map(\.date) == [reminderDay(8), reminderDay(15)])
    #expect(reminders.map(\.amount) == [6_000, 10_000])
    #expect(Set(reminders.map(\.id)).count == 2)
    #expect(ledger.reminders(from: reminderDay(8), through: reminderDay(8, hour: 23),
                             calendar: reminderCalendar) == Array(reminders.prefix(1)))
}

@Test func repeatingHorizonLeavesOneTimePlanAndDebtDatesIntact() throws {
    let account = Account(name: "Основной")
    let daily = Plan(kind: .expense, title: "Ежедневный платёж", amount: 2_500, date: .distantPast,
                     accountID: account.id, recurrence: .daily)
    let oneTime = Plan(kind: .income, title: "Гонорар", amount: 15_000, date: reminderDay(17),
                       accountID: account.id)
    let debt = Debt(name: "Алексей", direction: .iOwe, amount: 7_000, dueDate: reminderDay(18))
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(daily, calendar: reminderCalendar)
    try ledger.add(oneTime, calendar: reminderCalendar)
    ledger.debts = [debt]

    let reminders = ledger.reminders(from: reminderDay(7), through: .distantFuture,
                                     repeatingThrough: reminderDay(8), calendar: reminderCalendar)
    #expect(reminders.map(\.date) == [reminderDay(7), reminderDay(8), reminderDay(17), reminderDay(18)])
    #expect(reminders.map(\.kind) == [.expense, .expense, .income, .debtOwed])
    #expect(ledger.reminders(from: reminderDay(17), through: reminderDay(7),
                             calendar: reminderCalendar).isEmpty)
    #expect(ledger.plans.count == 2)
    #expect(ledger.entries.isEmpty)
}

@Test func debtRemindersFollowRepaymentsAndExcludeDebtsWithoutADueDate() throws {
    let account = Account(name: "Основной")
    let receivable = Debt(name: "Алексей", direction: .owedToMe, amount: 8_000,
                          date: reminderDay(1), dueDate: reminderDay(8), accountID: account.id)
    let paid = Debt(name: "Мария", direction: .iOwe, amount: 5_000,
                    date: reminderDay(2), dueDate: reminderDay(9), accountID: account.id)
    let noDueDate = Debt(name: "Иван", direction: .iOwe, amount: 5_000, date: reminderDay(3))
    var ledger = Ledger()
    ledger.accounts = [account]
    ledger.debts = [receivable, paid, noDueDate]
    try ledger.add(Entry(kind: .debtOut, title: "Дал в долг", amount: 8_000, date: reminderDay(1),
                         accountID: account.id, debtID: receivable.id))
    try ledger.add(Entry(kind: .debtIn, title: "Частичный возврат", amount: 2_000, date: reminderDay(4),
                         accountID: account.id, debtID: receivable.id))
    try ledger.add(Entry(kind: .debtOut, title: "Вернул долг", amount: 5_000, date: reminderDay(5),
                         accountID: account.id, debtID: paid.id))

    let reminders = ledger.reminders(from: reminderDay(6), through: reminderDay(10), calendar: reminderCalendar)
    #expect(reminders.map(\.kind) == [.debtReceivable])
    #expect(reminders.map(\.title) == [receivable.name])
    #expect(reminders.map(\.amount) == [6_000])
}

@Test func changingASeriesDateDropsHistoricalOccurrencesFromReminders() throws {
    let account = Account(name: "Основной")
    var plan = Plan(kind: .income, title: "Проект", amount: 10_000, date: reminderDay(7), accountID: account.id)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(plan, calendar: reminderCalendar)
    try ledger.add(Entry(kind: .income, title: "Аванс", amount: 4_000, date: reminderDay(5),
                         accountID: account.id, planID: plan.id), calendar: reminderCalendar)
    let old = try #require(ledger.reminders(from: reminderDay(7), through: reminderDay(10),
                                           calendar: reminderCalendar).first)

    plan.date = reminderDay(10)
    plan.recurrence = .weekly
    try ledger.add(plan, calendar: reminderCalendar)
    let reminders = ledger.reminders(from: reminderDay(7), through: reminderDay(10), calendar: reminderCalendar)
    #expect(reminders.map(\.date) == [reminderDay(10)])
    #expect(reminders.map(\.amount) == [10_000])
    #expect(reminders.first?.id != old.id)
    #expect(ledger.plannedOccurrences(from: reminderDay(7), through: reminderDay(7),
                                      calendar: reminderCalendar).first?.isScheduled == false)
}
