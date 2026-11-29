import Foundation

/// Occurrence snapshots with incompatible units or goal types have independent progress.
public struct HabitProgress {
    private struct Key: Hashable {
        let id: String, kind: String, goal: String, unit: String
        init(_ h: Habit) { id = h.id; kind = h.kind; goal = h.goal; unit = h.goal == "each" ? "" : h.unit }
    }
    private struct Total { var count = 0; var amount = 0.0 }
    private var daily = [Key: [String: Double]]()
    private var weekly = [Key: [Date: [String: Total]]]()
    private let calendar: Calendar
    public init(_ records: [HabitOccurrence], calendar: Calendar) {
        self.calendar = calendar
        for row in records where row.status == "completed" {
            let key = Key(row.habit)
            daily[key, default: [:]][row.day, default: 0] += row.amount
            if let start = calendar.dateInterval(of: .weekOfYear, for: row.scheduledAt)?.start {
                weekly[key, default: [:]][start, default: [:]][row.day, default: Total()].count += 1
                weekly[key, default: [:]][start, default: [:]][row.day, default: Total()].amount += row.amount
            }
        }
    }
    public func suppressed(_ row: HabitOccurrence) -> Bool {
        let habit = row.habit, key = Key(habit)
        if habit.goal == "amount", (daily[key]?[row.day] ?? 0) >= habit.target { return true }
        guard habit.frequency == "weekly", let weeks = weekly[key],
              let date = HabitCalendar.date(row.day, calendar: calendar),
              let week = calendar.dateInterval(of: .weekOfYear, for: date),
              let days = weeks[week.start] else { return false }
        return days.values.filter { habit.goal == "each" ? $0.count >= habit.times.count : $0.amount >= habit.target }.count >= habit.weeklyDays
    }
}

public struct HabitSchedule {
    public var due: [HabitOccurrence], missed: [HabitOccurrence], next: Date?
    public init(store: HabitStore, preferences: HabitPreferences, now: Date = Date(), calendar: Calendar = .current) throws {
        let today = HabitCalendar.day(now, calendar: calendar)
        let from = HabitCalendar.adding(-7, to: today, calendar: calendar), through = HabitCalendar.adding(1, to: today, calendar: calendar)
        let all = try store.ensure(from: from, through: through, calendar: calendar, now: now)
        let progress = HabitProgress(all, calendar: calendar), active = Dictionary(uniqueKeysWithValues: try store.habits().map { ($0.id, $0) })
        let paused = try store.metadata("pausedDay") == today
        let candidates = all.filter { o in
            guard o.needsDelivery, let h = active[o.habit.id], !h.paused, !h.archived, o.nextAt >= h.effectiveAt, !progress.suppressed(o) else { return false }
            return true
        }.sorted { $0.nextAt < $1.nextAt }
        let lastSummary = Date(timeIntervalSince1970: Double(try store.metadata("lastSummary") ?? "0") ?? 0)
        let quiet = preferences.isQuiet(now, calendar: calendar)
        due = preferences.background && !paused && !quiet ? candidates.filter { $0.nextAt <= now && $0.nextAt >= now.addingTimeInterval(-120) } : []
        missed = preferences.background && !paused && !quiet ? candidates.filter { $0.nextAt < now.addingTimeInterval(-120) && $0.nextAt > lastSummary } : []
        next = candidates.first(where: { $0.nextAt > now })?.nextAt
    }
}
