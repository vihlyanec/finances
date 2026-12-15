import FinanceCore
import Foundation
import Testing

private let goalDate = Date(timeIntervalSince1970: 1_800_000_000)

@Test func aNewGoalIsAnAccountThatCanFundAnExpenseAndATransfer() throws {
    let checking = Account(name: "Основной", openingBalance: 80_000)
    var book = Ledger()
    book.accounts = [checking]
    let goalID = UUID()
    let id = try book.saveGoal(Goal(id: goalID, name: "Отпуск", target: 100_000, saved: 30_000))
    let goal = try #require(book.goals.first)
    let wallet = try #require(book.goalSpendingAccount(for: goal))
    #expect(wallet.id == id)
    #expect(wallet.openingBalance == 30_000)
    #expect(!wallet.countsTowardFreeBalance)
    #expect(goal.saved == 0)
    #expect(book.forecast(now: goalDate, days: 1).startingBalance == 80_000)

    try book.add(Entry(kind: .expense, title: "Билет", amount: 10_000, date: goalDate, accountID: id))
    try book.add(Entry(kind: .transfer, title: "Возврат в основной", amount: 5_000, date: goalDate,
                       accountID: id, destinationID: checking.id))
    #expect(book.goalProgress(goal, through: goalDate) == 15_000)
    #expect(book.balance(for: checking.id, through: goalDate) == 85_000)
    #expect(try book.ensureGoalAccount(goalID) == id)
    #expect(book.accounts.count == 2)

    var edited = goal
    edited.name = "Летний отпуск"
    edited.target = 120_000
    edited.saved = 90_000
    #expect(try book.saveGoal(edited, expecting: goal) == id)
    #expect(book.goals.first?.saved == 0)
    #expect(book.goalProgress(try #require(book.goals.first), through: goalDate) == 15_000)
    let updatedGoal = try #require(book.goals.first)
    var renamedWallet = try #require(book.goalSpendingAccount(for: updatedGoal))
    #expect(renamedWallet.name == "Цель · Летний отпуск")

    renamedWallet.name = "Моя копилка"
    book.updateAccount(renamedWallet, through: goalDate)
    edited = updatedGoal
    edited.name = "Путешествие"
    try book.saveGoal(edited, expecting: updatedGoal)
    #expect(book.goalSpendingAccount(for: edited)?.name == "Моя копилка")
}

@Test func linkedGoalsKeepTheirAccountsAndExistingSavingsStayCountedOnce() throws {
    let bank = Account(name: "Копилка", openingBalance: 40_000, isSpendable: false)
    let dedicated = Account(name: "Цель · Книги", openingBalance: 10_000, isSpendable: false)
    let overdraft = Account(name: "Цель · Сад", openingBalance: -5_000, isSpendable: false)
    let linked = Goal(name: "Поездка", target: 90_000, saved: 20_000, accountID: bank.id)
    let manual = Goal(name: "Книги", target: 70_000, saved: 15_000, savingsAccountID: dedicated.id)
    let negative = Goal(name: "Сад", target: 80_000, saved: 12_000, savingsAccountID: overdraft.id)
    var book = Ledger()
    book.accounts = [bank, dedicated, overdraft]
    book.goals = [linked, manual, negative]
    let before = book.goals.map { book.goalProgress($0, through: goalDate) }

    book.materializeGoalAccounts()
    let migrated = book
    book.materializeGoalAccounts()
    #expect(book == migrated)
    #expect(book.goals.map { book.goalProgress($0, through: goalDate) } == before)
    #expect(book.accounts.count == 3)
    #expect(book.accounts.first == bank)
    #expect(book.accounts.last == overdraft)
    #expect(book.accounts.first { $0.id == dedicated.id }?.openingBalance == 25_000)
    #expect(book.goalSpendingAccount(for: linked)?.id == bank.id)
    #expect(book.entries.isEmpty)
}

@Test func materializingTheSameGoalOfflineDoesNotDuplicateItsBalance() throws {
    let checking = Account(name: "Основной")
    let goal = Goal(name: "Копилка", target: 80_000, saved: 20_000)
    var baseline = Ledger()
    baseline.accounts = [checking]
    baseline.goals = [goal]
    var local = baseline
    var remote = baseline
    local.materializeGoalAccounts()
    remote.materializeGoalAccounts()
    let id = try #require(local.goals.first?.savingsAccountID)
    #expect(remote.goals.first?.savingsAccountID == id)
    try local.add(Entry(kind: .expense, title: "Покупка", amount: 5_000, date: goalDate, accountID: id))
    try remote.add(Entry(kind: .income, title: "Доход", amount: 10_000, date: goalDate, accountID: checking.id))

    let merged = try Ledger.reconcilingSync(local: local, remote: remote, baseline: baseline)
    #expect(merged.accounts.count == 2)
    #expect(merged.goalProgress(try #require(merged.goals.first), through: goalDate) == 15_000)
    #expect(merged.balance(for: checking.id, through: goalDate) == 10_000)
}
