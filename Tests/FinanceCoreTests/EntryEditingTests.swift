@testable import FinanceCore
import Foundation
import Testing

private let editingDate = Date(timeIntervalSince1970: 1_767_268_800)
private let editingCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

@Test func updatingATransferReplacesBothPostingsAndRejectsAnOldDraft() throws {
    let first = Account(name: "Первый", openingBalance: 80_000)
    let second = Account(name: "Второй", openingBalance: 20_000)
    let third = Account(name: "Третий", openingBalance: 10_000)
    var ledger = Ledger()
    ledger.accounts = [first, second, third]
    let original = Entry(kind: .transfer, title: "Перевод", amount: 5_000, date: editingDate,
                         accountID: first.id, destinationID: second.id)
    try ledger.add(original)

    var edited = original
    edited.accountID = third.id
    edited.destinationID = first.id
    edited.amount = 2_500
    try ledger.updateEntry(edited, expecting: original)
    #expect(ledger.entries == [edited])
    #expect(ledger.balances(through: editingDate, calendar: editingCalendar) == [
        first.id: 82_500, second.id: 20_000, third.id: 7_500
    ])
    let afterEdit = ledger
    #expect(throws: LedgerError.changedEntry) { try ledger.updateEntry(original, expecting: original) }
    #expect(ledger == afterEdit)

    try ledger.deleteEntry(edited.id, expecting: edited)
    #expect(throws: LedgerError.changedEntry) { try ledger.updateEntry(edited, expecting: edited) }
    #expect(ledger.entries.isEmpty)
}

@Test func editingDistributedIncomeKeepsItsPlanOccurrenceAndGoalContribution() throws {
    var ledger = Ledger()
    let source = Account(name: "Основной", openingBalance: 100_000)
    let reserve = Account(name: "Резерв", isSpendable: false)
    let goalAccount = Account(name: "Цель", isSpendable: false)
    let goal = Goal(name: "Ремонт", target: 200_000, accountID: goalAccount.id)
    ledger.accounts = [source, reserve, goalAccount]
    ledger.goals = [goal]
    let plan = Plan(kind: .income, title: "Зарплата", amount: 8_000, date: editingDate,
                    accountID: source.id, recurrence: .monthly)
    try ledger.add(plan)
    let occurrence = PlanOccurrence(plan: plan, date: editingDate, calendar: editingCalendar)
    let draft = Entry(kind: .income, title: plan.title, amount: 8_000, date: editingDate, accountID: source.id,
                      allocations: [Allocation(accountID: reserve.id, percent: 25)],
                      planID: plan.id, planOccurrenceDate: occurrence.date)
    let original = try ledger.addIncome(draft, to: goal.id, contribution: 1_000,
                                        now: editingDate, calendar: editingCalendar)

    var edited = original
    edited.amount = 6_000
    try ledger.updateEntry(edited, expecting: original, calendar: editingCalendar)
    #expect(ledger.balances(through: editingDate, calendar: editingCalendar) == [
        source.id: 103_500, reserve.id: 1_500, goalAccount.id: 1_000
    ])
    #expect(ledger.entries == [edited])
    #expect(ledger.actual(for: occurrence, through: editingDate, calendar: editingCalendar) == 6_000)

    var changedKind = edited
    changedKind.kind = .expense
    changedKind.allocations = []
    changedKind.planID = nil
    changedKind.planOccurrenceDate = nil
    changedKind.goalContribution = nil
    try ledger.updateEntry(changedKind, expecting: edited)
    #expect(ledger.entries == [changedKind])
    #expect(ledger.balances(through: editingDate, calendar: editingCalendar) == [
        source.id: 94_000, reserve.id: 0, goalAccount.id: 0
    ])
}

@Test func editingDebtPrincipalAndRepaymentKeepsTheDebtAndPostingsConsistent() throws {
    let repaymentDate = editingDate.addingTimeInterval(86_400)
    var ledger = Ledger()
    let originalAccount = Account(name: "Первый")
    let newAccount = Account(name: "Второй")
    ledger.accounts = [originalAccount, newAccount]
    let debt = Debt(name: "Займ", direction: .iOwe, amount: 20_000, date: editingDate, accountID: originalAccount.id)
    try ledger.saveDebt(debt, principalAccountID: originalAccount.id, now: editingDate, calendar: editingCalendar)
    let principal = try #require(ledger.debtPrincipal(for: debt))
    let payment = Entry(kind: .debtOut, title: "Возврат", amount: 4_000, date: repaymentDate,
                        accountID: originalAccount.id, debtID: debt.id)
    try ledger.add(payment)

    var newPrincipal = principal
    newPrincipal.accountID = newAccount.id
    newPrincipal.amount = 16_000
    newPrincipal.note = "Уточнение"
    try ledger.updateEntry(newPrincipal, expecting: principal, now: repaymentDate, calendar: editingCalendar)
    let newDebt = try #require(ledger.debts.first)
    #expect(newDebt.id == debt.id)
    #expect(newDebt.accountID == originalAccount.id)
    #expect(newDebt.amount == 16_000)
    #expect(newDebt.note == newPrincipal.note)
    #expect(ledger.debtPrincipal(for: newDebt) == newPrincipal)

    var changedPayment = payment
    changedPayment.accountID = newAccount.id
    changedPayment.amount = 3_000
    try ledger.updateEntry(changedPayment, expecting: payment, calendar: editingCalendar)
    #expect(ledger.remaining(for: newDebt, through: repaymentDate) == 13_000)
    #expect(ledger.balances(through: repaymentDate, calendar: editingCalendar) == [
        originalAccount.id: 0, newAccount.id: 13_000
    ])
    let beforeInvalidEdit = ledger
    changedPayment.date = editingDate.addingTimeInterval(-86_400)
    let savedPayment = try #require(ledger.entries.first { $0.id == payment.id })
    #expect(throws: DebtEditError.repaymentBeforePrincipal) {
        try ledger.updateEntry(changedPayment, expecting: savedPayment, calendar: editingCalendar)
    }
    #expect(ledger == beforeInvalidEdit)

    var tooSmall = newPrincipal
    tooSmall.amount = 2_999
    #expect(throws: DebtEditError.repaidAmount) {
        try ledger.updateEntry(tooSmall, expecting: newPrincipal, now: repaymentDate, calendar: editingCalendar)
    }
    #expect(ledger == beforeInvalidEdit)
}

@Test func editingInterestPreservesItsAccrualIdentityAndSignedAdjustmentsRemainEditable() throws {
    let account = Account(name: "Счёт", openingBalance: 10_000)
    var ledger = Ledger()
    ledger.accounts = [account]
    let interest = Entry(kind: .interest, title: "Проценты", amount: 100, date: editingDate, accountID: account.id)
    let adjustment = Entry(kind: .adjustment, title: "Сверка", amount: -200, date: editingDate, accountID: account.id)
    try ledger.add(interest)
    try ledger.add(adjustment)

    var movedInterest = interest
    movedInterest.date += 86_400
    #expect(throws: EntryEditError.interestPosition) { try ledger.updateEntry(movedInterest, expecting: interest) }
    #expect(ledger.entries == [interest, adjustment])

    var corrected = adjustment
    corrected.amount = -250
    try ledger.updateEntry(corrected, expecting: adjustment)
    #expect(ledger.balances(through: editingDate, calendar: editingCalendar)[account.id] == 9_850)
}
