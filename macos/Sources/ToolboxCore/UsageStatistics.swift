import Foundation

public struct UsageSession: Codable {
    public let opened: Date
    public var end: Date
    public init(opened: Date, end: Date) { self.opened = opened; self.end = end }
}

public struct PluginUsage: Codable {
    public var name: String
    public var sessions: [UsageSession] = []
    public init(name: String) { self.name = name }
    public var count: Int { sessions.count }
    public var duration: TimeInterval { sessions.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.opened)) } }
    public var lastUsed: Date? { sessions.last?.opened }
}

public enum UsageRange: Int, CaseIterable {
    case today, week, month, quarter, year, all

    public func start(at now: Date, earliest: Date?, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .today: return today
        case .week: return calendar.date(byAdding: .day, value: -6, to: today)!
        case .month: return calendar.date(byAdding: .day, value: -29, to: today)!
        case .quarter: return calendar.date(byAdding: .day, value: -89, to: today)!
        case .year: return calendar.date(byAdding: .year, value: -1, to: today)!
        case .all: return calendar.startOfDay(for: min(earliest ?? now, now))
        }
    }
}

public struct UsageBucket {
    public let start: Date
    public let end: Date
    public var count = 0
    public var duration: TimeInterval = 0
}

public struct UsageTotals {
    public var count = 0
    public var duration: TimeInterval = 0
}

public struct UsageReport {
    public var buckets: [UsageBucket]
    public var details: [String: UsageTotals]
}

public enum UsageStatistics {
    public static func series(_ records: [PluginUsage], range: UsageRange, now: Date = Date(), calendar: Calendar = .current) -> [UsageBucket] {
        let indexed = Dictionary(uniqueKeysWithValues: records.enumerated().map { (String($0.offset), $0.element) })
        return report(indexed, selected: nil, range: range, now: now, calendar: calendar).buckets
    }

    /// One pass produces the selected chart and all per-app rows. Only crossing sessions visit multiple buckets.
    public static func report(_ records: [String: PluginUsage], selected: String?, range: UsageRange,
                              now: Date = Date(), calendar: Calendar = .current) -> UsageReport {
        let earliest = range == .all ? records.filter { selected == nil || $0.key == selected }.values
            .compactMap { $0.sessions.lazy.map(\.opened).min() }.min() : nil
        let start = range.start(at: now, earliest: earliest, calendar: calendar)
        let component: Calendar.Component = range == .today ? .hour
            : range == .year || (range == .all && now.timeIntervalSince(start) > 90 * 86400) ? .month : .day
        var cursor = calendar.dateInterval(of: component, for: start)!.start
        var buckets: [UsageBucket] = []
        while cursor <= now {
            let end = calendar.date(byAdding: component, value: 1, to: cursor)!
            buckets.append(UsageBucket(start: cursor, end: end))
            cursor = end
        }
        var details: [String: UsageTotals] = [:]
        for (id, record) in records {
            let inChart = selected == nil || selected == id
            var totals = UsageTotals(), bucketIndex = 0
            for session in record.sessions {
                guard session.opened <= now else { continue }
                let lower = max(start, session.opened), upper = min(now, session.end)
                let counted = range == .all || session.opened >= start
                if counted { totals.count += 1 }
                // The detail rows retain their all-time range even when another app is selected.
                totals.duration += max(0, upper.timeIntervalSince(range == .all ? session.opened : lower))
                guard inChart, counted || upper > lower else { continue }
                if lower < buckets[bucketIndex].start || lower >= buckets[bucketIndex].end {
                    var lo = 0, hi = buckets.count
                    while lo < hi {
                        let mid = (lo + hi) / 2
                        if buckets[mid].end <= lower { lo = mid + 1 } else { hi = mid }
                    }
                    bucketIndex = lo
                }
                if counted { buckets[bucketIndex].count += 1 }
                var i = bucketIndex, from = lower
                while from < upper {
                    let to = min(buckets[i].end, upper)
                    buckets[i].duration += to.timeIntervalSince(from)
                    from = to; i += 1
                }
            }
            details[id] = totals
        }
        return UsageReport(buckets: buckets, details: details)
    }
}
