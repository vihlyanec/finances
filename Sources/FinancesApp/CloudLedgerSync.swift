import CloudKit
import FinanceCore
import Foundation

actor CloudLedgerSync {
    static let containerIdentifier = "iCloud.local.vihlyanec.finances"

    private static let zoneName = "FinancesLedger"
    private static let recordName = "ledger"
    private static let recordType = "FinanceLedger"
    private static let schemaKey = "schemaVersion"
    private static let bookKey = "book"
    private static let schemaVersion = 1
    // The signing check is performed by AppStore before invoking the actor.
    private lazy var container = CKContainer(identifier: Self.containerIdentifier)

    func synchronize(local: Ledger, hasLocalData: Bool, baseline: LedgerSyncBaseline?) async throws -> LedgerSyncBaseline? {
        let accountID = try await availableAccount()
        if let baseline, baseline.accountID != accountID {
            throw CloudLedgerSyncError.changedAccount
        }

        let database = container.privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: Self.zoneName, ownerName: accountID)
        let recordID = CKRecord.ID(recordName: Self.recordName, zoneID: zoneID)

        for _ in 0..<4 {
            try Task.checkCancellation()
            let remoteRecord = try await fetchRecord(recordID, database: database)
            let remote = try remoteRecord.map(Self.readBook)
            guard let accepted = try Ledger.preparingSync(
                local: local, hasLocalData: hasLocalData, remote: remote, baseline: baseline?.ledger
            ) else { return nil }
            try await ensureAccount(accountID)
            let result = LedgerSyncBaseline(accountID: accountID, ledger: accepted)
            guard accepted != remote else { return result }

            if remoteRecord == nil {
                try await ensureZone(zoneID, database: database, accountID: accountID)
            }
            let record = remoteRecord ?? CKRecord(recordType: Self.recordType, recordID: recordID)
            do {
                try await saveBook(accepted, to: record, database: database, accountID: accountID)
                return result
            } catch let error as CKError where Self.isVersionConflict(error, recordID: recordID) {
                // A concurrent writer won the compare-and-save. Reconcile again against its new snapshot.
                continue
            }
        }
        throw CloudLedgerSyncError.busy
    }

    private func availableAccount() async throws -> String {
        switch try await container.accountStatus() {
        case .available:
            return try await container.userRecordID().recordName
        case .noAccount:
            throw CloudLedgerSyncError.noAccount
        default:
            throw CloudLedgerSyncError.accountUnavailable
        }
    }

    private func ensureAccount(_ accountID: String) async throws {
        guard try await availableAccount() == accountID else { throw CloudLedgerSyncError.changedAccount }
        try Task.checkCancellation()
    }

    private func fetchRecord(_ recordID: CKRecord.ID, database: CKDatabase) async throws -> CKRecord? {
        do {
            return try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            return nil
        } catch let error as CKError where error.code == .userDeletedZone {
            throw LedgerSyncConflict.missingCloudBook
        }
    }

    private func ensureZone(_ zoneID: CKRecordZone.ID, database: CKDatabase, accountID: String) async throws {
        do {
            _ = try await database.recordZone(for: zoneID)
        } catch let error as CKError where error.code == .zoneNotFound {
            try await ensureAccount(accountID)
            _ = try await database.save(CKRecordZone(zoneID: zoneID))
        } catch let error as CKError where error.code == .userDeletedZone {
            throw LedgerSyncConflict.missingCloudBook
        }
    }

    private static func readBook(from record: CKRecord) throws -> Ledger {
        guard record.recordType == Self.recordType,
              (record[Self.schemaKey] as? NSNumber)?.intValue == Self.schemaVersion else {
            throw CloudLedgerSyncError.unsupportedVersion
        }
        guard let url = (record[Self.bookKey] as? CKAsset)?.fileURL else {
            throw CloudLedgerSyncError.unreadableBook
        }
        do {
            return try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: url))
        } catch {
            throw CloudLedgerSyncError.unreadableBook
        }
    }

    private func saveBook(_ ledger: Ledger, to record: CKRecord, database: CKDatabase, accountID: String) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("finances-sync-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try JSONEncoder().encode(ledger)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
        record[Self.schemaKey] = NSNumber(value: Self.schemaVersion)
        record[Self.bookKey] = CKAsset(fileURL: url)

        try await ensureAccount(accountID)
        let result = try await database.modifyRecords(
            saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true
        )
        guard let saved = result.saveResults[record.recordID] else {
            throw CloudLedgerSyncError.unconfirmedSave
        }
        _ = try saved.get()
        try await ensureAccount(accountID)
    }

    private static func isVersionConflict(_ error: CKError, recordID: CKRecord.ID) -> Bool {
        error.code == .serverRecordChanged
            || (error.partialErrorsByItemID?[recordID] as? CKError)?.code == .serverRecordChanged
    }
}

private enum CloudLedgerSyncError: LocalizedError {
    case noAccount
    case accountUnavailable
    case changedAccount
    case unsupportedVersion
    case unreadableBook
    case unconfirmedSave
    case busy

    var errorDescription: String? {
        switch self {
        case .noAccount: "Войди в iCloud в настройках устройства."
        case .accountUnavailable: "Аккаунт iCloud пока недоступен. Повтори попытку позже."
        case .changedAccount: "Аккаунт iCloud изменился. Для этой книги нужен прежний аккаунт."
        case .unsupportedVersion: "Общая книга создана версией приложения с другим форматом данных."
        case .unreadableBook: "Не удалось прочитать книгу в iCloud. Локальные данные сохранены."
        case .unconfirmedSave: "iCloud не подтвердил сохранение. Повтори синхронизацию."
        case .busy: "Книга меняется на другом устройстве. Повтори синхронизацию."
        }
    }
}
