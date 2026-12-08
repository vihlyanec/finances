import FinanceCore
import Foundation
import Testing

private let skipCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 10_800)!
    return calendar
}()

private func skipDate(_ day: Int, hour: Int = 0) -> Date {
    skipCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
}

@Test func occurrenceSkipSurvivesPersistenceAndLeavesOtherRepeatsActive() throws {
    let account = Account(name: "Основной")
    let plan = Plan(kind: .income, title: "Проект", amount: 10_000, date: skipDate(7, hour: 13),
                    accountID: account.id, recurrence: .weekly)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(plan)
    let legacyData = try JSONEncoder().encode(ledger)
    #expect(!String(decoding: legacyData, as: UTF8.self).contains("skippedDates"))
    let legacyLedger = try JSONDecoder().decode(Ledger.self, from: legacyData)
    ledger = legacyLedger
    let occurrence = PlanOccurrence(plan: plan, date: skipDate(14, hour: 12), calendar: skipCalendar)

    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)
    let once = ledger
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)
    #expect(ledger == once)
    #expect(ledger.plans.count == 1)
    #expect(ledger.entries.isEmpty)

    let data = try JSONEncoder().encode(ledger)
    ledger = try JSONDecoder().decode(Ledger.self, from: data)
    let occurrences = ledger.plannedOccurrences(from: skipDate(7), through: skipDate(21), calendar: skipCalendar)
    #expect(occurrences.map(\.isScheduled) == [true, true, true])
    #expect(occurrences.map(\.isSkipped) == [false, true, false])
    let skipped = occurrences.first(where: \.isSkipped)
    let restored = try #require(skipped)
    try ledger.setPlanOccurrenceSkipped(restored, skipped: false, calendar: skipCalendar)
    #expect(ledger == legacyLedger)
}

@Test func skippingTheRemainderPreservesFactsAndBlocksNewLinksUntilRestored() throws {
    let account = Account(name: "Основной")
    let plan = Plan(kind: .expense, title: "Аренда", amount: 10_000, date: skipDate(7),
                    accountID: account.id)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(plan)
    var fact = Entry(kind: .expense, title: "Аванс", amount: 4_000, date: skipDate(5),
                     accountID: account.id, planID: plan.id)
    try ledger.add(fact, calendar: skipCalendar)
    let occurrence = PlanOccurrence(plan: plan, date: plan.date, calendar: skipCalendar)
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)

    let extraFact = Entry(kind: .expense, title: "Остаток", amount: 6_000, date: skipDate(6),
                          accountID: account.id, planID: plan.id)
    #expect(throws: LedgerError.skippedPlanOccurrence) { try ledger.add(extraFact, calendar: skipCalendar) }
    #expect(ledger.entries == [fact])
    #expect(ledger.actual(for: occurrence, through: skipDate(7), calendar: skipCalendar) == 4_000)

    fact.note = "Банковский перевод"
    try ledger.add(fact, calendar: skipCalendar)
    #expect(ledger.entries == [fact])
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: false, calendar: skipCalendar)
    try ledger.add(extraFact, calendar: skipCalendar)
    #expect(throws: LedgerError.completedPlanOccurrence) {
        try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)
    }
}

@Test func editingAPlanRetainsValidSkipsButDoesNotSkipTheRescheduledDate() throws {
    let account = Account(name: "Основной")
    var ledger = Ledger()
    ledger.accounts = [account]
    let plan = Plan(kind: .expense, title: "Аренда", amount: 10_000, date: skipDate(7),
                    accountID: account.id)
    try ledger.add(plan)
    let occurrence = PlanOccurrence(plan: plan, date: plan.date, calendar: skipCalendar)
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: skipCalendar)

    var edited = plan
    edited.title = "Аренда офиса"
    try ledger.add(edited, calendar: skipCalendar)
    #expect(ledger.plans.first?.isSkipped(on: skipDate(7), calendar: skipCalendar) == true)

    edited.date = skipDate(8)
    try ledger.add(edited, calendar: skipCalendar)
    #expect(ledger.plans.first?.isSkipped(on: skipDate(8), calendar: skipCalendar) == false)
    #expect(throws: LedgerError.planOccurrence) {
        try ledger.setPlanOccurrenceSkipped(occurrence, skipped: false, calendar: skipCalendar)
    }
    try ledger.add(plan, calendar: skipCalendar)
    #expect(ledger.plans.first?.isSkipped(on: skipDate(7), calendar: skipCalendar) == false)
}
