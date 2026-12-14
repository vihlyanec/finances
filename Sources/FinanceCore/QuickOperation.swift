import Foundation

public struct QuickOperationDraft {
    public let kind: EntryKind
    public let date: Date
    public let title: String
    public let amount: Money?
    public let accountID: UUID?
    public let destinationID: UUID?
    public let categoryID: UUID?
    public let allocations: [Allocation]
    public let dueDate: Date?
    public let rememberAllocations: Bool

    public init(
        kind: EntryKind, date: Date, title: String, amount: Money?, accountID: UUID?,
        destinationID: UUID? = nil, categoryID: UUID? = nil, allocations: [Allocation] = [],
        dueDate: Date? = nil, rememberAllocations: Bool = false
    ) {
        self.kind = kind
        self.date = date
        self.title = title
        self.amount = amount
        self.accountID = accountID
        self.destinationID = destinationID
        self.categoryID = categoryID
        self.allocations = allocations
        self.dueDate = dueDate
        self.rememberAllocations = rememberAllocations
    }

    public func validation(in ledger: Ledger, now: Date = Date(), calendar: Calendar = .current) throws {
        guard let amount, amount > 0 else { throw QuickOperationError.missingAmount }
        guard let accountID, ledger.activeAccounts.contains(where: { $0.id == accountID }) else {
            throw QuickOperationError.missingAccount
        }

        let isFuture = calendar.startOfDay(for: date) > calendar.startOfDay(for: now)
        switch kind {
        case .income, .expense:
            break
        case .transfer:
            guard !isFuture else { throw QuickOperationError.futureTransfer }
            guard let destinationID, ledger.activeAccounts.contains(where: { $0.id == destinationID }) else {
                throw QuickOperationError.missingDestination
            }
            guard accountID != destinationID else { throw QuickOperationError.sameAccount }
        case .debtIn, .debtOut:
            guard !isFuture else { throw QuickOperationError.futureDebt }
            guard !cleanTitle.isEmpty else { throw QuickOperationError.missingPerson }
            if let dueDate, calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: date) {
                throw QuickOperationError.dueBeforeDebt
            }
        default:
            throw QuickOperationError.unsupported
        }
    }

    public func save(to ledger: inout Ledger, now: Date = Date(), calendar: Calendar = .current) throws {
        try validation(in: ledger, now: now, calendar: calendar)
        guard let amount else { throw QuickOperationError.missingAmount }
        guard let accountID else { throw QuickOperationError.missingAccount }

        let isToday = calendar.isDate(date, inSameDayAs: now)
        let isFuture = calendar.startOfDay(for: date) > calendar.startOfDay(for: now)
        let entryDate = isToday ? now : date
        let categoryKind: CategoryKind? = switch kind {
        case .income: .income
        case .expense: .expense
        default: nil
        }
        let category = ledger.categories.first { $0.id == categoryID && $0.kind == categoryKind }
        let title = cleanTitle.isEmpty ? (category?.name ?? defaultTitle) : cleanTitle
        let incomeAllocations = kind == .income ? allocations : []
        var updated = ledger

        if isFuture, let categoryKind {
            try updated.add(Plan(
                kind: categoryKind, title: title, amount: amount, date: date,
                accountID: accountID, categoryID: category?.id, allocations: incomeAllocations
            ), calendar: calendar)
        } else {
            var debt: Debt?
            if kind == .debtIn || kind == .debtOut {
                let newDebt = Debt(
                    name: title, direction: kind == .debtIn ? .iOwe : .owedToMe,
                    amount: amount, date: entryDate, dueDate: dueDate, accountID: accountID
                )
                updated.debts.append(newDebt)
                debt = newDebt
            }

            try updated.add(Entry(
                kind: kind, title: title, amount: amount, date: entryDate,
                accountID: accountID, categoryID: category?.id,
                destinationID: kind == .transfer ? destinationID : nil,
                allocations: incomeAllocations, debtID: debt?.id
            ), calendar: calendar)
        }
        if rememberAllocations && !incomeAllocations.isEmpty {
            updated.allocations = incomeAllocations
        }
        ledger = updated
    }

    private var cleanTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var defaultTitle: String {
        switch kind {
        case .income: "Доход"
        case .transfer: "Перевод"
        default: "Расход"
        }
    }
}

private enum QuickOperationError: LocalizedError {
    case missingAmount, missingAccount, missingDestination, sameAccount
    case missingPerson, dueBeforeDebt, futureTransfer, futureDebt, unsupported

    var errorDescription: String? {
        switch self {
        case .missingAmount: "Введите положительную сумму после =."
        case .missingAccount: "Выберите счёт."
        case .missingDestination: "Выберите счёт зачисления."
        case .sameAccount: "Выберите разные счета для перевода."
        case .missingPerson: "Укажите имя человека."
        case .dueBeforeDebt: "Срок возврата не может быть раньше даты долга."
        case .futureTransfer: "Для перевода выберите сегодняшнюю или прошедшую дату."
        case .futureDebt: "Для долга выберите сегодняшнюю или прошедшую дату."
        case .unsupported: "Выберите расход, доход, перевод или долг."
        }
    }
}
