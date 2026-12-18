import FinanceCore
import Foundation
import Testing

private let quickEntryCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 10_800)!
    return calendar
}()

private func quickDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
    quickEntryCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private let quickToday = quickDate(2026, 12, 7, hour: 21)

private func parseQuickEntry(
    _ text: String, finalize: Bool = false, completeTrailingToken: Bool = false
) -> QuickEntryParseResult {
    QuickEntryParser.parse(
        text, now: quickToday, calendar: quickEntryCalendar,
        finalize: finalize, completeTrailingToken: completeTrailingToken
    )
}

@Test func russianRelativeDatesAreRemovedWithTheirLocalDay() {
    let tokens = ["позавчера", "вчера", "сегодня", "Завтра", "послезавтра"]
    for (index, token) in tokens.enumerated() {
        let parsed = parseQuickEntry("продукты \(token) ")
        #expect(parsed.date == quickDate(2026, 12, 5 + index))
        #expect(parsed.text == "продукты ")
    }
}

@Test func russianAbsoluteDatesSupportOrdinalAndNumericForms() {
    for phrase in ["седьмого дек", "седьмое декабря", "седьмого двенадцатого", "7-го дек.", "7.12", "07.12.2026", "07/12/26"] {
        let parsed = parseQuickEntry("продукты \(phrase)", finalize: true)
        #expect(parsed.date == quickDate(2026, 12, 7))
        #expect(parsed.text == "продукты")
        #expect(parsed.amount == nil)
    }
    let composite = parseQuickEntry("Электричество двадцать седьмого декабря 2026 г.", finalize: true)
    #expect(composite.date == quickDate(2026, 12, 27))
    #expect(composite.text == "Электричество")
    let nextYear = parseQuickEntry("платёж второго янв", finalize: true)
    #expect(nextYear.date == quickDate(2027, 1, 2))
}

@Test func theActiveWordIsPreservedUntilItsBoundaryOrCompletion() {
    let unfinished = parseQuickEntry("расход продукты седьмого дек")
    #expect(unfinished.kind == .expense)
    #expect(unfinished.date == nil)
    #expect(unfinished.text == "продукты седьмого дек")

    let paused = parseQuickEntry("продукты 1200 сегодня", completeTrailingToken: true)
    #expect(paused.date == quickDate(2026, 12, 7))
    #expect(paused.amount == 120_000)
    #expect(paused.text == "продукты 1200 ")

    let ordinaryWords = parseQuickEntry("доходность магазина и меню завтрака ", finalize: false)
    #expect(ordinaryWords.kind == nil)
    #expect(ordinaryWords.date == nil)
    #expect(ordinaryWords.text == "доходность магазина и меню завтрака ")
}

@Test func moneyAndCategoryQueryHaveIndependentLifetimes() {
    let text = "Доход перевод 12\u{202F}500,7 ₽ вчера !Оплата работы"
    let live = parseQuickEntry(text)
    #expect(live.kind == .income)
    #expect(live.date == quickDate(2026, 12, 6))
    #expect(live.amount == 1_250_070)
    #expect(live.categoryQuery == "Оплата работы")
    #expect(live.text == "перевод 12\u{202F}500,7 ₽ !Оплата работы")

    let saved = parseQuickEntry(text, finalize: true)
    #expect(saved.amount == 1_250_070)
    #expect(saved.text == "перевод !Оплата работы")
    #expect(parseQuickEntry("кофе !").categoryQuery == "")
    #expect(parseQuickEntry("кофе").categoryQuery == nil)
}

@Test func invalidCalendarDatesDoNotBecomeAccidentalAmounts() {
    let invalid = parseQuickEntry("платёж 31.02.2026", finalize: true)
    #expect(invalid.date == nil)
    #expect(invalid.amount == nil)
    #expect(invalid.text == "платёж 31.02.2026")

    let decimal = parseQuickEntry("кофе 7.12 ₽", finalize: true)
    #expect(decimal.date == nil)
    #expect(decimal.amount == 712)
    #expect(decimal.text == "кофе")

    let both = parseQuickEntry("кофе 7.12 320,50 руб.", finalize: true)
    #expect(both.date == quickDate(2026, 12, 7))
    #expect(both.amount == 32_050)
    #expect(both.text == "кофе")
}

@Test func laterDirectivesReplaceEarlierOnesWithoutLeavingCommandsBehind() {
    let parsed = parseQuickEntry("расход продукты вчера доход сегодня ", finalize: false)
    #expect(parsed.kind == .income)
    #expect(parsed.date == quickDate(2026, 12, 7))
    #expect(parsed.text == "продукты ")
    #expect(parseQuickEntry(parsed.text, finalize: true).date == nil)

    let overlappingDates = parseQuickEntry("продукты 7-12 декабря", finalize: true)
    #expect(overlappingDates.date == quickDate(2026, 12, 12))
    #expect(overlappingDates.text == "продукты")
}

@Test func explicitAmountAndMultiplePickersKeepSeparateQueries() {
    let text = "доход 7.12 !Проекты /Основной счёт =1 200,50"
    let parsed = parseQuickEntry(text, finalize: true)
    #expect(parsed.kind == .income)
    #expect(parsed.date == quickDate(2026, 12, 7))
    #expect(parsed.categoryQuery == "Проекты")
    #expect(parsed.accountQuery == "Основной счёт")
    #expect(parsed.amountQuery == "1 200,50")
    #expect(parsed.amount == 120_050)
    #expect(parsed.activeCommand == .amount)
    #expect(parsed.title.isEmpty)
    #expect(parsed.removingCommand(.category) == "/Основной счёт =1 200,50")
    #expect(parsed.removingCommand(.account) == "!Проекты =1 200,50")
    #expect(parsed.removingCommand(.amount) == "!Проекты /Основной счёт")
}

@Test func slashDatesAndTransfersKeepTheAccountCommandUnambiguous() {
    let parsed = parseQuickEntry("перевод Аренда 7/12/2026 /Резерв", finalize: true)
    #expect(parsed.kind == .transfer)
    #expect(parsed.date == quickDate(2026, 12, 7))
    #expect(parsed.title == "Аренда")
    #expect(parsed.accountQuery == "Резерв")
    #expect(parsed.activeCommand == .account)
    #expect(parseQuickEntry("перевод 7/").activeCommand == nil)
    #expect(parseQuickEntry("перевод 7/12/").activeCommand == nil)
    #expect(parseQuickEntry("перевод /").accountQuery == "")
}

@Test func currencyDecimalsAfterAnEqualsSignCannotBecomeDates() {
    for phrase in ["долг Виктор =7.12 завтра /Резерв", "долг Виктор /Резерв завтра =7.12"] {
        let parsed = parseQuickEntry(phrase, finalize: true)
        #expect(parsed.kind == .debtIn)
        #expect(parsed.title == "Виктор")
        #expect(parsed.date == quickDate(2026, 12, 8))
        #expect(parsed.amount == 712)
        #expect(parsed.accountQuery == "Резерв")
    }
}

@Test func invalidOrIncompleteExplicitMoneyDoesNotFallBackToOtherNumbers() {
    for amount in ["", "-50", "0", "25,999", "7/13", "50 рубляслово", "9223372036854775807"] {
        let parsed = parseQuickEntry("продукты 900 =\(amount)", finalize: true)
        #expect(parsed.title == "продукты 900")
        #expect(parsed.amount == nil, "Некорректная сумма \(amount)")
        #expect(parsed.amountQuery != nil)
    }
}

@Test func pickerQueriesRetainKindsInCategoryAndAccountNames() {
    let parsed = parseQuickEntry("доход Клиент 300 !Прочий доход /Вклад 1234", finalize: true)
    #expect(parsed.kind == .income)
    #expect(parsed.title == "Клиент")
    #expect(parsed.amount == 30_000)
    #expect(parsed.categoryQuery == "Прочий доход")
    #expect(parsed.accountQuery == "Вклад 1234")
    #expect(parsed.activeCommand == .account)
}

@Test func recognizingMetadataPreservesTheSeparatorAfterTheAmount() {
    for phrase in ["1200 12 декабря", "1200 перевод", "1200 12 декабря перевод", "1200 перевод "] {
        let parsed = parseQuickEntry(phrase, completeTrailingToken: true)
        #expect(parsed.amount == 120_000)
        #expect(parsed.text == "1200 ")
    }
    let explicit = parseQuickEntry("=850 12 декабря", completeTrailingToken: true)
    #expect(explicit.date == quickDate(2026, 12, 12))
    #expect(explicit.amount == 85_000)
    #expect(explicit.text == "=850 ")

    let transfer = parseQuickEntry("=850 перевод 12 декабря", completeTrailingToken: true)
    #expect(transfer.kind == .transfer)
    #expect(transfer.date == quickDate(2026, 12, 12))
    #expect(transfer.amount == 85_000)
    #expect(transfer.text == "=850 ")
}

@Test func choosingAnInlineSuggestionLeavesSpaceForContinuedTyping() {
    let category = parseQuickEntry("1200 !Книги и журналы")
    #expect(category.categoryQuery == "Книги и журналы")
    #expect(category.removingCommand(.category, preservingTrailingSpace: true) == "1200 ")
    #expect(category.removingCommand(.category) == "1200")

    let account = parseQuickEntry("=850 /Резерв")
    #expect(account.removingCommand(.account, preservingTrailingSpace: true) == "=850 ")
    let categoryOnly = parseQuickEntry("!Книги")
    #expect(categoryOnly.removingCommand(.category, preservingTrailingSpace: true).isEmpty)
}

@Test func standaloneDateTextAfterCategoryMarkerCanBeTheCategoryName() {
    let category = parseQuickEntry("850 !12 декабря", completeTrailingToken: true)
    #expect(category.categoryQuery == "12 декабря")
    #expect(category.date == nil)
    #expect(category.amount == 85_000)
    #expect(category.text == "850 !12 декабря")
}

@Test(arguments: ["Dixie 500 продукты", "Dixie =500 продукты", "Dixie =500, продукты", "Dixie 500 ₽ ПрОдУкТы"])
func naturalEntrySeparatesKnownCategoryFromTheMerchant(input: String) {
    let groceries = Category(name: "Продукты", kind: .expense, icon: "cart", color: "green")
    let parsed = QuickEntryParser.parseNatural(input, categories: [groceries], accounts: [])
    #expect(parsed.title == "Dixie")
    #expect(parsed.amount == 50_000)
    #expect(parsed.categoryID == groceries.id)
    #expect(parsed.kind == nil)
    #expect(!parsed.hasAmbiguousAmount)
}

@Test func naturalEntryKeepsMerchantAloneAndOnlyMatchesAnAccountAfterACue() {
    let card = Account(name: "Карта 1234")
    let parsed = QuickEntryParser.parseNatural("Яндекс 500", categories: [], accounts: [card])
    #expect(parsed.title == "Яндекс")
    #expect(parsed.amount == 50_000)
    #expect(parsed.categoryID == nil)
    #expect(parsed.accountID == nil)

    let account = QuickEntryParser.parseNatural("Яндекс 500 со счета Карта 1234", categories: [], accounts: [card])
    #expect(account.title == "Яндекс")
    #expect(account.amount == 50_000)
    #expect(account.accountID == card.id)

    let noAmount = QuickEntryParser.parseNatural("Яндекс со счёта Карта 1234", categories: [], accounts: [card])
    #expect(noAmount.amount == nil)
    #expect(noAmount.accountID == card.id)
}

@Test func naturalTransferUpdatesBothAccountsAndAmountAsThePhraseChanges() {
    let source = Account(name: "Обязательные платежи")
    let destination = Account(name: "Яндекс")
    let accounts = [source, destination]
    let phrase = "перевод с обязательных на яндекс"
    let previews: [(String, Money?, Date?)] = [
        ("", nil, nil), (" 5", 500, nil), (" 50", 5_000, nil), (" 500", 50_000, nil),
        (" 500 сегодня", 50_000, quickDate(2026, 12, 7)),
        (" 550 вчера", 55_000, quickDate(2026, 12, 6))
    ]
    for (suffix, amount, date) in previews {
        let parsed = QuickEntryParser.parseNatural(
            phrase + suffix, categories: [], accounts: accounts, now: quickToday, calendar: quickEntryCalendar
        )
        #expect(parsed.kind == .transfer)
        #expect(parsed.accountID == source.id)
        #expect(parsed.destinationAccountID == destination.id)
        #expect(parsed.amount == amount)
        #expect(parsed.date == date)
        #expect(parsed.requiresSourceAccount)
    }
}

@Test func naturalTransferLeavesAmbiguousOrMissingAccountNamesUnselected() {
    let source = Account(name: "Обязательные платежи")
    let otherSource = Account(name: "Обязательные расходы")
    let destination = Account(name: "Яндекс")
    let duplicateDestination = Account(name: "Яндекс")
    let accounts = [source, otherSource, destination, duplicateDestination]
    let ambiguous = QuickEntryParser.parseNatural(
        "перевод с обязательных на яндекс 500", categories: [], accounts: accounts
    )
    #expect(ambiguous.accountID == nil)
    #expect(ambiguous.destinationAccountID == nil)
    #expect(ambiguous.amount == 50_000)

    let unfinished = QuickEntryParser.parseNatural(
        "перевод с обязательных платежей на Янд", categories: [], accounts: [source, destination]
    )
    #expect(unfinished.accountID == source.id)
    #expect(unfinished.destinationAccountID == nil)
}

@Test func naturalTransferDoesNotTreatAccountNumberAsTheAmount() {
    let source = Account(name: "Карта 456")
    let destination = Account(name: "Карта 123")
    let other = Account(name: "Карта")
    let accounts = [other, source, destination]
    let phrase = "перевод с карты 456 на карту 123"
    let noAmount = QuickEntryParser.parseNatural(phrase, categories: [], accounts: accounts)
    #expect(noAmount.accountID == source.id)
    #expect(noAmount.destinationAccountID == destination.id)
    #expect(noAmount.amount == nil)

    let withAmount = QuickEntryParser.parseNatural(phrase + " 1 500,25", categories: [], accounts: accounts)
    #expect(withAmount.destinationAccountID == destination.id)
    #expect(withAmount.amount == 150_025)
}

@Test func naturalEntryDistinguishesAnUnknownNamedAccountFromAnUnspecifiedAccount() {
    let account = Account(name: "Карта")
    let ordinary = QuickEntryParser.parseNatural("Кофе 500", categories: [], accounts: [account])
    #expect(!ordinary.requiresSourceAccount)

    let named = QuickEntryParser.parseNatural("Кофе 500 со счёта Резерв", categories: [], accounts: [account])
    #expect(named.requiresSourceAccount)
    #expect(named.accountID == nil)
}

@Test func naturalEntryAvoidsChoosingBetweenIndependentAmounts() {
    let coffee = Category(name: "Кофе", kind: .expense, icon: "cup.and.saucer", color: "brown")
    let many = QuickEntryParser.parseNatural("500 продукты, 200 кофе", categories: [coffee], accounts: [])
    #expect(many.amount == nil)
    #expect(many.categoryID == nil)
    #expect(many.hasAmbiguousAmount)

    let dated = QuickEntryParser.parseNatural(
        "1 500 кофе 7/12/2026", categories: [coffee], accounts: [], now: quickDate(2026, 12, 7), calendar: quickEntryCalendar
    )
    #expect(dated.amount == 150_000)
    #expect(dated.categoryID == coffee.id)
    #expect(dated.date == quickDate(2026, 12, 7))
    #expect(!dated.hasAmbiguousAmount)
}

@Test func previewAmountRequiresOnePositiveRubleValue() {
    #expect(QuickEntryParser.parseAmount(" 1 500,25 ₽ ") == 150_025)
    #expect(QuickEntryParser.parseAmount("0") == nil)
    #expect(QuickEntryParser.parseAmount("-5") == nil)
    #expect(QuickEntryParser.parseAmount("500 продукты") == nil)
    #expect(QuickEntryParser.parseAmount("10,001") == nil)
}

@Test func naturalEntryRecognizesAnAmountWithAThousandOrMillionSuffix() {
    let groceries = Category(name: "Продукты", kind: .expense, icon: "cart", color: "green")
    for input in ["Яндекс 2 тысячи", "Яндекс =2 тыс.", "Яндекс 2 тысячи рублей"] {
        let parsed = QuickEntryParser.parseNatural(input, categories: [], accounts: [])
        #expect(parsed.title == "Яндекс")
        #expect(parsed.amount == 200_000)
    }

    let dated = QuickEntryParser.parseNatural(
        "Dixie 2.5 тыс. продукты вчера", categories: [groceries], accounts: [],
        now: quickToday, calendar: quickEntryCalendar
    )
    #expect(dated.title == "Dixie")
    #expect(dated.amount == 250_000)
    #expect(dated.date == quickDate(2026, 12, 6))
    #expect(dated.categoryID == groceries.id)
    #expect(QuickEntryParser.parseAmount("1,25 млн ₽") == 125_000_000)
    #expect(QuickEntryParser.parseAmount("2 миллиона") == 200_000_000)
}

@Test func naturalEntryDoesNotUseTheUnscaledValueWhenTheFullAmountIsTooLarge() {
    #expect(QuickEntryParser.parseAmount("10 000 000 млн") == 1_000_000_000_000_000)
    #expect(QuickEntryParser.parseAmount("10 000 001 млн") == nil)

    let tooLarge = QuickEntryParser.parseNatural("Яндекс 10 000 001 млн", categories: [], accounts: [])
    #expect(tooLarge.amount == nil)

    let ambiguous = QuickEntryParser.parseNatural(
        "Яндекс 10 000 001 млн, 200 кофе", categories: [], accounts: []
    )
    #expect(ambiguous.amount == nil)
    #expect(ambiguous.hasAmbiguousAmount)
}
