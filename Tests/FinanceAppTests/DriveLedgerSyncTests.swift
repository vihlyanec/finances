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
