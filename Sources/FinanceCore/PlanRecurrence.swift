import Foundation

public enum PlanRecurrence: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case daily, weekly, biweekly, monthly, yearly

    public var id: String { rawValue }
}

public struct PlanOccurrence: Identifiable, Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public let planID: UUID
        public let date: Date
    }

    public let plan: Plan
    public let date: Date
    /// False for a date retained in history solely because linked operations exist.
    public let isScheduled: Bool
    public let isSkipped: Bool

    public var id: ID { ID(planID: plan.id, date: date) }

    public init(plan: Plan, date: Date, calendar: Calendar = .current) {
        self.init(plan: plan, date: date, isScheduled: true, calendar: calendar)
    }

    init(plan: Plan, date: Date, isScheduled: Bool, calendar: Calendar) {
        self.plan = plan
        self.date = calendar.startOfDay(for: date)
        self.isScheduled = isScheduled && !plan.isDeleted(on: date, calendar: calendar)
        self.isSkipped = self.isScheduled && plan.isSkipped(on: date, calendar: calendar)
    }
}

public extension Ledger {
    /// Expands plans only inside the requested dates, including both endpoints.
    func plannedOccurrences(
        from firstDate: Date,
        through lastDate: Date,
        calendar: Calendar = .current
    ) -> [PlanOccurrence] {
        let first = calendar.startOfDay(for: firstDate)
        let last = calendar.startOfDay(for: lastDate)
        guard first <= last else { return [] }

        var occurrences: [PlanOccurrence] = []
        var included = Set<PlanOccurrence.ID>()
        let plansByID = self.plansByID
        for plan in plans {
            for date in plan.scheduledDates(from: first, through: last, calendar: calendar) {
                let occurrence = PlanOccurrence(plan: plan, date: date, calendar: calendar)
                if occurrence.isScheduled && included.insert(occurrence.id).inserted {
                    occurrences.append(occurrence)
                }
            }
        }

        // An edit to the rule must not hide a fact recorded against an earlier date.
        for entry in entries {
            guard let dueDate = entry.planOccurrenceDate,
                  let planID = entry.planID, let plan = plansByID[planID] else { continue }
            let date = calendar.startOfDay(for: dueDate)
            guard date >= first, date <= last, !plan.isDeleted(on: date, calendar: calendar) else { continue }
            let occurrence = PlanOccurrence(plan: plan, date: date, isScheduled: false, calendar: calendar)
            if included.insert(occurrence.id).inserted {
                occurrences.append(occurrence)
            }
        }

        return occurrences.sorted { $0.date < $1.date }
    }

    /// Once the full amount is recorded, the occurrence can be managed through its linked operations.
    func pendingPlanOccurrences(
        _ occurrences: [PlanOccurrence],
        calendar: Calendar = .current
    ) -> [PlanOccurrence] {
        let recorded = actualsByOccurrence(through: .distantFuture, calendar: calendar)
        return occurrences.filter {
            $0.isScheduled && !$0.isSkipped && recorded[$0.id, default: 0] < $0.plan.amount
        }
    }

    func skippedPlanOccurrences(calendar: Calendar = .current) -> [PlanOccurrence] {
        plans.flatMap { plan in
            let dates = Set((plan.skippedDates ?? []).map { calendar.startOfDay(for: $0) })
            return dates.map { PlanOccurrence(plan: plan, date: $0, calendar: calendar) }.filter(\.isSkipped)
        }
        .sorted { $0.date > $1.date }
    }

    func actual(
        for occurrence: PlanOccurrence,
        through date: Date = Date(),
        calendar: Calendar = .current
    ) -> Money {
        let day = calendar.startOfDay(for: date)
        let anchor = plans.first { $0.id == occurrence.plan.id }?.date ?? occurrence.plan.date
        return entries.reduce(into: 0) { total, entry in
            if entry.planID == occurrence.plan.id, calendar.startOfDay(for: entry.date) <= day,
               calendar.startOfDay(for: entry.planOccurrenceDate ?? anchor) == occurrence.date {
                total += entry.amount
            }
        }
    }

    func actualsByOccurrence(
        through date: Date = Date(),
        calendar: Calendar = .current
    ) -> [PlanOccurrence.ID: Money] {
        let plans = plansByID
        let day = calendar.startOfDay(for: date)
        var actuals: [PlanOccurrence.ID: Money] = [:]
        for entry in entries {
            if let id = occurrenceID(for: entry, plansByID: plans, calendar: calendar),
               calendar.startOfDay(for: entry.date) <= day {
                actuals[id, default: 0] += entry.amount
            }
        }
        return actuals
    }
}

extension Ledger {
    var plansByID: [UUID: Plan] {
        Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func occurrenceID(
        for entry: Entry, plansByID: [UUID: Plan], calendar: Calendar
    ) -> PlanOccurrence.ID? {
        guard let planID = entry.planID, let plan = plansByID[planID] else { return nil }
        let date = calendar.startOfDay(for: entry.planOccurrenceDate ?? plan.date)
        return PlanOccurrence.ID(planID: planID, date: date)
    }
}

extension Plan {
    func scheduledDates(from first: Date, through last: Date, calendar: Calendar) -> [Date] {
        guard first <= last else { return [] }
        let anchor = calendar.startOfDay(for: date)
        guard let recurrence else {
            return (first...last).contains(anchor) ? [anchor] : []
        }
        let schedule = RecurrenceSchedule(anchor: anchor, recurrence: recurrence, calendar: calendar)
        return schedule.dates(from: first, through: last)
    }

    func lastScheduledDate(before date: Date, calendar: Calendar) -> Date? {
        guard let recurrence else { return nil }
        let schedule = RecurrenceSchedule(anchor: self.date, recurrence: recurrence, calendar: calendar)
        return schedule.lastDate(before: date)
    }
}

private struct RecurrenceSchedule {
    let anchor: Date
    let component: Calendar.Component
    let step: Int
    let calendar: Calendar

    init(anchor: Date, recurrence: PlanRecurrence, calendar: Calendar) {
        self.anchor = calendar.startOfDay(for: anchor)
        self.calendar = calendar
        switch recurrence {
        case .daily: (component, step) = (.day, 1)
        case .weekly: (component, step) = (.day, 7)
        case .biweekly: (component, step) = (.day, 14)
        case .monthly: (component, step) = (.month, 1)
        case .yearly: (component, step) = (.year, 1)
        }
    }

    func dates(from first: Date, through last: Date) -> [Date] {
        guard let initial = firstDate(onOrAfter: first) else { return [] }
        var index = initial.index
        var due = initial.date
        var dates: [Date] = []
        while due <= last {
            dates.append(due)
            index += 1
            guard let next = date(at: index), next > due else { break }
            due = next
        }
        return dates
    }

    func lastDate(before limit: Date) -> Date? {
        guard let next = firstDate(onOrAfter: limit), next.index > 0,
              let previous = date(at: next.index - 1), previous < limit else { return nil }
        return previous
    }

    private func firstDate(onOrAfter limit: Date) -> (index: Int, date: Date)? {
        guard limit > anchor else { return (0, anchor) }
        let start = periodStart(for: anchor)
        let end = periodStart(for: limit)
        let elapsed = calendar.dateComponents([component], from: start, to: end).value(for: component) ?? 0
        // Jump directly to the requested range rather than visiting all dates since creation.
        var index = max(0, elapsed / step)
        while let date = date(at: index) {
            if date >= limit { return (index, date) }
            index += 1
        }
        return nil
    }

    private func date(at index: Int) -> Date? {
        if index == 0 { return anchor }
        let (offset, overflow) = index.multipliedReportingOverflow(by: step)
        guard !overflow, let shifted = calendar.date(byAdding: component, value: offset, to: periodStart(for: anchor)) else {
            return nil
        }
        if component == .day { return calendar.startOfDay(for: shifted) }

        let month = periodStart(for: shifted)
        guard let days = calendar.range(of: .day, in: .month, for: month) else { return nil }
        // Clamp to the current month's last day, always using the original day as the anchor.
        let day = min(calendar.component(.day, from: anchor), days.count)
        return calendar.date(byAdding: .day, value: day - 1, to: month).map { calendar.startOfDay(for: $0) }
    }

    private func periodStart(for date: Date) -> Date {
        if component == .day { return calendar.startOfDay(for: date) }
        return calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}
