import Foundation

/// An exact number of kopecks.
public typealias Money = Int64

public enum EntryKind: String, Codable, CaseIterable, Sendable {
    case income, expense, transfer, adjustment, interest, debtIn, debtOut
}

public enum CategoryKind: String, Codable, CaseIterable, Sendable {
    case income, expense

    public var entryKind: EntryKind {
        self == .income ? .income : .expense
    }
}

public enum DebtDirection: String, Codable, CaseIterable, Sendable {
    case owedToMe, iOwe

    public var repaymentKind: EntryKind {
        self == .owedToMe ? .debtIn : .debtOut
    }

    public var principalKind: EntryKind {
        self == .owedToMe ? .debtOut : .debtIn
    }
}

public struct Account: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var openingBalance: Money
    public var icon: String
    public var color: String
    public var isSpendable: Bool
    public var countsTowardFreeBalanceOverride: Bool?
    public var annualRate: Double
    public var accruesDaily: Bool
    public var interestStart: Date
    var interestProcessedThrough: Date?
    var archiveStatus: Bool?

    /// Accounts without an explicit setting retain the default for their type.
    public var countsTowardFreeBalance: Bool { countsTowardFreeBalanceOverride ?? isSpendable }
    public var isArchived: Bool { archiveStatus == true }

    public init(
        id: UUID = UUID(),
        name: String,
        openingBalance: Money = 0,
        icon: String = "wallet.bifold",
        color: String = "neutral",
        isSpendable: Bool = true,
        countsTowardFreeBalanceOverride: Bool? = nil,
        annualRate: Double = 0,
        accruesDaily: Bool = false,
        interestStart: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.openingBalance = openingBalance
        self.icon = icon
        self.color = color
        self.isSpendable = isSpendable
        self.countsTowardFreeBalanceOverride = countsTowardFreeBalanceOverride
        self.annualRate = annualRate
        self.accruesDaily = accruesDaily
        self.interestStart = interestStart
    }
}

public struct Category: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var kind: CategoryKind
    public var icon: String
    public var color: String

    public init(id: UUID = UUID(), name: String, kind: CategoryKind, icon: String, color: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.icon = icon
        self.color = color
    }
}

public struct Allocation: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID { accountID }
    public var accountID: UUID
    public var percent: Double

    public init(accountID: UUID, percent: Double) {
        self.accountID = accountID
        self.percent = percent
    }
}

public struct Posting: Identifiable, Sendable, Equatable {
    public var id: UUID { accountID }
    public var accountID: UUID
    public var amount: Money

    public init(accountID: UUID, amount: Money) {
        self.accountID = accountID
        self.amount = amount
    }
}

public struct GoalContribution: Codable, Sendable, Equatable {
    public let goalID: UUID
    public let accountID: UUID
    public let amount: Money
}

public struct Entry: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var kind: EntryKind
    public var title: String
    public var amount: Money
    public var date: Date
    public var accountID: UUID
    public var categoryID: UUID?
    public var destinationID: UUID?
    public var allocations: [Allocation]
    public var planID: UUID?
    public var debtID: UUID?
    public var note: String
    public var goalContribution: GoalContribution?
    public var planOccurrenceDate: Date?

    public init(
        id: UUID = UUID(),
        kind: EntryKind,
        title: String,
        amount: Money,
        date: Date = Date(),
        accountID: UUID,
        categoryID: UUID? = nil,
        destinationID: UUID? = nil,
        allocations: [Allocation] = [],
        planID: UUID? = nil,
        debtID: UUID? = nil,
        note: String = "",
        goalContribution: GoalContribution? = nil,
        planOccurrenceDate: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.amount = amount
        self.date = date
        self.accountID = accountID
        self.categoryID = categoryID
        self.destinationID = destinationID
        self.allocations = allocations
        self.planID = planID
        self.debtID = debtID
        self.note = note
        self.goalContribution = goalContribution
        self.planOccurrenceDate = planOccurrenceDate
    }

    public var postings: [Posting] {
        switch kind {
        case .income:
            return postingsApplyingGoal(incomePostings)
        case .expense, .debtOut:
            return [Posting(accountID: accountID, amount: -amount)]
        case .transfer:
            guard let destinationID else { return [] }
            return [
                Posting(accountID: accountID, amount: -amount),
                Posting(accountID: destinationID, amount: amount)
            ]
        case .interest, .adjustment, .debtIn:
            return [Posting(accountID: accountID, amount: amount)]
        }
    }

    private func postingsApplyingGoal(_ postings: [Posting]) -> [Posting] {
        guard let goalContribution, goalContribution.accountID != accountID,
              let source = postings.firstIndex(where: { $0.accountID == accountID }),
              goalContribution.amount > 0, postings[source].amount >= goalContribution.amount
        else { return postings }

        var result = postings
        result[source].amount -= goalContribution.amount
        if let destination = result.firstIndex(where: { $0.accountID == goalContribution.accountID }) {
            result[destination].amount += goalContribution.amount
        } else {
            result.append(Posting(accountID: goalContribution.accountID, amount: goalContribution.amount))
        }
        return result.filter { $0.amount > 0 }
    }

    var incomeAvailableForGoal: Money {
        incomePostings.first { $0.accountID == accountID }?.amount ?? 0
    }

    private var incomePostings: [Posting] {
        guard amount > 0 else { return [] }
        var pending: [(accountID: UUID, whole: Money, fraction: Decimal)] = []
        var unallocated = Decimal(100)
        for allocation in allocations {
            guard let percent = allocation.decimalPercent, percent <= unallocated else { continue }
            unallocated -= percent
            var exact = Decimal(amount) * percent / 100
            var whole = Decimal()
            NSDecimalRound(&whole, &exact, 0, .down)
            pending.append((allocation.accountID, NSDecimalNumber(decimal: whole).int64Value, exact - whole))
        }

        var exact = Decimal(amount) * unallocated / 100
        var whole = Decimal()
        NSDecimalRound(&whole, &exact, 0, .down)
        pending.append((accountID, NSDecimalNumber(decimal: whole).int64Value, exact - whole))

        // Keep the entry total exact when fractional shares have to round to kopecks.
        let remainder = amount - pending.reduce(0) { $0 + $1.whole }
        let order = pending.indices.sorted {
            let lhs = pending[$0].fraction
            let rhs = pending[$1].fraction
            return lhs == rhs ? $0 < $1 : lhs > rhs
        }
        for index in order.prefix(Int(remainder)) {
            pending[index].whole += 1
        }

        var result: [Posting] = []
        for part in pending where part.whole > 0 {
            if let index = result.firstIndex(where: { $0.accountID == part.accountID }) {
                result[index].amount += part.whole
            } else {
                result.append(Posting(accountID: part.accountID, amount: part.whole))
            }
        }
        return result
    }
}

extension Allocation {
    var decimalPercent: Decimal? {
        guard percent.isFinite, percent > 0, percent <= 100 else { return nil }
        return Decimal(string: String(percent), locale: Locale(identifier: "en_US_POSIX"))
    }
}

public struct Plan: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var kind: CategoryKind
    public var title: String
    public var amount: Money
    public var date: Date
    public var accountID: UUID
    public var categoryID: UUID?
    public var allocations: [Allocation]
    public var note: String
    public var recurrence: PlanRecurrence?
    // Optional so ledgers saved before occurrence skips decode without migration.
    var skippedDates: [Date]?
    var deletedDates: [Date]?

    public init(
        id: UUID = UUID(),
        kind: CategoryKind,
        title: String,
        amount: Money,
        date: Date,
        accountID: UUID,
        categoryID: UUID? = nil,
        allocations: [Allocation] = [],
        note: String = "",
        recurrence: PlanRecurrence? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.amount = amount
        self.date = date
        self.accountID = accountID
        self.categoryID = categoryID
        self.allocations = allocations
        self.note = note
        self.recurrence = recurrence
    }

    public func isSkipped(on date: Date, calendar: Calendar = .current) -> Bool {
        skippedDates?.contains { calendar.isDate($0, inSameDayAs: date) } ?? false
    }

    func isDeleted(on date: Date, calendar: Calendar) -> Bool {
        recurrence != nil && (deletedDates?.contains { calendar.isDate($0, inSameDayAs: date) } ?? false)
    }

    func isExcluded(on date: Date, calendar: Calendar) -> Bool {
        isSkipped(on: date, calendar: calendar) || isDeleted(on: date, calendar: calendar)
    }
}

public struct Goal: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var target: Money
    public var saved: Money
    public var accountID: UUID?
    public var date: Date?
    public var icon: String
    public var color: String
    public var savingsAccountID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        target: Money,
        saved: Money = 0,
        accountID: UUID? = nil,
        date: Date? = nil,
        icon: String = "target",
        color: String = "neutral",
        savingsAccountID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.saved = saved
        self.accountID = accountID
        self.date = date
        self.icon = icon
        self.color = color
        self.savingsAccountID = savingsAccountID
    }
}

public struct Debt: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var direction: DebtDirection
    public var amount: Money
    public var date: Date
    public var dueDate: Date?
    public var note: String
    public var accountID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        direction: DebtDirection,
        amount: Money,
        date: Date = Date(),
        dueDate: Date? = nil,
        note: String = "",
        accountID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.direction = direction
        self.amount = amount
        self.date = date
        self.dueDate = dueDate
        self.note = note
        self.accountID = accountID
    }
}
