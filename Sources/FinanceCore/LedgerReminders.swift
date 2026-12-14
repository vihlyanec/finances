import Foundation

public struct LedgerReminder: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case income, expense, debtOwed, debtReceivable
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let amount: Money
    public let date: Date
}

public extension Ledger {
    /// Returns unpaid reminders for the specified days, including both endpoints.
    /// A separate limit for recurring plans leaves the dates of one-time items unrestricted.
    func reminders(
        from start: Date,
        through end: Date,
        repeatingThrough: Date? = nil,
        calendar: Calendar = .current
    ) -> [LedgerReminder] {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        guard first <= last else { return [] }

        let recurringEnd = repeatingThrough.map { min(last, calendar.startOfDay(for: $0)) } ?? last
        let actuals = actualsByOccurrence(through: .distantFuture, calendar: calendar)
        var reminders: [LedgerReminder] = []
        for plan in plans {
            let lastDueDate = plan.recurrence == nil ? last : recurringEnd
            for due in plan.scheduledDates(from: first, through: lastDueDate, calendar: calendar) {
                guard !plan.isExcluded(on: due, calendar: calendar) else { continue }
                let occurrence = PlanOccurrence.ID(planID: plan.id, date: due)
                let remaining = plan.amount - actuals[occurrence, default: 0]
                guard remaining > 0 else { continue }
                reminders.append(LedgerReminder(
                    id: datedReminderID("plan", id: plan.id, date: due, calendar: calendar),
                    kind: plan.kind == .income ? .income : .expense,
                    title: plan.title,
                    amount: remaining,
                    date: due
                ))
            }
        }

        let repaymentKinds = Dictionary(debts.map { ($0.id, $0.direction.repaymentKind) },
                                        uniquingKeysWith: { first, _ in first })
        let repayments = entries.reduce(into: [UUID: Money]()) { totals, entry in
            if let debtID = entry.debtID, entry.kind == repaymentKinds[debtID] {
                totals[debtID, default: 0] += entry.amount
            }
        }
        for debt in debts {
            guard let dueDate = debt.dueDate else { continue }
            let due = calendar.startOfDay(for: dueDate)
            let remaining = debt.amount - repayments[debt.id, default: 0]
            guard (first...last).contains(due), remaining > 0 else { continue }
            reminders.append(LedgerReminder(
                id: datedReminderID("debt", id: debt.id, date: due, calendar: calendar),
                kind: debt.direction == .iOwe ? .debtOwed : .debtReceivable,
                title: debt.name,
                amount: remaining,
                date: due
            ))
        }

        return reminders.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }
}

private func datedReminderID(_ subject: String, id: UUID, date: Date, calendar: Calendar) -> String {
    let day = calendar.dateComponents([.era, .year, .month, .day], from: date)
    let dayID = [day.era, day.year, day.month, day.day].map { String($0 ?? 0) }.joined(separator: "-")
    return "\(subject)-\(id.uuidString)-\(dayID)"
}
