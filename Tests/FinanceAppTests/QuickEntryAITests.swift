@testable import FinanceApp
import FinanceCore
import Foundation
import Testing

private let quickAICalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
    return calendar
}()

private let quickAIToday = quickAICalendar.date(from: DateComponents(year: 2026, month: 12, day: 18))!

private func quickAIContext(
    _ text: String, accounts: [Account] = [], categories: [FinanceCore.Category] = []
) -> QuickEntryAIContext {
    QuickEntryAIContext(text: text, accounts: accounts, categories: categories, today: quickAIToday, calendar: quickAICalendar)
}

@Test func quickEntryRequestListsOnlyMentionedAccountNamesAndNoLedgerIDsOrBalances() throws {
    let card = Account(name: "Альфа", openingBalance: 915_873)
    let unrelated = Account(name: "Другая карта", openingBalance: 181_735)
    let grocery = FinanceCore.Category(name: "Продукты", kind: .expense, icon: "cart", color: "blue")
    let context = quickAIContext("Dixie 500 продукты с Альфы", accounts: [unrelated, card], categories: [grocery])
    let input = try context.message().text
    let payload = try #require(try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
    let accounts = try #require(payload["accounts"] as? [[String: String]])
    #expect(accounts == [["ref": "a0", "name": card.name]])
    #expect(payload["today"] as? String == "2026-12-18")
    #expect(!input.contains(card.id.uuidString))
    #expect(!input.contains(grocery.id.uuidString))
    #expect(!input.contains("915873"))
    #expect(!input.contains(unrelated.name))
}

@Test func quickEntryPreviewKeepsMerchantNamesAndMapsOnlyOfferedReferences() throws {
    let recognized = Account(name: "Альфа")
    let grocery = FinanceCore.Category(name: "Продукты", kind: .expense, icon: "cart", color: "blue")
    let context = quickAIContext("Dixie равно 500 продукты с Альфы", accounts: [recognized], categories: [grocery])
    let dixie = try context.decode(#"{"kind":"expense","title":"Dixie","amountKopecks":50000,"amountText":"500","account":"a0","category":"c0"}"#)
    #expect(dixie.kind == .expense)
    #expect(dixie.title == "Dixie")
    #expect(dixie.amount == 50_000)
    #expect(dixie.accountID == recognized.id)
    #expect(dixie.categoryID == grocery.id)
    #expect(dixie.date == nil)

    let yandex = try quickAIContext("Яндекс 720").decode(#"{"kind":"expense","title":"Яндекс","amountKopecks":72000}"#)
    #expect(yandex.title == "Яндекс")
    #expect(yandex.amount == 72_000)
    #expect(yandex.categoryID == nil)
}

@Test func quickEntryPreviewAcceptsSpokenAmountsAndNoGuessesForMissingAmount() throws {
    let spoken = try quickAIContext("Продукты полторы тысячи вчера").decode(
        #"{"kind":"expense","title":"Продукты","amountKopecks":150000,"amountText":"полторы тысячи","date":"2026-12-17"}"#
    )
    #expect(spoken.amount == 150_000)
    #expect(spoken.date == quickAICalendar.date(byAdding: .day, value: -1, to: quickAIToday))

    let partial = try quickAIContext("Продукты").decode(#"{"kind":"expense","title":"Продукты"}"#)
    #expect(partial.amount == nil)
}

@Test(arguments: [
    #"{"kind":"adjustment","amountKopecks":50000}"#,
    #"{"kind":"expense","amountKopecks":0}"#,
    #"{"kind":"expense","amountKopecks":55000,"amountText":"500"}"#,
    #"{"kind":"expense","amountKopecks":5000,"amountText":"50"}"#,
    #"{"kind":"expense","amountKopecks":50000,"account":"a7"}"#,
    #"{"kind":"income","amountKopecks":50000,"category":"c0"}"#,
    #"{"kind":"expense","amountKopecks":50000,"date":"2026-02-30"}"#,
    #"{"kind":"expense","amountKopecks":50000,"category":"c0","save":true}"#,
    #"{"kind":null,"title":null,"amountKopecks":null}"#,
])
func quickEntryRejectsInvalidModelDrafts(_ response: String) throws {
    let grocery = FinanceCore.Category(name: "Продукты", kind: .expense, icon: "cart", color: "blue")
    let context = quickAIContext("Dixie 500 продукты", categories: [grocery])
    #expect(throws: (any Error).self) { try context.decode(response) }
}
