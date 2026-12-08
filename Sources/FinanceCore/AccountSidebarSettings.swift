import Foundation

public struct AccountSidebarSettings: Codable, Equatable, Sendable {
    public var hiddenAccountIDs: Set<UUID>
    public var groups: [SidebarAccountGroup]

    public init(hiddenAccountIDs: Set<UUID> = [], groups: [SidebarAccountGroup] = []) {
        self.hiddenAccountIDs = hiddenAccountIDs
        self.groups = groups
    }

    public func visibleAccounts(in accounts: [Account]) -> [Account] {
        accounts.filter { !hiddenAccountIDs.contains($0.id) }
    }

    public func normalized(for accounts: [Account]) -> Self {
        let accountIDs = Set(accounts.map(\.id))
        var seenGroupIDs: Set<UUID> = []
        let validGroups = groups.compactMap { group -> SidebarAccountGroup? in
            let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let members = group.accountIDs.intersection(accountIDs)
            guard !name.isEmpty, !members.isEmpty, seenGroupIDs.insert(group.id).inserted else { return nil }
            return SidebarAccountGroup(id: group.id, name: name, accountIDs: members)
        }
        return Self(hiddenAccountIDs: hiddenAccountIDs.intersection(accountIDs), groups: validGroups)
    }
}

public struct SidebarAccountGroup: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var accountIDs: Set<UUID>

    public init(id: UUID = UUID(), name: String, accountIDs: Set<UUID> = []) {
        self.id = id
        self.name = name
        self.accountIDs = accountIDs
    }

    public func balance(in balances: [UUID: Money]) -> Money {
        let total = accountIDs.reduce(into: Int128.zero) { total, id in
            total += Int128(balances[id, default: 0])
        }
        return Money(clamping: total)
    }
}
