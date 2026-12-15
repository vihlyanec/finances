import Foundation
import FinanceCore
import Testing

private let testCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func day(_ offset: Int) -> Date {
    testCalendar.date(byAdding: .day, value: offset, to: Date(timeIntervalSince1970: 1_767_268_800))!
}

@Test func deletingAnExpenseRestoresItsSourceAndRejectsStaleEdits() throws {
    let current = Account(name: "Основной", openingBalance: 100_000)
    let other = Account(name: "Другой", openingBalance: 40_000)
    var ledger = Ledger()
    ledger.accounts = [current, other]
    let original = Entry(kind: .expense, title: "Покупка", amount: 25_001, date: day(1), accountID: current.id)
    try ledger.add(original, calendar: testCalendar)

    var edited = original
    edited.amount = 35_002
    try ledger.add(edited, calendar: testCalendar)
    #expect(throws: LedgerError.changedEntry) {
        try ledger.deleteEntry(original.id, expecting: original, calendar: testCalendar)
    }
    #expect(ledger.entries == [edited])
    #expect(ledger.balances(through: day(1), calendar: testCalendar)[current.id] == 64_998)

    try ledger.deleteEntry(edited.id, expecting: edited, calendar: testCalendar)
    #expect(ledger.entries.isEmpty)
    #expect(ledger.balances(through: day(1), calendar: testCalendar) == [current.id: 100_000, other.id: 40_000])
    var restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    #expect(throws: LedgerError.deletedEntry) { try restored.add(edited, calendar: testCalendar) }
    #expect(throws: LedgerError.changedEntry) { try restored.deleteEntry(edited.id, calendar: testCalendar) }
    #expect(restored == ledger)
}

@Test func deletingATransferAndDistributedIncomeReversesEachPosting() throws {
    let main = Account(name: "Основной", openingBalance: 100_000)
    let reserve = Account(name: "Резерв", openingBalance: 20_000, isSpendable: false)
    let goal = Goal(name: "Ремонт", target: 150_000, accountID: reserve.id)
    var ledger = Ledger()
    ledger.accounts = [main, reserve]
    ledger.goals = [goal]
    let transfer = Entry(kind: .transfer, title: "Перевод", amount: 20_000, date: day(1),
                         accountID: main.id, destinationID: reserve.id)
    let income = Entry(kind: .income, title: "Зарплата", amount: 10_001, date: day(1),
                       accountID: main.id, allocations: [Allocation(accountID: reserve.id, percent: 40)])
    try ledger.add(transfer, calendar: testCalendar)
    let receipt = try ledger.addIncome(income, to: goal.id, contribution: 2_000, now: day(1),
                                       days: 1, calendar: testCalendar)
    #expect(ledger.balances(through: day(1), calendar: testCalendar) == [main.id: 84_001, reserve.id: 46_000])

    try ledger.deleteEntry(transfer.id, calendar: testCalendar)
    #expect(ledger.balances(through: day(1), calendar: testCalendar) == [main.id: 104_001, reserve.id: 26_000])
    try ledger.deleteEntry(receipt.id, calendar: testCalendar)
    #expect(ledger.balances(through: day(1), calendar: testCalendar) == [main.id: 100_000, reserve.id: 20_000])
    #expect(ledger.goals == [goal])
    #expect(ledger.goalProgress(goal, through: day(1), calendar: testCalendar) == 20_000)
}

@Test func deletingPaymentsUpdatesPlanAndDebtWithoutDeletingTheirRecords() throws {
    let account = Account(name: "Основной", openingBalance: 100_000)
    let debt = Debt(name: "Займ", direction: .iOwe, amount: 30_000, date: day(0), accountID: account.id)
    let plan = Plan(kind: .expense, title: "Подписка", amount: 15_000, date: day(2),
                    accountID: account.id, recurrence: .monthly)
    let occurrence = PlanOccurrence(plan: plan, date: day(2), calendar: testCalendar)
    var ledger = Ledger()
    ledger.accounts = [account]
    ledger.debts = [debt]
    try ledger.add(plan, calendar: testCalendar)
    let fact = Entry(kind: .expense, title: plan.title, amount: plan.amount, date: day(2), accountID: account.id,
                     planID: plan.id, planOccurrenceDate: occurrence.date)
    let repayment = Entry(kind: .debtOut, title: "Погашение", amount: 10_000, date: day(2),
                          accountID: account.id, debtID: debt.id)
    try ledger.add(fact, calendar: testCalendar)
    try ledger.add(repayment, calendar: testCalendar)
    #expect(ledger.pendingPlanOccurrences([occurrence], calendar: testCalendar).isEmpty)
    #expect(ledger.remaining(for: debt, through: day(2)) == 20_000)

    try ledger.deleteEntry(fact.id, calendar: testCalendar)
    try ledger.deleteEntry(repayment.id, calendar: testCalendar)
    #expect(ledger.plans == [plan])
    #expect(ledger.pendingPlanOccurrences([occurrence], calendar: testCalendar).map(\.id) == [occurrence.id])
    #expect(ledger.debts == [debt])
    #expect(ledger.remaining(for: debt, through: day(2)) == debt.amount)
    #expect(ledger.balances(through: day(2), calendar: testCalendar)[account.id] == 100_000)
}

@Test func deletingLegacyInterestDoesNotAccrueItAgain() throws {
    let account = Account(name: "Проценты", openingBalance: 365_000, annualRate: 10,
                          accruesDaily: true, interestStart: day(0))
    var ledger = Ledger()
    ledger.accounts = [account]
    let oldCredit = Entry(kind: .interest, title: "Процент на остаток", amount: 100,
                          date: day(1), accountID: account.id)
    try ledger.add(oldCredit, calendar: testCalendar)
    try ledger.deleteEntry(oldCredit.id, calendar: testCalendar)
    ledger.accrueInterest(through: day(1), calendar: testCalendar)
    #expect(ledger.entries.isEmpty)
    ledger.accrueInterest(through: day(2), calendar: testCalendar)
    #expect(ledger.entries.map(\.date) == [testCalendar.startOfDay(for: day(2))])
    #expect(ledger.balances(through: day(2), calendar: testCalendar)[account.id] == 365_100)
}

@Test func incomeAllocationPreservesEveryKopeck() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной")
    let reserve = Account(name: "Резерв", isSpendable: false)
    let bills = Account(name: "Оплата", isSpendable: false)
    ledger.accounts = [main, reserve, bills]
    let entry = Entry(
        kind: .income, title: "Проект", amount: 10_001, date: day(0), accountID: main.id,
        allocations: [Allocation(accountID: reserve.id, percent: 40), Allocation(accountID: bills.id, percent: 35)]
    )
    try ledger.add(entry)
    #expect(entry.postings.reduce(0) { $0 + $1.amount } == 10_001)
    #expect(ledger.balance(for: main.id, through: day(0)) == 2_500)
    #expect(ledger.balance(for: bills.id, through: day(0)) == 3_500)
    #expect(ledger.balance(for: reserve.id, through: day(0)) == 4_001)

    var invalid = entry
    invalid.allocations[0].percent = 80
    #expect(throws: LedgerError.allocation) { try ledger.add(invalid) }
    #expect(ledger.entries == [entry])
}

@Test func forecastChecksEveryDateBeforeLaterIncome() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной", openingBalance: 100_000)
    ledger.accounts = [main]
    try ledger.add(Plan(kind: .expense, title: "Аренда", amount: 90_000, date: day(2), accountID: main.id))
    try ledger.add(Plan(kind: .income, title: "Проект", amount: 80_000, date: day(3), accountID: main.id))

    let forecast = ledger.forecast(now: day(0), days: 4, calendar: testCalendar)
    #expect(forecast.safeDaily == 3_333)
    #expect(forecast.lowestBalance == 10_000)
    #expect(forecast.endingBalance == 90_000)
    #expect(forecast.firstShortfall == nil)
    #expect(forecast.days.map(\.balance) == [100_000, 100_000, 10_000, 90_000])

    let purchase = Entry(kind: .expense, title: "Покупка", amount: 10_001, date: day(0), accountID: main.id)
    let preview = ledger.forecast(now: day(0), days: 4, adding: purchase, calendar: testCalendar)
    #expect(preview.safeDaily == 0)
    #expect(preview.firstShortfall == testCalendar.startOfDay(for: day(2)))
    #expect(preview.lowestBalance == -1)
    #expect(ledger.entries.isEmpty)
}

@Test func linkedFactReducesForecastAndEditingReplacesIt() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной")
    ledger.accounts = [main]
    let plan = Plan(kind: .income, title: "Проект", amount: 100_000, date: day(2), accountID: main.id)
    try ledger.add(plan)
    let installment = Entry(kind: .income, title: "Первый платёж", amount: 40_000, date: day(0), accountID: main.id, planID: plan.id)
    try ledger.add(installment)
    let forecast = ledger.forecast(now: day(0), days: 4, calendar: testCalendar)
    #expect(forecast.startingBalance == 40_000)
    #expect(forecast.days[2].income == 60_000)
    #expect(forecast.endingBalance == 100_000)

    var edited = installment
    edited.amount = 65_000
    let preview = ledger.forecast(now: day(0), days: 4, adding: edited, calendar: testCalendar)
    #expect(preview.startingBalance == 65_000)
    #expect(preview.days[2].income == 35_000)
    #expect(preview.endingBalance == 100_000)
    #expect(ledger.actual(for: plan.id, through: day(0)) == 40_000)
}

@Test func protectedAccountsAndTransfersAffectSpendingCapacity() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной", openingBalance: 20_000)
    let reserve = Account(name: "Резерв", openingBalance: 10_000, isSpendable: false)
    ledger.accounts = [main, reserve]
    try ledger.add(Plan(kind: .expense, title: "Счёт", amount: 35_000, date: day(1), accountID: reserve.id))
    var forecast = ledger.forecast(now: day(0), days: 3, calendar: testCalendar)
    #expect(forecast.startingBalance == 20_000)
    #expect(forecast.days[1].overdrawnAccountIDs == [reserve.id])
    #expect(forecast.days[1].balance == -5_000)

    try ledger.add(Entry(kind: .transfer, title: "Перевод", amount: 8_000, date: day(0), accountID: main.id, destinationID: reserve.id))
    forecast = ledger.forecast(now: day(0), days: 3, calendar: testCalendar)
    #expect(forecast.startingBalance == 12_000)
    #expect(forecast.days[1].balance == -5_000)
    #expect(ledger.balance(for: reserve.id, through: day(0)) == 18_000)
}

@Test func freeBalanceCanIncludeBillsWithoutChangingAccountType() throws {
    let everyday = Account(name: "Основной", openingBalance: 12_000)
    let bills = Account(name: "Обязательные платежи", openingBalance: 30_000, isSpendable: false)
    let reserve = Account(name: "Резерв", openingBalance: 50_000, isSpendable: false)
    let deficit = Account(name: "Задолженность", openingBalance: -2_000, isSpendable: false)
    var ledger = Ledger()
    ledger.accounts = [everyday, bills, reserve, deficit]
    try ledger.add(Plan(kind: .expense, title: "Покупка", amount: 20_000, date: day(1), accountID: everyday.id))
    try ledger.add(Plan(kind: .expense, title: "Платёж", amount: 15_000, date: day(1), accountID: bills.id))

    let legacyData = try JSONEncoder().encode(ledger)
    #expect(!String(decoding: legacyData, as: UTF8.self).contains("countsTowardFreeBalanceOverride"))
    ledger = try JSONDecoder().decode(Ledger.self, from: legacyData)
    #expect(ledger.accounts.map(\.countsTowardFreeBalance) == [true, false, false, false])
    let before = ledger.forecast(now: day(0), days: 3, calendar: testCalendar)
    #expect(before.startingBalance == 10_000)
    #expect(before.firstShortfall == testCalendar.startOfDay(for: day(1)))

    ledger.accounts[1].countsTowardFreeBalanceOverride = true
    #expect(!ledger.accounts[1].isSpendable)
    let after = ledger.forecast(now: day(0), days: 3, calendar: testCalendar)
    #expect(after.startingBalance == 40_000)
    #expect(after.firstShortfall == nil)
    #expect(after.safeDaily == 1_666)
    #expect(after.endingBalance == 5_000)
    #expect(after.days[1].accountBalances[bills.id] == 15_000)
    #expect(after.days[1].overdrawnAccountIDs.contains(everyday.id))

    ledger.accounts[0].countsTowardFreeBalanceOverride = false
    let restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    #expect(restored == ledger)
    #expect(restored.accounts[0].isSpendable)
    #expect(restored.availableBalance(in: restored.balances(through: day(0), calendar: testCalendar)) == 28_000)
    #expect(restored.forecast(now: day(0), days: 3, calendar: testCalendar).endingBalance == 5_000)
}

@Test func interestAccrualUsesPreviousClosingBalanceAndCanRepeatSafely() throws {
    var ledger = Ledger()
    let reserve = Account(name: "Резерв", openingBalance: 365_000, annualRate: 10, accruesDaily: true, interestStart: day(0))
    ledger.accounts = [reserve]
    try ledger.add(Entry(kind: .income, title: "Пополнение", amount: 365_000, date: day(1), accountID: reserve.id))
    ledger.accrueInterest(through: day(2), calendar: testCalendar)
    #expect(ledger.entries.filter { $0.kind == .interest }.map(\.amount) == [100, 200])
    #expect(ledger.balance(for: reserve.id, through: day(2)) == 730_300)

    let persisted = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    var restored = persisted
    restored.accrueInterest(through: day(2), calendar: testCalendar)
    #expect(restored == persisted)
    let forecast = restored.forecast(now: day(2), days: 2, calendar: testCalendar)
    restored.accrueInterest(through: day(3), calendar: testCalendar)
    #expect(forecast.endingBalance == restored.balance(for: reserve.id, through: day(3)))
}

@Test func debtPrincipalDoesNotSettleDebtAndReconciliationKeepsHistory() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной", openingBalance: 100_000)
    ledger.accounts = [main]
    let debt = Debt(name: "Иван", direction: .owedToMe, amount: 20_000, date: day(0), dueDate: day(2), accountID: main.id)
    ledger.debts = [debt]
    try ledger.add(Entry(kind: .debtOut, title: "Выдано", amount: 20_000, date: day(0), accountID: main.id, debtID: debt.id))
    #expect(ledger.remaining(for: debt, through: day(0)) == 20_000)

    try ledger.add(Entry(kind: .debtIn, title: "Частичный возврат", amount: 6_000, date: day(0), accountID: main.id, debtID: debt.id))
    #expect(ledger.remaining(for: debt, through: day(0)) == 14_000)
    let excess = Entry(kind: .debtIn, title: "Лишний возврат", amount: 14_001, date: day(0), accountID: main.id, debtID: debt.id)
    #expect(throws: LedgerError.repayment) { try ledger.add(excess) }
    #expect(ledger.forecast(now: day(0), days: 4, calendar: testCalendar).days[2].income == 14_000)

    let adjustment = ledger.reconcile(accountID: main.id, balance: 85_000, date: day(0))
    #expect(adjustment?.amount == -1_000)
    #expect(ledger.entries.count == 3)
    #expect(ledger.balance(for: main.id, through: day(0)) == 85_000)
}

@Test func dailyLimitDoesNotSpendUnaccruedInterest() {
    var ledger = Ledger()
    ledger.accounts = [
        Account(name: "Основной", openingBalance: 365_000, annualRate: 36.5, accruesDaily: true, interestStart: day(0))
    ]
    let forecast = ledger.forecast(now: day(0), days: 2, calendar: testCalendar)
    #expect(forecast.endingBalance == 365_365)
    #expect(forecast.safeDaily == 182_500)
}

@Test func overdueOutgoingsStayDueAndOverdueReceiptsNeedANewDate() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной", openingBalance: 100_000)
    ledger.accounts = [main]
    try ledger.add(Plan(kind: .expense, title: "К оплате", amount: 120_000, date: day(-1), accountID: main.id))
    try ledger.add(Plan(kind: .income, title: "Срок прошёл", amount: 200_000, date: day(-1), accountID: main.id))
    let forecast = ledger.forecast(now: day(0), days: 3, calendar: testCalendar)
    #expect(forecast.days[0].balance == -20_000)
    #expect(forecast.days[0].expense == 120_000)
    #expect(forecast.days[0].income == 0)
}

@Test func settingMoneyAsideKeepsNinetyPercentOfTheDailyLimit() throws {
    var ledger = Ledger()
    let source = Account(name: "Основной", openingBalance: 100_000)
    let goal = Goal(name: "Отпуск", target: 200_000, saved: 17_000)
    ledger.accounts = [source]
    ledger.goals = [goal]
    try ledger.add(Plan(kind: .expense, title: "Аренда", amount: 90_000, date: day(2), accountID: source.id))
    let entry = Entry(kind: .income, title: "Проект", amount: 50_000, date: day(0), accountID: source.id)
    let suggestion = try #require(ledger.suggestedGoalContribution(for: goal.id, from: entry, now: day(0), days: 5, calendar: testCalendar))
    #expect(suggestion.amount == 6_000)
    #expect(suggestion.percent == 12)
    #expect(suggestion.remaining == 183_000)
    #expect(ledger.accounts.count == 1)
    #expect(ledger.entries.isEmpty)

    let before = ledger
    #expect(throws: LedgerError.goalContribution) {
        try ledger.addIncome(entry, to: goal.id, contribution: 6_001, now: day(0), days: 5, calendar: testCalendar)
    }
    #expect(ledger == before)
    let saved = try ledger.addIncome(entry, to: goal.id, contribution: suggestion.amount, now: day(0), days: 5, calendar: testCalendar)
    let destination = try #require(saved.goalContribution?.accountID)
    let goalAccount = try #require(ledger.accounts.first { $0.id == destination })
    let updatedGoal = try #require(ledger.goals.first)
    #expect(!goalAccount.isSpendable)
    #expect(ledger.balance(for: destination, through: day(0)) == 6_000)
    #expect(ledger.goalProgress(updatedGoal, through: day(0), calendar: testCalendar) == 23_000)
    #expect(ledger.forecast(now: day(0), days: 5, calendar: testCalendar).safeDaily == 10_800)
}

@Test func savingsSuggestionKeepsTheIncomeAccountFundedOnFutureDates() throws {
    var ledger = Ledger()
    let source = Account(name: "Основной")
    let other = Account(name: "Другой счёт", openingBalance: 700_000)
    let goal = Goal(name: "Ноутбук", target: 200_000)
    ledger.accounts = [source, other]
    ledger.goals = [goal]
    try ledger.add(Plan(kind: .expense, title: "Оплата", amount: 99_000, date: day(4), accountID: source.id))
    try ledger.add(Plan(kind: .income, title: "Другой проект", amount: 110_000, date: day(5), accountID: source.id))
    let entry = Entry(kind: .income, title: "Проект", amount: 100_000, date: day(0), accountID: source.id)
    let suggestion = try #require(ledger.suggestedGoalContribution(for: goal.id, from: entry, now: day(0), days: 7, calendar: testCalendar))
    #expect(suggestion.amount == 1_000)
    try ledger.addIncome(entry, to: goal.id, contribution: suggestion.amount, now: day(0), days: 7, calendar: testCalendar)
    let forecast = ledger.forecast(now: day(0), days: 7, calendar: testCalendar)
    #expect(forecast.days[4].accountBalances[source.id] == 0)
    #expect(forecast.firstAccountShortfall == nil)
}

@Test func savingToAnIncludedAccountPreservesTheDailyLimit() throws {
    let source = Account(name: "Тестовый счёт", openingBalance: 100_000)
    var reserve = Account(name: "Тестовая копилка", isSpendable: false)
    reserve.countsTowardFreeBalanceOverride = true
    let goal = Goal(name: "Тестовая цель", target: 200_000, accountID: reserve.id)
    let receipt = Entry(kind: .income, title: "Тестовый доход", amount: 50_000, date: day(0), accountID: source.id)
    var ledger = Ledger()
    ledger.accounts = [source, reserve]
    ledger.goals = [goal]

    let before = ledger.forecast(now: day(0), days: 5, adding: receipt, calendar: testCalendar)
    #expect(ledger.suggestedGoalContribution(for: goal.id, from: receipt, now: day(0), days: 5, calendar: testCalendar)?.amount == 50_000)
    try ledger.addIncome(receipt, to: goal.id, contribution: 50_000, now: day(0), days: 5, calendar: testCalendar)
    let after = ledger.forecast(now: day(0), days: 5, calendar: testCalendar)
    #expect(after.safeDaily == before.safeDaily)
    #expect(ledger.balances(through: day(0), calendar: testCalendar)[reserve.id] == 50_000)
}

@Test func goalSharesUseExactKopecksAndSurviveEditingAndRestoring() throws {
    var ledger = Ledger()
    let main = Account(name: "Основной", openingBalance: 100_000)
    let reserve = Account(name: "Резерв", isSpendable: false)
    let bills = Account(name: "Счета", isSpendable: false)
    let goal = Goal(name: "Подушка", target: 4_202, accountID: reserve.id)
    ledger.accounts = [main, reserve, bills]
    ledger.goals = [goal]
    let draft = Entry(
        kind: .income, title: "Проект", amount: 10_001, date: day(0), accountID: main.id,
        allocations: [Allocation(accountID: reserve.id, percent: 40), Allocation(accountID: bills.id, percent: 35)]
    )
    let suggestion = try #require(ledger.suggestedGoalContribution(for: goal.id, from: draft, now: day(0), days: 4, calendar: testCalendar))
    #expect(suggestion.amount == 201)
    let recorded = try ledger.addIncome(draft, to: goal.id, contribution: suggestion.amount, now: day(0), days: 4, calendar: testCalendar)
    #expect(recorded.postings == [
        Posting(accountID: reserve.id, amount: 4_202), Posting(accountID: bills.id, amount: 3_500), Posting(accountID: main.id, amount: 2_299)
    ])
    #expect(recorded.postings.reduce(0) { $0 + $1.amount } == draft.amount)
    #expect(ledger.accounts.count == 3)
    #expect(ledger.goalProgress(goal, through: day(0), calendar: testCalendar) == 4_202)

    var restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    try restored.add(Plan(kind: .expense, title: "Платёж", amount: 500_000, date: day(1), accountID: main.id))
    #expect(restored.suggestedGoalContribution(for: goal.id, from: draft, now: day(0), days: 4, calendar: testCalendar)?.amount == 0)
    var edited = recorded
    edited.note = "Уточнение"
    let updated = try restored.addIncome(edited, to: goal.id, contribution: 201, now: day(0), days: 4, calendar: testCalendar)
    #expect(updated.goalContribution == recorded.goalContribution)
    #expect(restored.entries == [edited])
    #expect(restored.goalProgress(goal, through: day(0), calendar: testCalendar) == 4_202)

    try restored.add(draft)
    #expect(restored.entries.first?.goalContribution == nil)
    #expect(restored.goalProgress(goal, through: day(0), calendar: testCalendar) == 4_001)
}
