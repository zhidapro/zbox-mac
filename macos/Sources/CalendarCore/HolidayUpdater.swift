import Foundation

struct HolidaySchedule: Decodable {
    let year: Int
    let papers: [String]
    let days: [HolidayDay]

    static func decode(_ data: Data, year: Int) throws -> HolidaySchedule {
        guard data.count <= 128 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.year == year, CalendarEngine.years.contains(year),
              !value.papers.isEmpty, value.papers.allSatisfy({
                  guard let url = URL(string: $0), let host = url.host else { return false }
                  return ["http", "https"].contains(url.scheme) && (host == "gov.cn" || host.hasSuffix(".gov.cn"))
              }), !value.days.isEmpty, value.days.count <= 366,
              Set(value.days.map(\.date)).count == value.days.count else { throw CocoaError(.fileReadCorruptFile) }
        for day in value.days {
            let parts = day.date.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, parts[0] == year, (1...12).contains(parts[1]), (1...31).contains(parts[2]),
                  CalendarEngine.key(CalendarEngine.date(parts[0], parts[1], parts[2])) == day.date,
                  !day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, day.name.count <= 80
            else { throw CocoaError(.fileReadCorruptFile) }
        }
        // Reject empty/partial next-year placeholders; never turn missing arrangements into coverage.
        let names = value.days.filter(\.isOffDay).map(\.name).joined(separator: "、")
        guard ["元旦", "春节", "清明", "劳动", "端午", "中秋", "国庆"].allSatisfy(names.contains) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }
}

/// Runs only while the calendar is open. The engine and disk cache are updated on the main actor.
@MainActor public final class HolidayUpdater {
    typealias Fetch = (Int) async throws -> (Data, Int)
    private let directory: URL
    private let engine: CalendarEngine
    private let fetch: Fetch
    private let changed: () -> Void
    private var nextChecks: [String: Date] = [:]
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var refreshing = false

    public convenience init(directory: URL, engine: CalendarEngine, changed: @escaping () -> Void) {
        self.init(directory: directory, engine: engine, fetch: Self.download, changed: changed)
    }
    init(directory: URL, engine: CalendarEngine, fetch: @escaping Fetch, changed: @escaping () -> Void) {
        self.directory = directory; self.engine = engine; self.fetch = fetch; self.changed = changed
        for year in 2024...CalendarEngine.years.upperBound {
            let url = directory.appendingPathComponent("\(year).json")
            if let data = try? Data(contentsOf: url), let schedule = try? HolidaySchedule.decode(data, year: year) {
                engine.replaceHolidays(schedule)
            }
        }
        if let data = try? Data(contentsOf: directory.appendingPathComponent("checks.json")),
           let checks = try? JSONDecoder().decode([String: Date].self, from: data) { nextChecks = checks }
    }
    public func start() {
        check()
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.check() }
            }
            timer?.tolerance = 60
        }
    }
    private func check() {
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.refreshIfNeeded()
            self?.task = nil
        }
    }
    public func stop() { timer?.invalidate(); timer = nil; task?.cancel(); task = nil }

    func refreshIfNeeded(now: Date = Date()) async {
        guard !refreshing else { return }
        refreshing = true; defer { refreshing = false }
        let year = CalendarEngine.calendar.component(.year, from: now)
        for year in [year, year + 1] where CalendarEngine.years.contains(year) {
            if let next = nextChecks[String(year)], next > now, next.timeIntervalSince(now) <= 86400 { continue }
            var delay: TimeInterval = 3600
            do {
                let (data, status) = try await fetch(year)
                try Task.checkCancellation()
                if status == 404 { delay = 86400 } // No announcement yet; keep the last known data.
                else {
                    guard status == 200 else { throw URLError(.badServerResponse) }
                    let schedule = try HolidaySchedule.decode(data, year: year)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try data.write(to: directory.appendingPathComponent("\(year).json"), options: .atomic)
                    engine.replaceHolidays(schedule); changed(); delay = 86400
                }
            } catch {
                if Task.isCancelled { return }
                // Offline or invalid responses must never replace a working snapshot.
            }
            nextChecks[String(year)] = now.addingTimeInterval(delay)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(nextChecks) {
                try? data.write(to: directory.appendingPathComponent("checks.json"), options: .atomic)
            }
        }
    }
    private static func download(_ year: Int) async throws -> (Data, Int) {
        let url = URL(string: "https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/\(year).json")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 128 * 1024 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (try Data(contentsOf: file), response.statusCode)
    }
}
