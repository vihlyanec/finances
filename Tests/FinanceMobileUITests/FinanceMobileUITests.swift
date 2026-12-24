#if targetEnvironment(simulator)
import XCTest

@MainActor
final class FinanceMobileUITests: XCTestCase {
    private func openDemo() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchEnvironment["FINANCES_DATA_FILE"] = "test-\(UUID().uuidString).json"
        app.launch()
        XCTAssertTrue(app.buttons["Добавить операцию"].waitForExistence(timeout: 10))
        return app
    }

    func testSaveWithNumberPadAndEditFromJournal() {
        let app = openDemo()
        app.buttons["Добавить операцию"].tap()
        let amount = app.textFields["Сумма в рублях"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("521")
        let save = app.buttons["Записать операцию"]
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(app.navigationBars["Новая операция"].waitForNonExistence(timeout: 5))

        app.tabBars.buttons["Операции"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "521")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(app.navigationBars["Изменить операцию"].waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "521")
    }

    func testDailyTotalsFollowJournalSearch() {
        let app = openDemo()
        app.tabBars.buttons["Операции"].tap()
        let day = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Расходы' AND label CONTAINS 'Переводы'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        let digits = day.label.filter(\.isNumber)
        XCTAssertTrue(digits.hasSuffix("10005000"), day.label)
        XCTAssertLessThanOrEqual(day.frame.maxX, app.frame.maxX)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Итоги дня"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let search = app.textFields["Поиск по операциям"]
        search.tap()
        search.typeText("кафе")
        XCTAssertTrue(day.waitForNonExistence(timeout: 5))
        let filtered = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Расходы'")).firstMatch
        XCTAssertTrue(filtered.waitForExistence(timeout: 5))
        XCTAssertTrue(filtered.label.filter(\.isNumber).hasSuffix("1000"), filtered.label)
    }

    func testForecastDayAndNewPlan() {
        let app = openDemo()
        let next = app.buttons["Следующий день"].firstMatch
        XCTAssertGreaterThanOrEqual(next.frame.width, 44)
        XCTAssertGreaterThanOrEqual(next.frame.height, 44)
        next.tap()
        XCTAssertTrue(app.buttons["Предыдущий день"].firstMatch.isEnabled)

        app.tabBars.buttons["План"].tap()
        app.buttons["Следующий месяц"].firstMatch.tap()
        app.navigationBars.buttons["Добавить план"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Новый план"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Запланировать"].isHittable)
    }

    func testAccountFormAndGroupSettings() {
        let app = openDemo()
        app.tabBars.buttons["Счета"].tap()
        app.buttons["Новый счёт"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Название"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Сохранить"].isHittable)
        app.navigationBars.buttons["Закрыть"].firstMatch.tap()
        app.buttons["Настроить блок счетов"].tap()
        XCTAssertTrue(app.buttons["Добавить группу"].waitForExistence(timeout: 5))
        app.buttons["Добавить группу"].tap()
        XCTAssertTrue(app.textFields["Название группы"].waitForExistence(timeout: 5))
    }

    func testCancelDeletionKeepsEntry() {
        let app = openDemo()
        app.tabBars.buttons["Операции"].tap()
        let name = "Пример покупки продуктов"
        let details = app.buttons["Действия и подробности «\(name)»"]
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(details.frame.width, 44)
        XCTAssertGreaterThanOrEqual(details.frame.height, 44)
        details.tap()
        app.buttons["Удалить операцию «\(name)»"].tap()
        let cancel = app.alerts.buttons["Отмена"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.exists)
    }
}
#endif
