import FinanceCore
import Foundation
import Testing

@Test func statementPartialRetryPreservesIdenticalRowsAndEditedEntries() throws {
    var ledger = Ledger()
    let account = Account(name: "Текущий счёт")
    ledger.accounts = [account]
    let date = statementTestDate()
    let rows = [
        statementTestRow(3, on: date, sourceExcerpt: "Фрагмент только для проверки"),
        statementTestRow(4, on: date)
    ]
    let fingerprint = "statement-a"
    let first = try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: fingerprint, selectedIndexes: [3], through: date
    )
    #expect(first == 1)
    #expect(ledger.statementDuplicateIndexes(rows: rows, accountID: account.id, sourceFingerprint: fingerprint) == [3])
    let second = try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: fingerprint, selectedIndexes: [4], through: date
    )
    #expect(second == 1)
    ledger.entries[0].title = "Покупка для дома"
    let saved = try JSONEncoder().encode(ledger)
    #expect(!String(decoding: saved, as: UTF8.self).contains("Фрагмент только для проверки"))
    ledger = try JSONDecoder().decode(Ledger.self, from: saved)
    #expect(ledger.statementPreviouslyImportedIndexes(rows: rows, accountID: account.id, sourceFingerprint: fingerprint) == [3, 4])
    let retry = try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: fingerprint,
        selectedIndexes: [3, 4], allowPossibleDuplicates: true, through: date
    )
    #expect(retry == 0)
    #expect(ledger.entries[0].title == "Покупка для дома")
    #expect(ledger.entries.count == 2)
}

@Test func statementRetrySkipsDeletedRowsAndStillImportsNewRows() throws {
    let account = Account(name: "Текущий счёт", openingBalance: 50_000)
    let date = statementTestDate()
    let rows = [statementTestRow(1, on: date), statementTestRow(2, on: date)]
    let fingerprint = "statement-with-deletion"
    var ledger = Ledger()
    ledger.accounts = [account]
    try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: fingerprint, selectedIndexes: [1], through: date
    )
    let removed = try #require(ledger.entries.first)
    try ledger.deleteEntry(removed.id)
    #expect(ledger.balance(for: account.id, through: date) == 50_000)
    #expect(ledger.statementPreviouslyImportedIndexes(rows: rows, accountID: account.id, sourceFingerprint: fingerprint) == [1])

    let added = try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: fingerprint,
        selectedIndexes: [1, 2], allowPossibleDuplicates: true, through: date
    )
    #expect(added == 1)
    #expect(ledger.entries.first?.id != removed.id)
    #expect(ledger.balance(for: account.id, through: date) == 25_675)
}

@Test func statementPossibleDuplicatesHaveOneToOneMatchesAndAllowDeliberateImport() throws {
    var ledger = Ledger()
    let account = Account(name: "Импорт")
    let unrelated = Account(name: "Другой счёт")
    ledger.accounts = [account, unrelated]
    let day = statementTestDate()
    let existing = Entry(
        kind: .expense, title: "  МАГАЗИН  ПРОДУКТОВ ", amount: 24_325,
        date: day.addingTimeInterval(7_200), accountID: account.id
    )
    try ledger.add(existing)
    try ledger.add(Entry(kind: .expense, title: "Магазин продуктов", amount: 24_325, date: day, accountID: unrelated.id))
    try ledger.add(Entry(kind: .income, title: "Магазин продуктов", amount: 24_325, date: day, accountID: account.id))
    let rows = [statementTestRow(9, on: day), statementTestRow(3, on: day)]
    #expect(ledger.statementDuplicateIndexes(rows: rows, accountID: account.id, sourceFingerprint: "statement-new") == [3])
    let imported = try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: "statement-new", through: day
    )
    #expect(imported == 1)
    #expect(ledger.statementDuplicateIndexes(rows: rows, accountID: account.id, sourceFingerprint: "statement-new") == [3, 9])
    let deliberate = try ledger.importStatement(
        rows: rows, accountID: account.id, sourceFingerprint: "statement-new",
        selectedIndexes: [3], allowPossibleDuplicates: true, through: day
    )
    #expect(deliberate == 1)
    #expect(ledger.entries.contains(existing))
    #expect(ledger.entries.count == 5)
}

@Test func statementImportRejectsWholeBatchIfOneSelectedRowIsInvalid() {
    var ledger = Ledger()
    let account = Account(name: "Импорт")
    ledger.accounts = [account]
    let day = statementTestDate()
    let rows = [statementTestRow(1, on: day), statementTestRow(2, on: day.addingTimeInterval(172_800))]
    let original = ledger
    #expect(throws: StatementImportError.self) {
        try ledger.importStatement(rows: rows, accountID: account.id, sourceFingerprint: "statement-future", through: day)
    }
    #expect(ledger == original)
}

@Test func statementPotentialTransferNeedsSelectionAndKeepsAccountPostingExact() throws {
    var ledger = Ledger()
    let account = Account(name: "Импорт")
    ledger.accounts = [account]
    let day = statementTestDate()
    let row = StatementTransaction(
        sourceIndex: 4, date: day, amount: 24_325, title: "Перевод", kind: .expense, likelyInternalTransfer: true
    )
    let skipped = try ledger.importStatement(rows: [row], accountID: account.id, sourceFingerprint: "statement-transfer", through: day)
    #expect(skipped == 0)
    let imported = try ledger.importStatement(
        rows: [row], accountID: account.id, sourceFingerprint: "statement-transfer", selectedIndexes: [4], through: day
    )
    #expect(imported == 1)
    #expect(ledger.entries[0].kind == .expense)
    #expect(ledger.entries[0].destinationID == nil)
    #expect(ledger.balance(for: account.id, through: day) == -24_325)
}

private func statementTestDate() -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
}

private func statementTestRow(_ index: Int, on day: Date, sourceExcerpt: String? = nil) -> StatementTransaction {
    StatementTransaction(
        sourceIndex: index, date: day, amount: 24_325, title: "Магазин продуктов", kind: .expense,
        sourceExcerpt: sourceExcerpt
    )
}
