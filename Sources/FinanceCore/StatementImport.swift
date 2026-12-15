import CryptoKit
import Foundation

public struct StatementTransaction: Identifiable, Sendable, Equatable {
    public var id: Int { sourceIndex }
    public let sourceIndex: Int
    public let date: Date
    public let amount: Money
    public let title: String
    public let kind: CategoryKind
    public var categoryID: UUID?
    public let likelyInternalTransfer: Bool
    public let sourceExcerpt: String?

    public init(
        sourceIndex: Int, date: Date, amount: Money, title: String, kind: CategoryKind,
        categoryID: UUID? = nil, likelyInternalTransfer: Bool = false, sourceExcerpt: String? = nil
    ) {
        self.sourceIndex = sourceIndex
        self.date = date
        self.amount = amount
        self.title = title
        self.kind = kind
        self.categoryID = categoryID
        self.likelyInternalTransfer = likelyInternalTransfer
        self.sourceExcerpt = sourceExcerpt
    }
}

public enum StatementImportError: LocalizedError {
    case missingFingerprint
    case invalidSourceIndexes
    case invalidSelection
    case invalidDate(Int)
    case futureDate(Int)
    case invalidTransaction(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingFingerprint: "Не удалось определить выписку. Открой файл ещё раз."
        case .invalidSourceIndexes: "Не удалось различить строки выписки. Открой файл ещё раз."
        case .invalidSelection: "Выбранные операции не найдены в выписке."
        case .invalidDate(let index): "Строка \(index). Проверь дату операции."
        case .futureDate(let index): "Строка \(index). Дата операции позже сегодняшней."
        case .invalidTransaction(let index, let reason): "Строка \(index). \(reason)"
        }
    }
}

public extension Ledger {
    /// Rows identifiable by their source document and anchor, even after editing or deleting the operation.
    func statementPreviouslyImportedIndexes(
        rows: [StatementTransaction], accountID: UUID, sourceFingerprint: String
    ) -> Set<Int> {
        guard let source = StatementSource(accountID: accountID, fingerprint: sourceFingerprint) else { return [] }
        let existing = Set(entries.map(\.id)).union(deletedEntryIDs ?? [])
        return Set(rows.lazy.filter { existing.contains(source.entryID(for: $0.sourceIndex)) }.map(\.sourceIndex))
    }

    /// Includes exact imports and possible matches to transactions already in this account.
    func statementDuplicateIndexes(
        rows: [StatementTransaction], accountID: UUID, sourceFingerprint: String, calendar: Calendar = .current
    ) -> Set<Int> {
        guard let source = StatementSource(accountID: accountID, fingerprint: sourceFingerprint) else { return [] }
        let exact = statementPreviouslyImportedIndexes(rows: rows, accountID: accountID, sourceFingerprint: source.fingerprint)
        let exactIDs = Set(exact.map(source.entryID(for:)))
        var inventory: [StatementMatch: Int] = [:]
        for entry in entries where !exactIDs.contains(entry.id) {
            if let match = StatementMatch(entry: entry, accountID: accountID, calendar: calendar) {
                inventory[match, default: 0] += 1
            }
        }

        var duplicates = exact
        // Existing entries are matched one-for-one. Two identical purchases on a statement can both be valid.
        for row in rows.sorted(by: { $0.sourceIndex < $1.sourceIndex }) where !exact.contains(row.sourceIndex) {
            guard let match = StatementMatch(row: row, calendar: calendar),
                  let remaining = inventory[match], remaining > 0 else { continue }
            inventory[match] = remaining - 1
            duplicates.insert(row.sourceIndex)
        }
        return duplicates
    }

    /// Pass the complete statement and its selected anchors so exact imports don't consume another row's match.
    /// Possible matches and potential internal transfers require explicit selection before import.
    @discardableResult
    mutating func importStatement(
        rows: [StatementTransaction], accountID: UUID, sourceFingerprint: String,
        selectedIndexes: Set<Int>? = nil, allowPossibleDuplicates: Bool = false,
        through date: Date = Date(), calendar: Calendar = .current
    ) throws -> Int {
        guard activeAccounts.contains(where: { $0.id == accountID }) else { throw LedgerError.account }
        guard let source = StatementSource(accountID: accountID, fingerprint: sourceFingerprint) else {
            throw StatementImportError.missingFingerprint
        }
        let sourceIndexes = Set(rows.map(\.sourceIndex))
        guard sourceIndexes.count == rows.count, sourceIndexes.allSatisfy({ $0 > 0 }) else {
            throw StatementImportError.invalidSourceIndexes
        }
        if let selectedIndexes, !selectedIndexes.isSubset(of: sourceIndexes) {
            throw StatementImportError.invalidSelection
        }
        let skip = allowPossibleDuplicates && selectedIndexes != nil
            ? statementPreviouslyImportedIndexes(rows: rows, accountID: accountID, sourceFingerprint: source.fingerprint)
            : statementDuplicateIndexes(rows: rows, accountID: accountID, sourceFingerprint: source.fingerprint, calendar: calendar)
        let toAdd = rows.filter { row in
            let selected = selectedIndexes?.contains(row.sourceIndex) ?? !row.likelyInternalTransfer
            return selected && !skip.contains(row.sourceIndex)
        }
        let today = calendar.startOfDay(for: date)
        var updated = self
        for row in toAdd {
            guard row.date.timeIntervalSinceReferenceDate.isFinite else {
                throw StatementImportError.invalidDate(row.sourceIndex)
            }
            guard calendar.startOfDay(for: row.date) <= today else {
                throw StatementImportError.futureDate(row.sourceIndex)
            }
            let entry = Entry(
                id: source.entryID(for: row.sourceIndex), kind: row.kind.entryKind,
                title: row.title.trimmingCharacters(in: .whitespacesAndNewlines),
                amount: row.amount, date: row.date, accountID: accountID, categoryID: row.categoryID
            )
            do {
                try updated.add(entry, calendar: calendar)
            } catch {
                throw StatementImportError.invalidTransaction(row.sourceIndex, error.localizedDescription)
            }
        }
        self = updated
        return toAdd.count
    }
}

private struct StatementSource {
    let accountID: UUID
    let fingerprint: String

    init?(accountID: UUID, fingerprint: String) {
        let fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !fingerprint.isEmpty else { return nil }
        self.accountID = accountID
        self.fingerprint = fingerprint
    }

    func entryID(for sourceIndex: Int) -> UUID {
        let seed = "finances.statement.v1\n\(accountID.uuidString)\n\(sourceIndex)\n\(fingerprint)"
        var bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        // RFC 9562 version 8 leaves room for a private SHA-256-based ID format.
        bytes[6] = bytes[6] & 0x0f | 0x80
        bytes[8] = bytes[8] & 0x3f | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

private struct StatementMatch: Hashable {
    let day: Date
    let kind: CategoryKind
    let amount: Money
    let description: String

    init?(row: StatementTransaction, calendar: Calendar) {
        self.init(date: row.date, kind: row.kind, amount: row.amount, description: row.title, calendar: calendar)
    }

    init?(entry: Entry, accountID: UUID, calendar: Calendar) {
        let kind: CategoryKind
        if entry.accountID == accountID {
            switch entry.kind {
            case .income, .interest, .debtIn: kind = .income
            case .expense, .transfer, .debtOut: kind = .expense
            case .adjustment: return nil
            }
        } else if entry.kind == .transfer && entry.destinationID == accountID {
            kind = .income
        } else {
            return nil
        }
        self.init(date: entry.date, kind: kind, amount: entry.amount, description: entry.title, calendar: calendar)
    }

    private init?(date: Date, kind: CategoryKind, amount: Money, description: String, calendar: Calendar) {
        guard date.timeIntervalSinceReferenceDate.isFinite, amount > 0 else { return nil }
        let normalized = description.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "ru_RU"))
            .precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        self.day = calendar.startOfDay(for: date)
        self.kind = kind
        self.amount = amount
        self.description = normalized
    }
}
