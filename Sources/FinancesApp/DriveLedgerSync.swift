import CryptoKit
import FinanceCore
import Foundation

actor DriveLedgerSync {
    nonisolated static func bookmark(for directory: URL) throws -> Data {
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }
        guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw DriveLedgerSyncError.folderUnavailable
        }
        #if os(macOS)
        if let bookmark = try? directory.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil,
                                                      relativeTo: nil) {
            return bookmark
        }
        #endif
        return try directory.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func synchronize(in bookmark: Data, local: Ledger, hasLocalData: Bool,
                     baseline: LedgerSyncBaseline?) throws -> LedgerSyncBaseline? {
        var stale = false
        let directory: URL
        do {
            #if os(macOS)
            if let scoped = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) {
                directory = scoped
            } else {
                directory = try URL(resolvingBookmarkData: bookmark, options: .withoutUI,
                                    relativeTo: nil, bookmarkDataIsStale: &stale)
            }
            #else
            directory = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
            #endif
        } catch {
            throw DriveLedgerSyncError.folderUnavailable
        }
        guard !stale else { throw DriveLedgerSyncError.folderUnavailable }
        let accessed = directory.startAccessingSecurityScopedResource()
        #if os(iOS)
        guard accessed else { throw DriveLedgerSyncError.folderUnavailable }
        #endif
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }
        return try synchronize(in: directory, local: local, hasLocalData: hasLocalData, baseline: baseline)
    }

    func synchronize(in directory: URL, local: Ledger, hasLocalData: Bool,
                     baseline: LedgerSyncBaseline?) throws -> LedgerSyncBaseline? {
        try Task.checkCancellation()
        var history = try DriveLedgerHistory(directory: directory)
        guard let root = history.root else {
            guard baseline == nil else { throw LedgerSyncConflict.missingCloudBook }
            guard hasLocalData else { return nil }
            let first = DriveLedgerRevision(directory: directory, parents: [])
            try first.write(local)
            return DriveLedgerBaseline(book: first.id, revision: first.id).withLedger(local)
        }

        let verifiedBaseline: Ledger?
        if let baseline {
            let known = try DriveLedgerBaseline(baseline)
            guard known.book == root else { throw DriveLedgerSyncError.changedFolder }
            guard let revision = history.revisions[known.revision] else { throw DriveLedgerSyncError.waitingForFiles }
            let revisionBook = try revision.read()
            guard baseline.matchesRevision(revisionBook) else { throw DriveLedgerSyncError.unreadableBook }
            verifiedBaseline = revisionBook
        } else {
            verifiedBaseline = nil
        }

        let (head, remote, merges) = try history.mergeHeads()
        guard let accepted = try Ledger.preparingSync(local: local, hasLocalData: hasLocalData, remote: remote,
                                                      baseline: verifiedBaseline) else { return nil }
        // Drive can deliver changes out of order or expose two writers to different directory contents.
        // Parents and older revisions stay available, so neither branch depends on replacing a shared file.
        for (revision, ledger) in merges { try revision.write(ledger) }
        guard accepted != remote else { return DriveLedgerBaseline(book: root, revision: head.id).withLedger(remote) }

        let next = DriveLedgerRevision(directory: directory, parents: [head.id])
        try next.write(accepted)
        return DriveLedgerBaseline(book: root, revision: next.id).withLedger(accepted)
    }
}

private struct DriveLedgerBaseline {
    let book: String
    let revision: String

    init(book: String, revision: String) {
        self.book = book
        self.revision = revision
    }

    init(_ baseline: LedgerSyncBaseline) throws {
        let fields = baseline.accountID.components(separatedBy: ":")
        guard fields.count == 3, fields[0] == "drive", DriveLedgerRevision.isID(fields[1]),
              DriveLedgerRevision.isID(fields[2]) else { throw DriveLedgerSyncError.changedFolder }
        self.init(book: fields[1], revision: fields[2])
    }

    func withLedger(_ ledger: Ledger) -> LedgerSyncBaseline {
        LedgerSyncBaseline(accountID: "drive:\(book):\(revision)", ledger: ledger)
    }
}

private struct DriveLedgerHistory {
    let directory: URL
    let root: String?
    var revisions: [String: DriveLedgerRevision]
    let heads: [String]

    init(directory: URL) throws {
        self.directory = directory
        let children = try coordinatedRead(directory) { folder in
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        }
        var roots: [String] = []
        var hasChildren = Set<String>()
        var revisions: [String: DriveLedgerRevision] = [:]
        for file in children {
            guard let revision = try DriveLedgerRevision(file) else { continue }
            guard revisions.updateValue(revision, forKey: revision.id) == nil else {
                throw DriveLedgerSyncError.unreadableBook
            }
            if revision.parents.isEmpty { roots.append(revision.id) }
            hasChildren.formUnion(revision.parents)
        }
        guard hasChildren.allSatisfy({ revisions[$0] != nil }) else { throw DriveLedgerSyncError.waitingForFiles }
        guard roots.count <= 1 else { throw LedgerSyncConflict.independentBooks }
        if roots.isEmpty && !revisions.isEmpty { throw DriveLedgerSyncError.unreadableBook }
        root = roots.first
        self.revisions = revisions
        heads = revisions.keys.filter { !hasChildren.contains($0) }.sorted()
        if !revisions.isEmpty && heads.isEmpty { throw DriveLedgerSyncError.unreadableBook }
    }

    mutating func mergeHeads() throws -> (DriveLedgerRevision, Ledger, [(DriveLedgerRevision, Ledger)]) {
        let branches = try heads.map { id in
            guard let revision = revisions[id] else { throw DriveLedgerSyncError.unreadableBook }
            return (revision, try revision.read())
        }
        // Simultaneous merges of the same pair generate the same revision name and the same book.
        var merges: [(DriveLedgerRevision, Ledger)] = []
        guard let (first, original) = branches.first else { throw DriveLedgerSyncError.unreadableBook }
        var head = first
        var ledger = original
        for (branch, book) in branches.dropFirst() {
            try Task.checkCancellation()
            let common = ancestors(of: head.id).intersection(ancestors(of: branch.id))
            let intermediate = Set(common.flatMap { revisions[$0]?.parents ?? [] })
            let bases = common.subtracting(intermediate)
            if ledger != book {
                guard bases.count == 1, let id = bases.first, let base = revisions[id] else {
                    throw LedgerSyncConflict.independentBooks
                }
                let (left, right) = head.id < branch.id ? (ledger, book) : (book, ledger)
                ledger = try Ledger.reconcilingSync(local: left, remote: right, baseline: base.read())
            }
            let merged = DriveLedgerRevision(directory: directory, parents: [head.id, branch.id])
            revisions[merged.id] = merged
            merges.append((merged, ledger))
            head = merged
        }
        return (head, ledger, merges)
    }

    private func ancestors(of id: String) -> Set<String> {
        var pending = [id]
        var visited = Set<String>()
        while let current = pending.popLast() {
            if visited.insert(current).inserted { pending.append(contentsOf: revisions[current]?.parents ?? []) }
        }
        return visited
    }
}

private struct DriveLedgerRevision {
    private struct Book: Codable, Equatable {
        let id: String
        let parents: [String]
        let ledger: Ledger
    }

    private static let prefix = "Finances-v1~"
    private static let suffix = ".json"
    let id: String
    let parents: [String]
    let url: URL

    init(directory: URL, parents: [String]) {
        let parents = parents.sorted()
        if parents.count == 2 {
            let digest = SHA256.hash(data: Data(parents.joined(separator: "~").utf8))
            id = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        } else {
            id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        self.parents = parents
        let name = Self.prefix + ([id] + parents).joined(separator: "~") + Self.suffix
        url = directory.appending(path: name, directoryHint: .notDirectory)
    }

    init?(_ file: URL) throws {
        let filename = file.lastPathComponent
        let placeholder = filename.hasPrefix(".") && filename.hasSuffix(".icloud")
        let name = placeholder ? String(filename.dropFirst().dropLast(".icloud".count)) : filename
        guard name.hasPrefix(Self.prefix) else { return nil }
        guard name.hasSuffix(Self.suffix) else { throw DriveLedgerSyncError.unreadableBook }
        let fields = name.dropFirst(Self.prefix.count).dropLast(Self.suffix.count)
            .split(separator: "~", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(fields.count), fields.allSatisfy(Self.isID), Set(fields).count == fields.count else {
            throw DriveLedgerSyncError.unreadableBook
        }
        id = fields[0]
        parents = Array(fields.dropFirst())
        url = placeholder ? file.deletingLastPathComponent().appending(path: name) : file
    }

    static func isID(_ value: String) -> Bool {
        value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func read() throws -> Ledger {
        if (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus)
            == .notDownloaded {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw DriveLedgerSyncError.waitingForFiles
        }
        do {
            return try coordinatedRead(url) { file in
                let current = try readBook(at: file)
                for duplicate in NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? [] {
                    guard try readBook(at: duplicate.url) == current else { throw DriveLedgerSyncError.unreadableBook }
                }
                return current.ledger
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw DriveLedgerSyncError.waitingForFiles
        }
    }

    private func readBook(at file: URL) throws -> Book {
        let bytes = try Data(contentsOf: file)
        guard let book = try? JSONDecoder().decode(Book.self, from: bytes), book.id == id, book.parents == parents else {
            throw DriveLedgerSyncError.unreadableBook
        }
        return book
    }

    func write(_ ledger: Ledger) throws {
        try Task.checkCancellation()
        let book = Book(id: id, parents: parents, ledger: ledger)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(book)
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result {
                // This is a new revision. Never replace a file another device already committed.
                if FileManager.default.fileExists(atPath: file.path) {
                    guard try readBook(at: file) == book else { throw DriveLedgerSyncError.unreadableBook }
                } else {
                    try bytes.write(to: file, options: .atomic)
                }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw DriveLedgerSyncError.folderUnavailable }
        try result.get()
    }
}

private func coordinatedRead<Value>(_ url: URL, _ read: (URL) throws -> Value) throws -> Value {
    var coordinationError: NSError?
    var result: Result<Value, Error>?
    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { file in
        result = Result { try read(file) }
    }
    if let coordinationError { throw coordinationError }
    guard let result else { throw DriveLedgerSyncError.folderUnavailable }
    return try result.get()
}

private enum DriveLedgerSyncError: LocalizedError {
    case folderUnavailable, changedFolder, waitingForFiles, unreadableBook

    var errorDescription: String? {
        switch self {
        case .folderUnavailable: "Нет доступа к папке. Выбери её снова в iCloud Drive."
        case .changedFolder: "Выбрана папка с другой книгой. Для синхронизации выбери прежнюю папку."
        case .waitingForFiles: "iCloud Drive ещё загружает изменения. Локальная книга доступна."
        case .unreadableBook: "Не удалось прочитать одну из версий книги. Локальные данные сохранены."
        }
    }
}
