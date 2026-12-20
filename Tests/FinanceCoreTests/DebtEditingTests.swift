@testable import FinanceCore
import Foundation
import Testing

private let debtCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private let loanDate = Date(timeIntervalSince1970: 1_767_268_800)
private let repaymentDate = debtCalendar.date(byAdding: .day, value: 1, to: loanDate)!

@Test func existingLoanCanRecordAndMoveItsDebitWithoutDuplicatingIt() throws {
    let source = Account(name: "Первый счёт", openingBalance: 100_000)
    let destination = Account(name: "Второй счёт", openingBalance: 60_000)
    let repaymentAccount = Account(name: "Счёт возврата", openingBalance: 20_000)
    let debt = Debt(name: "Займ", direction: .owedToMe, amount: 25_001, date: loanDate, accountID: repaymentAccount.id)
    let payment = Entry(kind: .debtIn, title: "Частичный возврат", amount: 5_000, date: repaymentDate,
                        accountID: repaymentAccount.id, debtID: debt.id)
    var ledger = Ledger()
    ledger.accounts = [source, destination, repaymentAccount]
    ledger.debts = [debt]
    try ledger.add(payment, calendar: debtCalendar)

    try ledger.saveDebt(debt, principalAccountID: source.id, expecting: debt, now: repaymentDate, calendar: debtCalendar)
    let original = try #require(ledger.debtPrincipal(for: debt))
    #expect(ledger.balance(for: source.id, through: repaymentDate) == 74_999)
    #expect(ledger.balance(for: repaymentAccount.id, through: repaymentDate) == 25_000)

    var edited = debt
    edited.amount = 30_000
    try ledger.saveDebt(edited, principalAccountID: destination.id, expecting: debt, expectingPrincipal: original,
                        now: repaymentDate, calendar: debtCalendar)
    let corrected = try #require(ledger.debtPrincipal(for: edited))
    #expect(corrected.id == original.id)
    #expect(ledger.balance(for: source.id, through: repaymentDate) == 100_000)
    #expect(ledger.balance(for: destination.id, through: repaymentDate) == 30_000)
    #expect(ledger.debts == [edited])
    #expect(edited.accountID == repaymentAccount.id)
    #expect(ledger.remaining(for: edited, through: repaymentDate) == 25_000)

    let beforeRetry = ledger
    try ledger.saveDebt(edited, principalAccountID: destination.id, expecting: edited, expectingPrincipal: corrected,
                        now: repaymentDate, calendar: debtCalendar)
    #expect(ledger == beforeRetry)

    try ledger.saveDebt(edited, principalAccountID: nil, expecting: edited, expectingPrincipal: corrected,
                        now: repaymentDate, calendar: debtCalendar)
    #expect(ledger.entries == [payment])
    #expect(ledger.balance(for: destination.id, through: repaymentDate) == 60_000)
    try ledger.saveDebt(edited, principalAccountID: destination.id, expecting: edited,
                        now: repaymentDate, calendar: debtCalendar)
    #expect(try #require(ledger.debtPrincipal(for: edited)).id != original.id)
    #expect(ledger.balance(for: destination.id, through: repaymentDate) == 30_000)
}

@Test func changingARecordedBorrowingChecksStaleEditsAndPriorPayments() throws {
    let account = Account(name: "Счёт")
    let debt = Debt(name: "Займ", direction: .iOwe, amount: 30_000, date: loanDate, accountID: account.id)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.saveDebt(debt, principalAccountID: account.id, now: repaymentDate, calendar: debtCalendar)
    let principal = try #require(ledger.debtPrincipal(for: debt))
    #expect(ledger.balance(for: account.id, through: repaymentDate) == 30_000)
    try ledger.add(Entry(kind: .debtOut, title: "Возврат", amount: 15_000, date: repaymentDate,
                         accountID: account.id, debtID: debt.id), calendar: debtCalendar)
    let before = ledger
    var edited = debt
    edited.amount = 14_999
    #expect(throws: DebtEditError.repaidAmount) {
        try ledger.saveDebt(edited, principalAccountID: account.id, expecting: debt, expectingPrincipal: principal,
                            now: repaymentDate, calendar: debtCalendar)
    }
    #expect(throws: DebtEditError.changed) {
        try ledger.saveDebt(debt, principalAccountID: nil, expecting: debt, now: repaymentDate, calendar: debtCalendar)
    }
    #expect(ledger == before)
}

@Test func deletingADebtReversesOnlyItsOwnPostingsAcrossAccounts() throws {
    let source = Account(name: "Выдача", openingBalance: 100_000)
    let destination = Account(name: "Возвраты", openingBalance: 40_000)
    let removed = Debt(name: "Первый займ", direction: .owedToMe, amount: 25_000, date: loanDate)
    let kept = Debt(name: "Второй займ", direction: .iOwe, amount: 3_000, date: loanDate)
    let repayment = Entry(kind: removed.direction.repaymentKind, title: "Частичный возврат",
                          amount: 5_000, date: repaymentDate, accountID: destination.id, debtID: removed.id)
    let expense = Entry(kind: .expense, title: "Покупка", amount: 2_500, date: repaymentDate, accountID: source.id)
    var ledger = Ledger()
    ledger.accounts = [source, destination]
    try ledger.saveDebt(removed, principalAccountID: source.id, now: loanDate, calendar: debtCalendar)
    try ledger.saveDebt(kept, principalAccountID: destination.id, now: loanDate, calendar: debtCalendar)
    try ledger.add(repayment, calendar: debtCalendar)
    try ledger.add(expense, calendar: debtCalendar)
    let principal = try #require(ledger.debtPrincipal(for: removed))
    let keptPrincipal = try #require(ledger.debtPrincipal(for: kept))
    let baseline = ledger

    try ledger.deleteDebt(removed, expectingEntries: [repayment, principal], calendar: debtCalendar)
    #expect(ledger.debts == [kept])
    #expect(ledger.entries == [keptPrincipal, expense])
    #expect(Set(ledger.deletedEntryIDs ?? []) == [principal.id, repayment.id])
    #expect(ledger.balance(for: source.id, through: repaymentDate) == 97_500)
    #expect(ledger.balance(for: destination.id, through: repaymentDate) == 43_000)

    var remote = baseline
    let income = Entry(kind: .income, title: "Другой доход", amount: 1_000,
                       date: repaymentDate, accountID: source.id)
    try remote.add(income, calendar: debtCalendar)
    let merged = try Ledger.reconcilingSync(local: ledger, remote: remote, baseline: baseline)
    #expect(merged.debts == [kept])
    #expect(merged.entries.map(\.id) == [keptPrincipal.id, expense.id, income.id])
    #expect(merged.balance(for: source.id, through: repaymentDate) == 98_500)
}

@Test func deletingADebtWithAStaleConfirmationKeepsTheDebtAndNewPayment() throws {
    let account = Account(name: "Счёт")
    let debt = Debt(name: "Займ", direction: .iOwe, amount: 25_000, date: loanDate)
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.saveDebt(debt, principalAccountID: nil, now: loanDate, calendar: debtCalendar)
    let baseline = ledger
    let payment = Entry(kind: debt.direction.repaymentKind, title: "Новый возврат",
                        amount: 5_000, date: repaymentDate, accountID: account.id, debtID: debt.id)
    try ledger.add(payment, calendar: debtCalendar)
    let before = ledger

    #expect(throws: DebtEditError.changed) {
        try ledger.deleteDebt(debt, expectingEntries: [], calendar: debtCalendar)
    }
    #expect(ledger == before)

    var deletion = baseline
    try deletion.deleteDebt(debt, expectingEntries: [], calendar: debtCalendar)
    #expect(deletion.debts.isEmpty)
    #expect(deletion.deletedEntryIDs == nil)
    #expect(throws: LedgerSyncConflict.inconsistentBook(section: "Долги")) {
        try Ledger.reconcilingSync(local: deletion, remote: ledger, baseline: baseline)
    }
}

@Test func postingTheSameLegacyLoanOnTwoDevicesDoesNotDoubleItsDebit() throws {
    let account = Account(name: "Счёт", openingBalance: 100_000)
    let alternate = Account(name: "Другой счёт", openingBalance: 100_000)
    let debt = Debt(name: "Займ", direction: .owedToMe, amount: 25_000, date: loanDate)
    var baseline = Ledger()
    baseline.accounts = [account, alternate]
    baseline.debts = [debt]
    var local = baseline
    var remote = baseline
    try local.saveDebt(debt, principalAccountID: account.id, expecting: debt, now: loanDate, calendar: debtCalendar)
    try remote.saveDebt(debt, principalAccountID: account.id, expecting: debt, now: loanDate, calendar: debtCalendar)
    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.entries.count == 1)
    #expect(merged.balance(for: account.id, through: loanDate) == 75_000)

    let remotePrincipal = try #require(remote.debtPrincipal(for: debt))
    try remote.saveDebt(debt, principalAccountID: alternate.id, expecting: debt, expectingPrincipal: remotePrincipal,
                        now: loanDate, calendar: debtCalendar)
    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Операции")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    }
}

@Test(arguments: [DebtDirection.owedToMe, .iOwe])
func syncRejectsAnOfflinePrincipalThatWouldContradictTheEditedDebt(direction: DebtDirection) throws {
    let account = Account(name: "Счёт", openingBalance: 100_000)
    let debt = Debt(name: "Займ", direction: .owedToMe, amount: 25_000, date: loanDate)
    var baseline = Ledger()
    baseline.accounts = [account]
    baseline.debts = [debt]
    var local = baseline
    var remote = baseline
    var edited = debt
    edited.direction = direction
    edited.amount = 30_000
    try local.saveDebt(edited, principalAccountID: nil, expecting: debt, now: loanDate, calendar: debtCalendar)
    try remote.saveDebt(debt, principalAccountID: account.id, expecting: debt, now: loanDate, calendar: debtCalendar)

    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Долги")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    }
}

@Test func syncingUnrelatedChangesPreservesAPreexistingPrincipalMismatch() throws {
    let account = Account(name: "Счёт", openingBalance: 100_000)
    let debt = Debt(name: "Старый займ", direction: .owedToMe, amount: 25_000, date: loanDate)
    let principal = Entry(kind: debt.direction.principalKind, title: debt.name, amount: 20_000, date: loanDate,
                          accountID: account.id, debtID: debt.id)
    var baseline = Ledger()
    baseline.accounts = [account]
    baseline.debts = [debt]
    try baseline.add(principal, calendar: debtCalendar)
    var local = baseline
    var remote = baseline
    try local.add(Entry(kind: .expense, title: "Расход", amount: 1_000, date: loanDate, accountID: account.id))
    try remote.add(Entry(kind: .income, title: "Доход", amount: 2_000, date: loanDate, accountID: account.id))

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.debtPrincipal(for: debt) == principal)
    #expect(merged.balance(for: account.id, through: loanDate) == 81_000)
}

@Test func syncingConcurrentDatesRejectsNewlyEarlyRepaymentsButPreservesLegacyOnes() throws {
    let account = Account(name: "Счёт")
    let debt = Debt(name: "Займ", direction: .owedToMe, amount: 25_000, date: loanDate)
    let repayment = Entry(kind: debt.direction.repaymentKind, title: "Возврат", amount: 5_000,
                          date: repaymentDate, accountID: account.id, debtID: debt.id)
    var baseline = Ledger()
    baseline.accounts = [account]
    baseline.debts = [debt]
    var edited = debt
    edited.date = debtCalendar.date(byAdding: .day, value: 1, to: repaymentDate)!
    var local = baseline
    var remote = baseline
    try local.saveDebt(edited, principalAccountID: nil, expecting: debt, now: edited.date, calendar: debtCalendar)
    try remote.add(repayment, calendar: debtCalendar)
    #expect(throws: LedgerSyncConflict.overlappingChange(section: "Долги")) {
        try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    }

    baseline.debts = [edited]
    try baseline.add(repayment, calendar: debtCalendar)
    local = baseline
    remote = baseline
    try local.add(Entry(kind: .expense, title: "Расход", amount: 1_000, date: edited.date, accountID: account.id))
    try remote.add(Entry(kind: .income, title: "Доход", amount: 2_000, date: edited.date, accountID: account.id))
    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.debts == [edited])
    #expect(merged.entries.contains(repayment))
}
