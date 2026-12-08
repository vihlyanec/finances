import FinanceCore
import Foundation
import Testing

@Test func advisorLearnsFrequentCategoriesFromEachLedger() {
    let cafe = behaviorCategory("Кафе")
    let books = behaviorCategory("Книги")
    let furniture = behaviorCategory("Мебель")
    var first = behaviorLedger(categories: [cafe, books, furniture])
    var second = first
    for week in 1...6 {
        let cafeAmount: Money = week == 1 ? 600_000 : 60_000
        recordBehaviorExpense(cafe, amount: cafeAmount, day: 1 - 7 * week, in: &first)
        recordBehaviorExpense(books, amount: 90_000, day: 2 - 7 * week, in: &second)
    }
    for day in -6 ... -2 {
        recordBehaviorExpense(furniture, amount: 1_000_000, day: day, in: &first)
    }
    for week in 7...8 {
        recordBehaviorExpense(nil, amount: 70_000, day: 1 - 7 * week, in: &first)
    }

    let firstProfile = first.advisorBehavior(asOf: behaviorDate(2), calendar: behaviorCalendar)
    let secondProfile = second.advisorBehavior(asOf: behaviorDate(2), calendar: behaviorCalendar)
    #expect(firstProfile.contains("\"Кафе\""))
    #expect(firstProfile.contains("в 6 из 8 недель"))
    #expect(firstProfile.contains("медиана операции"))
    #expect(normalizedBehavior(firstProfile).contains("600 ₽"))
    #expect(!firstProfile.contains("\"Книги\""))
    #expect(!firstProfile.contains("\"Мебель\""))
    #expect(!firstProfile.contains("Изменения по категориям"))
    #expect(secondProfile.contains("\"Книги\""))
    #expect(secondProfile.contains("в 6 из 8 недель"))
    #expect(!secondProfile.contains("\"Кафе\""))
}

@Test func advisorBehaviorUsesOnlyCompletedComparableWeeks() {
    let cafe = behaviorCategory("Кафе")
    var book = behaviorLedger(categories: [cafe])
    for week in 1...8 {
        recordBehaviorExpense(cafe, amount: week <= 4 ? 160_000 : 40_000, day: -7 * week, in: &book)
        recordBehaviorExpense(nil, amount: 70_000, day: 1 - 7 * week, in: &book)
    }
    let profile = book.advisorBehavior(asOf: behaviorDate(2), calendar: behaviorCalendar)
    let normalized = normalizedBehavior(profile)
    #expect(profile.contains("в 8 из 8 недель"))
    #expect(normalized.contains("\"Кафе\" — 1 600 ₽ → 6 400 ₽ (+4 800 ₽)"))
    #expect(normalized.contains("9 200 ₽"))
    #expect(!profile.contains("Без категории"))

    // The historical anchor excludes the current partial week, future entries and the ninth week.
    for day in [-57, 0, 3] {
        recordBehaviorExpense(cafe, amount: 8_000_000, day: day, in: &book)
    }
    #expect(book.advisorBehavior(asOf: behaviorDate(2), calendar: behaviorCalendar) == profile)
}

@Test func advisorBehaviorRequiresRecordedSpendingAcrossWeeks() {
    let food = behaviorCategory("Продукты")
    var book = behaviorLedger(categories: [food])
    for day in -6 ... -2 {
        recordBehaviorExpense(food, amount: 400_000, day: day, in: &book)
    }
    let sparse = book.advisorBehavior(asOf: behaviorDate(2), calendar: behaviorCalendar)
    #expect(sparse.contains("Пока мало истории"))
    #expect(!sparse.contains("\"Продукты\""))

    let account = book.accounts[0].id
    for week in 2...8 {
        for kind in [EntryKind.income, .transfer, .adjustment, .debtOut, .interest] {
            book.entries.append(Entry(kind: kind, title: "Служебное движение", amount: 1_000_000,
                                      date: behaviorDate(1 - 7 * week), accountID: account))
        }
    }
    #expect(book.advisorBehavior(asOf: behaviorDate(2), calendar: behaviorCalendar) == sparse)
}

@Test func advisorContextIncludesRecomputedBehaviorWithoutOperationDetails() {
    let food = behaviorCategory("Продукты")
    var book = behaviorLedger(categories: [food])
    for week in 1...6 {
        recordBehaviorExpense(food, amount: 120_000, day: 1 - 7 * week, in: &book)
    }

    let asOf = behaviorDate(2)
    let original = book
    let profile = book.advisorBehavior(asOf: asOf, calendar: behaviorCalendar)
    let context = book.advisorContext(asOf: asOf, purchaseAmount: nil, calendar: behaviorCalendar)
    #expect(context.contains(profile))
    for privateDetail in ["Частное название счёта", "Частное название операции", "Частная заметка"] {
        #expect(!context.contains(privateDetail))
    }
    #expect(book == original)

    book.entries.removeLast(2)
    let updated = book.advisorBehavior(asOf: asOf, calendar: behaviorCalendar)
    #expect(!updated.contains("\"Продукты\""))
    #expect(updated.contains("Пока мало истории"))
}

private let behaviorCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.firstWeekday = 2
    return calendar
}()

private func behaviorDate(_ day: Int) -> Date {
    let monday = behaviorCalendar.date(from: DateComponents(year: 2026, month: 12, day: 7))!
    return behaviorCalendar.date(byAdding: .day, value: day, to: monday)!
}

private func behaviorCategory(_ name: String) -> FinanceCore.Category {
    FinanceCore.Category(name: name, kind: .expense, icon: "tag", color: "neutral")
}

private func behaviorLedger(categories: [FinanceCore.Category]) -> Ledger {
    var book = Ledger()
    book.accounts = [Account(name: "Частное название счёта", openingBalance: 2_000_000)]
    book.categories = categories
    return book
}

private func recordBehaviorExpense(_ category: FinanceCore.Category?, amount: Money, day: Int, in book: inout Ledger) {
    book.entries.append(Entry(
        kind: .expense, title: "Частное название операции", amount: amount, date: behaviorDate(day),
        accountID: book.accounts[0].id, categoryID: category?.id, note: "Частная заметка"
    ))
}

private func normalizedBehavior(_ text: String) -> String {
    String(text.map { $0.isWhitespace ? " " : $0 })
}
