import FinanceCore
import Foundation
import Testing

private let recurrenceCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, calendar: Calendar = recurrenceCalendar) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
}

@Test func monthlyAndYearlySchedulesReturnToTheirOriginalAnchor() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let monthly = Plan(kind: .expense, title: "Аренда", amount: 10_000, date: date(2026, 1, 31),
                       accountID: account.id, recurrence: .monthly)
    let yearly = Plan(kind: .expense, title: "Членство", amount: 20_000, date: date(2024, 2, 29),
                      accountID: account.id, recurrence: .yearly)
    try ledger.add(monthly)
    try ledger.add(yearly)

    let spring = ledger.plannedOccurrences(from: date(2026, 1, 31), through: date(2026, 4, 30), calendar: recurrenceCalendar)
    #expect(spring.filter { $0.plan.id == monthly.id }.map(\.date) ==
            [date(2026, 1, 31), date(2026, 2, 28), date(2026, 3, 31), date(2026, 4, 30)])
    let leap = ledger.plannedOccurrences(from: date(2028, 2, 27), through: date(2028, 2, 29), calendar: recurrenceCalendar)
    #expect(leap.filter { $0.plan.id == yearly.id }.map(\.date) == [date(2028, 2, 29)])
    #expect(leap.filter { $0.plan.id == monthly.id }.map(\.date) == [date(2028, 2, 29)])
    #expect(ledger.plans.count == 2)
    #expect(ledger.entries.isEmpty)
}

@Test func ancientDailySeriesOnlyExpandsTheRequestedWindowAndOnePastPayment() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(Plan(kind: .expense, title: "Дневной платёж", amount: 500, date: date(1900, 1, 1),
                        accountID: account.id, recurrence: .daily))

    let today = date(2026, 12, 7)
    let occurrences = ledger.plannedOccurrences(from: today, through: date(2026, 12, 9), calendar: recurrenceCalendar)
    #expect(occurrences.map(\.date) == [today, date(2026, 12, 8), date(2026, 12, 9)])
    #expect(Set(occurrences.map(\.id)).count == 3)
    let overview = ledger.forecast(now: today, days: 3, calendar: recurrenceCalendar)
    #expect(overview.days.map(\.expense) == [1_000, 500, 500])
    #expect(ledger.entries.isEmpty)
    #expect(ledger.plans.count == 1)
}

@Test func partialAndEarlyActualsOnlySettleTheirOwnRepeat() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let rule = Plan(kind: .income, title: "Проект", amount: 10_000, date: date(2026, 12, 7),
                    accountID: account.id, recurrence: .weekly)
    try ledger.add(rule)

    let actual = Entry(kind: .income, title: "Проект", amount: 4_000, date: date(2026, 12, 8),
                       accountID: account.id, planID: rule.id, planOccurrenceDate: date(2026, 12, 14))
    try ledger.add(actual, calendar: recurrenceCalendar)
    let occurrences = ledger.plannedOccurrences(from: date(2026, 12, 7), through: date(2026, 12, 21), calendar: recurrenceCalendar)
    #expect(occurrences.count == 3)
    let indexed = ledger.actualsByOccurrence(through: date(2026, 12, 8), calendar: recurrenceCalendar)
    #expect(occurrences.map { indexed[$0.id, default: 0] } == [0, 4_000, 0])
    #expect(ledger.actual(for: occurrences[1], through: date(2026, 12, 8), calendar: recurrenceCalendar) == 4_000)

    let forecast = ledger.forecast(now: date(2026, 12, 8), days: 14, calendar: recurrenceCalendar)
    #expect(forecast.startingBalance == 4_000)
    #expect(forecast.days[6].income == 6_000)
    #expect(forecast.days[13].income == 10_000)
    let monthly = ledger.monthlyCashFlow(for: date(2026, 12, 1), now: date(2026, 12, 8), calendar: recurrenceCalendar)
    #expect(monthly.last?.incomeTotal == 30_000)

    var invalid = actual
    invalid.planOccurrenceDate = date(2026, 12, 15)
    #expect(throws: LedgerError.planOccurrence) { try ledger.add(invalid, calendar: recurrenceCalendar) }
}

@Test func pendingPlanOccurrencesHideCompletedAndSkippedRepeats() throws {
    let account = Account(name: "Тестовый счёт")
    var ledger = Ledger()
    ledger.accounts = [account]
    let rule = Plan(kind: .expense, title: "Плановый платёж", amount: 10_000, date: date(2026, 12, 7),
                    accountID: account.id, recurrence: .weekly)
    try ledger.add(rule)
    let completed = date(2026, 12, 7)
    let partial = date(2026, 12, 14)
    let recordedInAdvance = date(2026, 12, 21)
    let unpaid = date(2026, 12, 28)
    var payment = Entry(kind: .expense, title: "Платёж", amount: 10_000, date: completed,
                        accountID: account.id, planID: rule.id, planOccurrenceDate: completed)
    let installment = Entry(kind: .expense, title: "Частичный платёж", amount: 4_000, date: completed,
                            accountID: account.id, planID: rule.id, planOccurrenceDate: partial)
    let advance = Entry(kind: .expense, title: "Записанный платёж", amount: 12_000, date: recordedInAdvance,
                        accountID: account.id, planID: rule.id, planOccurrenceDate: recordedInAdvance)
    try ledger.add(payment, calendar: recurrenceCalendar)
    try ledger.add(installment, calendar: recurrenceCalendar)
    try ledger.add(advance, calendar: recurrenceCalendar)

    func pendingDates(_ ledger: Ledger) -> [Date] {
        let december = ledger.plannedOccurrences(
            from: date(2026, 12, 1), through: date(2026, 12, 31), calendar: recurrenceCalendar
        )
        return ledger.pendingPlanOccurrences(december, calendar: recurrenceCalendar).map(\.date)
    }

    #expect(pendingDates(ledger) == [partial, unpaid])
    let occurrence = PlanOccurrence(plan: rule, date: partial, calendar: recurrenceCalendar)
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: recurrenceCalendar)
    #expect(pendingDates(ledger) == [unpaid])
    #expect(ledger.entries == [payment, installment, advance])

    let skipped = ledger.skippedPlanOccurrences(calendar: recurrenceCalendar)
    #expect(skipped.map(\.id) == [occurrence.id])
    let restorable = try #require(skipped.first)
    try ledger.setPlanOccurrenceSkipped(restorable, skipped: false, calendar: recurrenceCalendar)
    #expect(pendingDates(ledger) == [partial, unpaid])

    payment.amount = 9_000
    try ledger.add(payment, calendar: recurrenceCalendar)
    #expect(pendingDates(ledger) == [completed, partial, unpaid])
}

@Test func editingTheRuleRetainsItsHistoricalActualDate() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    var plan = Plan(kind: .expense, title: "Обязательный платёж", amount: 10_000, date: date(2026, 1, 7), accountID: account.id)
    try ledger.add(plan)
    var actual = Entry(kind: .expense, title: "Платёж", amount: 10_000, date: date(2026, 1, 8),
                       accountID: account.id, planID: plan.id)
    try ledger.add(actual)

    plan.recurrence = .monthly
    plan.date = date(2026, 2, 7)
    try ledger.add(plan, calendar: recurrenceCalendar)
    #expect(ledger.entries.first?.planOccurrenceDate == date(2026, 1, 7))
    let history = ledger.plannedOccurrences(from: date(2026, 1, 1), through: date(2026, 1, 31), calendar: recurrenceCalendar)
    #expect(history.count == 1)
    #expect(history.first?.date == date(2026, 1, 7))
    #expect(history.first?.isScheduled == false)
    #expect(ledger.pendingPlanOccurrences(history, calendar: recurrenceCalendar).isEmpty)

    actual.planOccurrenceDate = date(2026, 1, 7)
    actual.note = "Уточнение к операции"
    try ledger.add(actual, calendar: recurrenceCalendar)
    let decoded = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    #expect(decoded == ledger)
    #expect(decoded.plans.first?.recurrence == .monthly)
    #expect(decoded.entries.first?.planOccurrenceDate == date(2026, 1, 7))
    let forecast = ledger.forecast(now: date(2026, 2, 7), days: 1, calendar: recurrenceCalendar)
    #expect(forecast.days.first?.expense == 10_000)
}

@Test func recurrenceDoesNotDriftAcrossAMidnightTimeChange() throws {
    var calendar = recurrenceCalendar
    calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let start = date(2018, 11, 3, calendar: calendar)
    try ledger.add(Plan(kind: .income, title: "Дневной доход", amount: 500, date: start,
                        accountID: account.id, recurrence: .daily))
    let occurrences = ledger.plannedOccurrences(from: start, through: date(2018, 11, 6, calendar: calendar), calendar: calendar)
    #expect(occurrences.map { calendar.component(.day, from: $0.date) } == [3, 4, 5, 6])
    #expect(occurrences.map { calendar.component(.hour, from: $0.date) } == [0, 1, 0, 0])
    #expect(ledger.forecast(now: start, days: 4, calendar: calendar).days.map(\.income) == [500, 500, 500, 500])
}
