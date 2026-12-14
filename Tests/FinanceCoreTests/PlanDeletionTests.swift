import FinanceCore
import Foundation
import Testing

private let deletionCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func deletionDate(_ day: Int) -> Date {
    deletionCalendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
}

@Test(arguments: [CategoryKind.income, .expense])
func deletingOneEventKeepsItsFactAndOtherRepeats(kind: CategoryKind) throws {
    let account = Account(name: "Счёт", openingBalance: 100_000)
    let plan = Plan(kind: kind, title: "Повтор", amount: 10_000, date: deletionDate(7),
                    accountID: account.id, recurrence: .weekly)
    let removedDate = deletionDate(14)
    let occurrence = PlanOccurrence(plan: plan, date: removedDate, calendar: deletionCalendar)
    var fact = Entry(kind: kind == .income ? .income : .expense, title: "Частичный платёж", amount: 4_000,
                     date: deletionDate(12), accountID: account.id, planID: plan.id, planOccurrenceDate: removedDate)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.add(plan, calendar: deletionCalendar)
    try ledger.add(fact, calendar: deletionCalendar)
    try ledger.setPlanOccurrenceSkipped(occurrence, skipped: true, calendar: deletionCalendar)

    try ledger.deletePlanOccurrence(occurrence, calendar: deletionCalendar)
    let once = ledger
    try ledger.deletePlanOccurrence(occurrence, calendar: deletionCalendar)
    #expect(ledger == once)
    #expect(ledger.entries == [fact])
    #expect(ledger.skippedPlanOccurrences(calendar: deletionCalendar).isEmpty)

    ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    var renamed = plan
    renamed.title = "Переименованный повтор"
    try ledger.add(renamed, calendar: deletionCalendar)
    let expectedDates = [deletionDate(7), deletionDate(21)]
    #expect(ledger.plannedOccurrences(from: deletionDate(7), through: deletionDate(21), calendar: deletionCalendar)
        .map(\.date) == expectedDates)
    #expect(ledger.reminders(from: deletionDate(7), through: deletionDate(21), calendar: deletionCalendar)
        .map(\.date) == expectedDates)
    let forecast = ledger.forecast(now: deletionDate(15), days: 7, calendar: deletionCalendar)
    #expect(forecast.days.filter { $0.income > 0 || $0.expense > 0 }.map(\.date) == [deletionDate(21)])

    fact.note = "Сверено"
    try ledger.add(fact, calendar: deletionCalendar)
    #expect(ledger.entries == [fact])
    var newFact = fact
    newFact.id = UUID()
    #expect(throws: LedgerError.deletedPlanOccurrence) { try ledger.add(newFact, calendar: deletionCalendar) }
}

@Test(arguments: [PlanRecurrence?.none, .some(.weekly)])
func deletingAPlanUnlinksFactsAndPreservesTheirPostings(recurrence: PlanRecurrence?) throws {
    let account = Account(name: "Счёт")
    let reserve = Account(name: "Резерв")
    let plan = Plan(kind: .income, title: "Поступление", amount: 10_000, date: deletionDate(7),
                    accountID: account.id, recurrence: recurrence)
    let fact = Entry(kind: .income, title: "Платёж", amount: 5_000, date: deletionDate(7), accountID: account.id,
                     allocations: [Allocation(accountID: reserve.id, percent: 20)], planID: plan.id,
                     planOccurrenceDate: recurrence == nil ? nil : deletionDate(7))
    var ledger = Ledger()
    ledger.accounts = [account, reserve]
    try ledger.add(plan, calendar: deletionCalendar)
    try ledger.add(fact, calendar: deletionCalendar)
    let balances = ledger.balances(through: deletionDate(7), calendar: deletionCalendar)

    ledger.deletePlan(plan.id)

    #expect(ledger.plans.isEmpty)
    #expect(ledger.entries.map(\.id) == [fact.id])
    #expect(ledger.entries.first?.postings == fact.postings)
    #expect(ledger.entries.first?.planID == nil)
    #expect(ledger.entries.first?.planOccurrenceDate == nil)
    #expect(ledger.balances(through: deletionDate(7), calendar: deletionCalendar) == balances)
    #expect(ledger.reminders(from: deletionDate(7), through: deletionDate(21), calendar: deletionCalendar).isEmpty)
    var edit = try #require(ledger.entries.first)
    edit.note = "Сверено"
    try ledger.add(edit, calendar: deletionCalendar)
}

@Test func syncCombinesDeletedEventsAndKeepsThemWhenAnOlderClientEditsThePlan() throws {
    let account = Account(name: "Счёт")
    let plan = Plan(kind: .expense, title: "Платёж", amount: 10_000, date: deletionDate(7),
                    accountID: account.id, recurrence: .weekly)
    var baseline = Ledger()
    baseline.accounts = [account]
    try baseline.add(plan, calendar: deletionCalendar)
    var local = baseline
    var remote = baseline
    try local.deletePlanOccurrence(PlanOccurrence(plan: plan, date: deletionDate(14), calendar: deletionCalendar),
                                   calendar: deletionCalendar)
    try remote.deletePlanOccurrence(PlanOccurrence(plan: plan, date: deletionDate(21), calendar: deletionCalendar),
                                    calendar: deletionCalendar)
    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)

    var olderClient = baseline
    olderClient.plans[0].title = "Уточнённый платёж"
    let updated = try Ledger.reconcilingSync(local: merged, remote: olderClient, baseline: merged)
    let occurrences = updated.plannedOccurrences(from: deletionDate(7), through: deletionDate(28), calendar: deletionCalendar)
    #expect(occurrences.map(\.date) == [deletionDate(7), deletionDate(28)])
    #expect(occurrences.map(\.plan.title) == Array(repeating: "Уточнённый платёж", count: 2))
}

@Test func syncPreservesAConcurrentFactEditWhenItsPlanIsDeleted() throws {
    let account = Account(name: "Счёт")
    let plan = Plan(kind: .income, title: "Поступление", amount: 10_000, date: deletionDate(7), accountID: account.id)
    var fact = Entry(kind: .income, title: "Платёж", amount: 5_000, date: deletionDate(7),
                     accountID: account.id, planID: plan.id)
    var baseline = Ledger()
    baseline.accounts = [account]
    try baseline.add(plan, calendar: deletionCalendar)
    try baseline.add(fact, calendar: deletionCalendar)

    var local = baseline
    local.deletePlan(plan.id)
    var remote = baseline
    fact.note = "Сверено"
    try remote.add(fact, calendar: deletionCalendar)
    let additional = Entry(kind: .income, title: "Остаток", amount: 3_000, date: deletionDate(7),
                           accountID: account.id, planID: plan.id)
    try remote.add(additional, calendar: deletionCalendar)

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.plans.isEmpty)
    #expect(merged.entries.map(\.id) == [fact.id, additional.id])
    #expect(merged.entries.first?.note == "Сверено")
    #expect(merged.entries.allSatisfy { $0.planID == nil && $0.planOccurrenceDate == nil })
}
