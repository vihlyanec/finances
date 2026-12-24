@testable import FinanceApp
import FinanceCore
import Foundation
import Testing

private func driveTestDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "finances-drive-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

private func copyDriveRevisions(from source: URL, to destination: URL) throws {
    for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
        let target = destination.appending(path: file.lastPathComponent)
        if !FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.copyItem(at: file, to: target)
        }
    }
}

@Test func freshDriveClientOnlyDownloadsTheExistingLedger() async throws {
    let folder = try driveTestDirectory()
    let sync = DriveLedgerSync()
    let starter = Ledger.starter()
    let bookmark = try DriveLedgerSync.bookmark(for: folder)
    let empty = try await sync.synchronize(in: bookmark, local: starter, hasLocalData: false, baseline: nil)
    #expect(empty == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)

    var mac = starter
    try mac.add(Entry(kind: .income, title: "Тестовая оплата", amount: 1_000, date: .now, accountID: mac.accounts[0].id))
    let seeded = try #require(try await sync.synchronize(in: bookmark, local: mac, hasLocalData: true, baseline: nil))
    let phone = try await sync.synchronize(in: bookmark, local: Ledger.starter(), hasLocalData: false, baseline: nil)
    #expect(phone == seeded)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
}

@Test func driveDoesNotDiscardEditsMadeOnDisconnectedDevices() async throws {
    let shared = try driveTestDirectory()
    let phoneFolder = try driveTestDirectory()
    let sync = DriveLedgerSync()
    let base = Ledger.starter()
    let original = try #require(try await sync.synchronize(in: shared, local: base, hasLocalData: true, baseline: nil))
    try copyDriveRevisions(from: shared, to: phoneFolder)

    let income = Entry(kind: .income, title: "Тестовый доход", amount: 2_000, date: .now, accountID: base.accounts[0].id)
    let expense = Entry(kind: .expense, title: "Тестовый расход", amount: 500, date: .now, accountID: base.accounts[0].id)
    var mac = base
    var phone = base
    try mac.add(income)
    try phone.add(expense)
    let macVersion = try await sync.synchronize(in: shared, local: mac, hasLocalData: true, baseline: original)
    let phoneVersion = try await sync.synchronize(in: phoneFolder, local: phone, hasLocalData: true, baseline: original)

    try copyDriveRevisions(from: phoneFolder, to: shared)
    try copyDriveRevisions(from: shared, to: phoneFolder)
    let macMerged = try #require(try await sync.synchronize(in: shared, local: mac, hasLocalData: true, baseline: macVersion))
    let phoneMerged = try await sync.synchronize(in: phoneFolder, local: phone, hasLocalData: true, baseline: phoneVersion)
    #expect(macMerged == phoneMerged)
    #expect(Set(macMerged.ledger.entries.map(\.id)) == [income.id, expense.id])
    #expect(try FileManager.default.contentsOfDirectory(atPath: shared.path).count == 4)
}

@Test func driveAdoptsPublishedInterestOnlyWhenThePhoneHasNoManualChanges() async throws {
    let shared = try driveTestDirectory()
    let sync = DriveLedgerSync()
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: .now)
    let start = try #require(calendar.date(byAdding: .day, value: -4, to: today))
    let baselineDay = try #require(calendar.date(byAdding: .day, value: -3, to: today))
    let firstDay = try #require(calendar.date(byAdding: .day, value: -2, to: today))
    let secondDay = try #require(calendar.date(byAdding: .day, value: -1, to: today))
    let main = Account(name: "Основной", openingBalance: 365_000, annualRate: 10, accruesDaily: true, interestStart: start)
    let reserve = Account(name: "Резерв", openingBalance: 730_000, annualRate: 5, accruesDaily: true, interestStart: start)
    var base = Ledger()
    base.accounts = [main, reserve]
    base.accrueInterest(through: baselineDay, calendar: calendar)
    let original = try #require(try await sync.synchronize(in: shared, local: base, hasLocalData: true, baseline: nil))

    var mac = base
    try mac.add(Entry(kind: .income, title: "Выплата", amount: 365_000, date: baselineDay, accountID: main.id))
    mac.accrueInterest(through: secondDay, calendar: calendar)
    let published = try #require(try await sync.synchronize(in: shared, local: mac, hasLocalData: true, baseline: original))
    #expect(published.ledger == mac)
    let revisions = try FileManager.default.contentsOfDirectory(atPath: shared.path).sorted()
    #expect(revisions.count == 2)

    // The phone ran once per day, while the Mac processed both days for each account at once.
    var phone = base
    phone.accrueInterest(through: firstDay, calendar: calendar)
    phone.accrueInterest(through: secondDay, calendar: calendar)
    let macInterest = mac.entries.filter { $0.kind == .interest && $0.date > baselineDay }
    let phoneInterest = phone.entries.filter { $0.kind == .interest && $0.date > baselineDay }
    #expect(phoneInterest.count == 4)
    #expect(Set(phoneInterest.map(\.id)) == Set(macInterest.map(\.id)))
    #expect(phoneInterest.map(\.id) != macInterest.map(\.id))
    #expect(phoneInterest.first?.amount != macInterest.first?.amount)

    let received = try #require(try await sync.synchronize(in: shared, local: phone, hasLocalData: true, baseline: original))
    #expect(received == published)
    let repeated = try await sync.synchronize(in: shared, local: received.ledger, hasLocalData: true, baseline: received)
    #expect(repeated == published)
    #expect(try FileManager.default.contentsOfDirectory(atPath: shared.path).sorted() == revisions)

    try phone.add(Entry(kind: .expense, title: "Покупка", amount: 1_000, date: secondDay, accountID: reserve.id))
    await #expect(throws: LedgerSyncConflict.overlappingChange(section: "Операции")) {
        try await sync.synchronize(in: shared, local: phone, hasLocalData: true, baseline: original)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: shared.path).sorted() == revisions)
}

@Test func driveRecoversDeletionMetadataOmittedByAnOlderClient() async throws {
    let shared = try driveTestDirectory()
    let sync = DriveLedgerSync()
    var beforeDeletion = Ledger.starter()
    let account = beforeDeletion.accounts[0].id
    let expense = Entry(kind: .expense, title: "Тестовый расход", amount: 500, date: .now, accountID: account)
    try beforeDeletion.add(expense)
    let original = try #require(try await sync.synchronize(in: shared, local: beforeDeletion, hasLocalData: true, baseline: nil))

    var deleted = beforeDeletion
    try deleted.deleteEntry(expense.id)
    let deletion = try #require(try await sync.synchronize(in: shared, local: deleted, hasLocalData: true, baseline: original))
    var legacyFields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(deleted)) as? [String: Any])
    legacyFields.removeValue(forKey: "deletedEntryIDs")
    let legacyLedger = try JSONDecoder().decode(Ledger.self, from: JSONSerialization.data(withJSONObject: legacyFields))
    let legacyBaseline = LedgerSyncBaseline(accountID: deletion.accountID, ledger: legacyLedger)

    var upgraded = legacyLedger
    let income = Entry(kind: .income, title: "Тестовый доход", amount: 1_000, date: .now, accountID: account)
    try upgraded.add(income)
    let accepted = try #require(try await sync.synchronize(in: shared, local: upgraded, hasLocalData: true, baseline: legacyBaseline))
    var stale = beforeDeletion
    stale.entries[0].amount = 600
    let merged = try await sync.synchronize(in: shared, local: stale, hasLocalData: true, baseline: original)
    #expect(merged == accepted)
    #expect(accepted.ledger.entries == [income])

    var changed = legacyLedger
    changed.accounts[0].name = "Другая книга"
    await #expect(throws: (any Error).self) {
        try await sync.synchronize(in: shared, local: upgraded, hasLocalData: true,
                                   baseline: LedgerSyncBaseline(accountID: deletion.accountID, ledger: changed))
    }
}

@Test func driveNeverTreatsAStaleFolderAsANewLedger() async throws {
    let shared = try driveTestDirectory()
    let staleFolder = try driveTestDirectory()
    let sync = DriveLedgerSync()
    let base = Ledger.starter()
    let original = try await sync.synchronize(in: shared, local: base, hasLocalData: true, baseline: nil)
    try copyDriveRevisions(from: shared, to: staleFolder)

    var edited = base
    try edited.add(Entry(kind: .income, title: "Новая версия", amount: 1_000, date: .now, accountID: base.accounts[0].id))
    let newest = try await sync.synchronize(in: shared, local: edited, hasLocalData: true, baseline: original)
    await #expect(throws: (any Error).self) {
        try await sync.synchronize(in: staleFolder, local: edited, hasLocalData: true, baseline: newest)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: staleFolder.path).count == 1)
}
