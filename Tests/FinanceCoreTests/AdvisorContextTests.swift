import FinanceCore
import Foundation
import Testing

@Test func advisorParsesSingleImmediateRublePurchase() {
    #expect(AdvisorPurchase.amount(in: "Могу ли я купить новый телефон за 70 000?") == 7_000_000)
    #expect(AdvisorPurchase.amount(in: "Могу я купить iPhone 16 Pro за 70 000 руб.?") == 7_000_000)
    #expect(AdvisorPurchase.amount(in: "Можно купить телефон за 70 тысяч?") == 7_000_000)
    #expect(AdvisorPurchase.amount(in: "Могу потратить 70,5к?") == 7_050_000)
    #expect(AdvisorPurchase.amount(in: "Покупка за 999,01 ₽.") == 99_901)
    #expect(AdvisorPurchase.amount(in: "Могу ли купить iPhone 16?") == nil)
    #expect(AdvisorPurchase.amount(in: "Купить за 70 000 или 65 000?") == nil)
    #expect(AdvisorPurchase.amount(in: "Могу ли купить за 70 000 в рассрочку?") == nil)
    #expect(AdvisorPurchase.amount(in: "Можно потратить 70 000 через месяц?") == nil)
    #expect(AdvisorPurchase.amount(in: "Сколько могу потратить в день, если у меня 70 000 ₽?") == nil)
    #expect(AdvisorPurchase.amount(in: "Можно купить за $750?") == nil)
}

@Test func advisorAcceptsAnEllipticalPriceOnlyAfterAPurchaseQuestion() {
    let purchase = "Могу ли я купить телефон за 70 000?"
    #expect(AdvisorPurchase.amount(in: "А если за 65 000?", following: purchase) == 6_500_000)
    #expect(AdvisorPurchase.amount(in: "А за 65 тыс. ₽?", following: purchase) == 6_500_000)
    #expect(AdvisorPurchase.amount(in: "А если за 65 000?") == nil)
    #expect(AdvisorPurchase.amount(in: "А если за 65 000?", following: "Сколько я потратил?") == nil)
    #expect(AdvisorPurchase.amount(in: "А если за 65 000 продам старый?", following: purchase) == nil)
}

@Test func advisorSimulatesPurchaseOnAccountWithRoomForKnownBills() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))!
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
    let primary = Account(name: "Личный счёт А", openingBalance: 9_000_000)
    let secondary = Account(name: "Личный счёт Б", openingBalance: 7_500_000)
    let savings = Account(name: "Личный резерв", openingBalance: 20_000_000, isSpendable: false)
    let food = Category(name: "Продукты", kind: .expense, icon: "cart", color: "neutral")
    var ledger = Ledger()
    ledger.accounts = [primary, secondary, savings]
    ledger.categories = [food]
    try ledger.add(Entry(
        kind: .expense, title: "Частное название операции", amount: 25_000, date: today,
        accountID: primary.id, categoryID: food.id, note: "Частная заметка"
    ))
    try ledger.add(Plan(kind: .expense, title: "Первый платёж", amount: 8_000_000, date: tomorrow, accountID: primary.id))
    try ledger.add(Plan(kind: .expense, title: "Второй платёж", amount: 500_000, date: tomorrow, accountID: secondary.id))
    let original = ledger

    let context = normalizeSpace(ledger.advisorContext(asOf: today, purchaseAmount: 7_000_000, calendar: calendar))
    #expect(context.contains("Положительные остатки на остальных счетах 200 000 ₽"))
    #expect(context.contains("\"Продукты\" 250 ₽"))
    #expect(context.contains("Сразу после покупки доступно 94 750 ₽, на счёте оплаты 5 000 ₽"))
    #expect(context.contains("На выбранном счёте оплаты минуса по прогнозу нет"))
    #expect(!context.contains("Личный счёт"))
    #expect(!context.contains("Частная заметка"))
    #expect(!context.contains("Частное название операции"))
    #expect(ledger == original)
}

@Test func advisorSeparatesSplitFundingFromProtectedSavings() {
    var ledger = Ledger()
    ledger.accounts = [
        Account(name: "Счёт 1", openingBalance: 4_000_000),
        Account(name: "Счёт 2", openingBalance: 4_000_000),
        Account(name: "Резерв", openingBalance: 20_000_000, isSpendable: false)
    ]
    let today = Date()
    let split = ledger.advisorContext(asOf: today, purchaseAmount: 7_000_000)
    #expect(split.contains("переводы между счетами или разбивку платежа"))
    let tooLarge = normalizeSpace(ledger.advisorContext(asOf: today, purchaseAmount: 9_000_000))
    #expect(tooLarge.contains("Доступных сейчас денег не хватает на 10 000 ₽"))
}

@Test func advisorCountsOptedInSavingsWithoutUsingThemAsThePaymentAccount() {
    var spending = Account(name: "Тестовый расходный счёт", openingBalance: 1_000_000)
    spending.countsTowardFreeBalanceOverride = false
    var reserve = Account(name: "Тестовая копилка", openingBalance: 900_000, isSpendable: false)
    reserve.countsTowardFreeBalanceOverride = true
    var ledger = Ledger()
    ledger.accounts = [spending, reserve]

    let context = normalizeSpace(ledger.advisorContext(asOf: Date(), purchaseAmount: 500_000))
    #expect(context.contains("Доступно сейчас с учётом минусов на всех счетах 9 000 ₽"))
    #expect(context.contains("Сумма доступна по общему остатку"))
    #expect(!context.contains("Сразу после покупки"))
}

private func normalizeSpace(_ value: String) -> String {
    value.map { $0.isWhitespace ? " " : $0 }.reduce(into: "") { $0.append($1) }
}
