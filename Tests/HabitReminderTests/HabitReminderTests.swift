import XCTest
import CSQLite
@testable import HabitReminderCore

final class HabitReminderTests: XCTestCase {
    var root: URL!, store: HabitStore!, calendar: Calendar!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HabitStore(root: root); calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!; calendar.firstWeekday = 2
    }
    override func tearDownWithError() throws { store = nil; try? FileManager.default.removeItem(at: root) }
    func at(_ day: String, _ time: String) -> Date { HabitCalendar.instant(day: day, time: time, calendar: calendar)! }
    func habit(_ day: String = "2026-10-26", _ times: [String] = ["10:30"]) throws -> Habit {
        var h = Habit(); h.name = "喝水"; h.startDay = day; h.times = times; try store.save(h); return h
    }
    func testFirstHistoryDayUsesSelectedHabitAndHandlesEmptyHistory() throws {
        XCTAssertNil(try store.firstDay(for: ""))
        let early = try habit("2026-10-20"), late = try habit("2026-10-23")
        try store.ensure(from: "2026-10-20", through: "2026-10-25", calendar: calendar)
        XCTAssertEqual(try store.firstDay(for: early.id), "2026-10-20")
        XCTAssertEqual(try store.firstDay(for: late.id), "2026-10-23")
        XCTAssertEqual(try store.firstDay(for: ""), "2026-10-20")
        XCTAssertNil(try store.firstDay(for: "missing"))
    }
    func testHistoryAndPausingStayScopedToOneHabit() throws {
        var first = try habit("2026-10-26", ["10:30", "14:30"])
        let other = try habit("2026-10-26", ["10:30", "14:30"])
        try store.ensure(from: "2026-10-26", through: "2026-10-27", calendar: calendar)
        let rows = try store.allOccurrences()
        let own = rows.filter { $0.habit.id == first.id }
        XCTAssertEqual(try store.occurrences(for: first.id), own)
        XCTAssertTrue(try store.occurrences(for: "missing").isEmpty)
        first.paused = true
        let now = at("2026-10-26", "12:00")
        try store.save(first, now: now)
        XCTAssertEqual(try store.occurrences(for: first.id), own.filter { $0.scheduledAt < now })
        XCTAssertEqual(try store.occurrences(for: other.id), rows.filter { $0.habit.id == other.id })
    }
    func testStreakCountsScheduledDaysAcrossWeekendAndStopsAtFirstGap() throws {
        var item = try habit("2026-10-21")
        item.frequency = "weekdays"
        item.archived = true
        item.paused = true
        let days: Set<String> = ["2026-10-21", "2026-10-23", "2026-10-26"]
        XCTAssertEqual(HabitStatistics.currentStreak(for: item, metDays: days, today: "2026-10-26", calendar: calendar), 2)
        XCTAssertEqual(HabitStatistics.currentStreak(for: item, metDays: days, today: "2026-10-27", calendar: calendar), 2)
        XCTAssertEqual(HabitStatistics.currentStreak(for: item, metDays: days, today: "2026-10-28", calendar: calendar), 0)
        XCTAssertEqual(HabitStatistics.currentStreak(for: item, metDays: [], today: "2026-10-26", calendar: calendar), 0)
        item.startDay = "2026-10-26"
        XCTAssertEqual(HabitStatistics.currentStreak(for: item, metDays: days, today: "2026-10-26", calendar: calendar), 1)
    }
    func testSnoozeRestartAndUniqueCounts() throws {
        _ = try habit(); try store.ensure(from: "2026-10-26", through: "2026-10-26", calendar: calendar)
        let id = try XCTUnwrap(store.allOccurrences().first?.id)
        try store.update(id, action: "shown", now: at("2026-10-26", "10:30"))
        let op = UUID().uuidString
        try store.update(id, action: "snooze", minutes: 60, now: at("2026-10-26", "10:30"), operation: op, calendar: calendar)
        try store.update(id, action: "snooze", minutes: 60, now: at("2026-10-26", "10:30"), operation: op, calendar: calendar)
        store = nil; store = try HabitStore(root: root)
        XCTAssertEqual(try store.occurrence(id).nextAt, at("2026-10-26", "11:30"))
        try store.update(id, action: "shown", now: at("2026-10-26", "11:30")); try store.update(id, action: "complete", now: at("2026-10-26", "11:31"), calendar: calendar)
        let stats = HabitStatistics(try store.allOccurrences()); XCTAssertEqual(stats.reminders, 1); XCTAssertEqual(stats.completed, 1); XCTAssertEqual(stats.snoozed, 1)
        try store.update(id, action: "undo"); XCTAssertEqual(HabitStatistics(try store.allOccurrences()).completed, 0)
    }
    func testSnapshotAndEditOnlyFuture() throws {
        var h = try habit("2026-10-26", ["10:30", "14:30"]); try store.ensure(from: "2026-10-26", through: "2026-10-26", calendar: calendar)
        let old = try store.allOccurrences().first { $0.time == "10:30" }!
        try store.update(old.id, action: "complete", now: at("2026-10-26", "10:30"), calendar: calendar)
        h.target = 1000; h.times = ["10:30", "15:00"]; try store.save(h, now: at("2026-10-26", "12:00"))
        try store.ensure(from: "2026-10-26", through: "2026-10-26", calendar: calendar)
        let rows = try store.allOccurrences(); XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows.first { $0.time == "10:30" }?.habit.target, 2000); XCTAssertTrue(rows.contains { $0.time == "15:00" })
    }
    func testRemoveHabitDeletesItsPlansAndEventsWithoutAffectingOtherHabits() throws {
        let first = try habit("2026-10-26",["10:30","14:30"]), second = try habit()
        try store.ensure(from:"2026-10-26",through:"2026-10-27",calendar:calendar)
        let rows = try store.allOccurrences(), own = try XCTUnwrap(rows.first { $0.habit.id == first.id && $0.day == "2026-10-26" }), other = try XCTUnwrap(rows.first { $0.habit.id == second.id && $0.day == "2026-10-26" })
        try store.update(own.id,action:"shown",now:at("2026-10-26","10:30")); try store.update(own.id,action:"complete",now:at("2026-10-26","15:00"))
        try store.update(other.id,action:"shown",now:at("2026-10-26","10:30"))
        let kept = try store.allOccurrences().filter { $0.habit.id == second.id }, groups = try store.groups()
        try store.removeHabit(first.id)
        XCTAssertEqual(try store.habits().map(\.id),[second.id]); XCTAssertEqual(try store.allOccurrences(),kept); XCTAssertEqual(try store.groups(),groups)
        XCTAssertEqual(try eventCount(),1); XCTAssertThrowsError(try store.occurrence(own.id)); XCTAssertThrowsError(try store.removeHabit("missing"))
        store = nil; store = try HabitStore(root:root); try store.ensure(from:"2026-10-26",through:"2026-10-28",calendar:calendar)
        XCTAssertFalse(try store.allOccurrences().contains { $0.habit.id == first.id }); XCTAssertEqual(try eventCount(),1)
    }
    func testRemoveHabitRollsBackRecordsAndEventsIfDeletionFails() throws {
        let h = try habit(); try store.ensure(from:"2026-10-26",through:"2026-10-26",calendar:calendar)
        let row = try XCTUnwrap(store.allOccurrences().first); try store.update(row.id,action:"shown",now:at("2026-10-26","10:30"))
        let before = try store.allOccurrences()
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("rituals.sqlite").path,&db),SQLITE_OK); defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER deny_habit_delete BEFORE DELETE ON habits BEGIN SELECT RAISE(ABORT,'blocked'); END",nil,nil,nil),SQLITE_OK)
        XCTAssertThrowsError(try store.removeHabit(h.id)); XCTAssertEqual(try store.habits().map(\.id),[h.id]); XCTAssertEqual(try store.allOccurrences(),before); XCTAssertEqual(try eventCount(),1)
    }
    func eventCount() throws -> Int {
        var db: OpaquePointer?, query: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("rituals.sqlite").path,&db),SQLITE_OK); defer { sqlite3_finalize(query); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db,"SELECT COUNT(*) FROM events",-1,&query,nil),SQLITE_OK); XCTAssertEqual(sqlite3_step(query),SQLITE_ROW)
        return Int(sqlite3_column_int(query,0))
    }
    func testWeekdaysIntervalAndDST() throws {
        var h = Habit(); h.name = "起立"; h.startDay = "2026-10-23"; h.frequency = "weekdays"
        XCTAssertFalse(h.scheduled(on: "2026-10-24", calendar: calendar)); XCTAssertTrue(h.scheduled(on: "2026-10-26", calendar: calendar))
        h.frequency = "interval"; h.interval = 2; XCTAssertTrue(h.scheduled(on: "2026-10-25", calendar: calendar))
        var c = calendar!; c.timeZone = TimeZone(identifier: "America/New_York")!
        let spring = HabitCalendar.instant(day: "2026-03-08", time: "02:30", calendar: c)!
        XCTAssertEqual(c.component(.hour, from: spring), 3)
        let fall = HabitCalendar.instant(day: "2026-11-01", time: "01:30", calendar: c)!
        XCTAssertEqual(c.timeZone.secondsFromGMT(for: fall), -14400)
    }
    func testQuietPausedAndMissedDoNotCountAsDelivery() throws {
        _ = try habit("2026-10-26", ["07:00", "10:30"])
        let prefs = HabitPreferences(["backgroundReminders": "true"])
        XCTAssertTrue(prefs.isQuiet(at("2026-10-26", "07:30"), calendar: calendar))
        var result = try HabitSchedule(store: store, preferences: prefs, now: at("2026-10-26", "10:30"), calendar: calendar)
        XCTAssertEqual(result.due.count, 1); XCTAssertEqual(result.missed.count, 1); XCTAssertEqual(HabitStatistics(try store.allOccurrences()).reminders, 0)
        try store.setMetadata("pausedDay", "2026-10-26")
        result = try HabitSchedule(store: store, preferences: prefs, now: at("2026-10-26", "10:30"), calendar: calendar)
        XCTAssertTrue(result.due.isEmpty)
    }
    func testDailyGoalSuppressesLaterReminderAndGroupsRetainHistory() throws {
        var h = try habit("2026-10-26", ["10:30", "14:30"]); h.target = 250; try store.save(h, now: at("2026-10-26", "08:00"))
        try store.ensure(from: "2026-10-26", through: "2026-10-26", calendar: calendar)
        let first = try store.allOccurrences().first { $0.time == "10:30" }!
        try store.update(first.id, action: "complete", now: at("2026-10-26", "10:30"), calendar: calendar)
        let later = try store.allOccurrences().first { $0.time == "14:30" }!
        XCTAssertTrue(store.suppressed(later, all: try store.allOccurrences(), calendar: calendar))
        try store.removeGroup("health"); XCTAssertEqual(try store.habits().first?.group, "life"); XCTAssertEqual(try store.occurrence(first.id).habit.group, "health")
    }
    func testChangedHabitMeasurementDoesNotSuppressNewReminder() throws {
        var h = try habit("2026-10-27",["08:30"])
        try store.ensure(from:"2026-10-27",through:"2026-10-27",calendar:calendar)
        let old = try XCTUnwrap(store.allOccurrences().first)
        try store.update(old.id,action:"complete",now:at("2026-10-27","08:30"))
        h.kind = "run"; h.unit = "分钟"; h.target = 30; h.increment = 30; h.times = ["21:58"]
        try store.save(h,now:at("2026-10-27","21:57"))
        let schedule = try HabitSchedule(store:store,preferences:HabitPreferences(["backgroundReminders":"true"]),now:at("2026-10-27","21:58"),calendar:calendar)
        XCTAssertEqual(schedule.due.map(\.time),["21:58"],"Water check-ins in ml must not satisfy an exercise goal in minutes.")
        XCTAssertEqual(try store.occurrence(old.id).amount,250)
        XCTAssertEqual(try store.occurrence(old.id).habit.unit,"ml")
    }
    func testChangedMeasurementDoesNotMeetWeeklyQuota() throws {
        var h = try habit("2026-10-26",["08:30"])
        try store.ensure(from:"2026-10-26",through:"2026-10-26",calendar:calendar)
        let old = try XCTUnwrap(store.allOccurrences().first); try store.update(old.id,action:"complete",now:at("2026-10-26","08:30"))
        h.kind = "run"; h.unit = "分钟"; h.target = 30; h.increment = 30; h.times = ["21:58"]; h.frequency = "weekly"; h.weeklyDays = 1
        try store.save(h,now:at("2026-10-27","21:57"))
        let result = try HabitSchedule(store:store,preferences:HabitPreferences(["backgroundReminders":"true"]),now:at("2026-10-27","21:58"),calendar:calendar)
        XCTAssertEqual(result.due.map(\.time),["21:58"])
    }
    func testTimeAndTargetEditsRetainProgressWithSameMeasurement() throws {
        var h = try habit("2026-10-27",["08:30"])
        try store.ensure(from:"2026-10-27",through:"2026-10-27",calendar:calendar)
        let old = try XCTUnwrap(store.allOccurrences().first); try store.update(old.id,action:"complete",now:at("2026-10-27","08:30"))
        h.times = ["21:58"]; h.target = 250; try store.save(h,now:at("2026-10-27","21:57"))
        let result = try HabitSchedule(store:store,preferences:HabitPreferences(["backgroundReminders":"true"]),now:at("2026-10-27","21:58"),calendar:calendar)
        XCTAssertTrue(result.due.isEmpty)
        XCTAssertEqual(try store.occurrence(old.id).amount,250)
    }
    func testProgressSeparatesKindsUnitsAndGoalModes() {
        var original = Habit(); var changed = original
        changed.kind = "book"; XCTAssertFalse(original.sharesProgress(with:changed))
        changed = original; changed.unit = "杯"; XCTAssertFalse(original.sharesProgress(with:changed))
        changed = original; changed.goal = "each"; XCTAssertFalse(original.sharesProgress(with:changed))
        original.goal = "each"; original.unit = "次"; changed = original; changed.unit = "times"
        XCTAssertTrue(original.sharesProgress(with:changed))
        changed.times = ["11:00"]; changed.target = 100; changed.revision += 1
        XCTAssertTrue(original.sharesProgress(with:changed))
    }
    func testBackupRestoreAndInvalidBackup() throws {
        _ = try habit(); let backup = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: backup) }
        try store.backup(to: backup, settings: ["quietEnabled": "true"]); try store.clear(); XCTAssertTrue(try store.habits().isEmpty)
        XCTAssertEqual(try store.restore(from: backup)?["quietEnabled"], "true"); XCTAssertEqual(try store.habits().count, 1)
        let bad = root.appendingPathComponent("bad"); try Data("not sqlite".utf8).write(to: bad)
        XCTAssertThrowsError(try store.restore(from: bad)); XCTAssertEqual(try store.habits().count, 1)
    }
    func testCloseReminderRequiresOptIn() {
        XCTAssertFalse(HabitPreferences([:]).closeReminder)
        XCTAssertFalse(HabitPreferences(["closeReminder": "false"]).closeReminder)
        XCTAssertTrue(HabitPreferences(["closeReminder": "true"]).closeReminder)
    }

    func testSoundPreferencesKeepExplicitMuteAndFallbackForOldSettings() {
        let fresh = HabitPreferences([:])
        XCTAssertTrue(fresh.sound); XCTAssertEqual(fresh.soundName, "Glass")
        let muted = HabitPreferences(["sound":"false", "soundName":"Ping"])
        XCTAssertFalse(muted.sound); XCTAssertEqual(muted.soundName, "Ping")
        XCTAssertEqual(HabitPreferences(["soundName":"missing-sound"]).soundName, "Glass")
    }
    func testMultipleWindowsUseIndependentIntervalsAndDeduplicateSharedEndpoints() throws {
        var h = Habit(); h.name = "分段喝水"; h.reminderMode = "interval"
        h.windows = [.init(start:"14:00",end:"16:00",minutes:60), .init(start:"09:00",end:"10:00",minutes:30), .init(start:"10:00",end:"11:00",minutes:60)]
        try store.save(h)
        let saved = try XCTUnwrap(store.habits().first)
        XCTAssertEqual(saved.times,["09:00","09:30","10:00","11:00","14:00","15:00","16:00"])
        XCTAssertEqual(saved.windows,h.windows)
        store = nil; store = try HabitStore(root:root)
        XCTAssertEqual(try store.habits().first?.windows,h.windows)
        try store.ensure(from:h.startDay,through:h.startDay,calendar:calendar)
        XCTAssertEqual(try store.allOccurrences().count,7)
        XCTAssertEqual(try store.allOccurrences().filter { $0.time == "10:00" }.count,1)
    }
    func testOverlappingWindowsAndInvalidRangesCannotBeSaved() throws {
        var h = Habit(); h.name = "阅读"; h.reminderMode = "interval"
        for ranges: [HabitReminderWindow] in [
            [.init(start:"09:00",end:"12:00"), .init(start:"11:00",end:"13:00")],
            [.init(start:"09:00",end:"12:00"), .init(start:"09:30",end:"10:00")],
            [.init(start:"09:00",end:"12:00"), .init(start:"09:00",end:"12:00")],
            [.init(start:"22:00",end:"08:00")], [.init(start:"09:00",end:"09:00")],
            [.init(start:"25:00",end:"26:00")], [.init(minutes:14)], [.init(minutes:721)], []
        ] {
            h.windows = ranges; XCTAssertThrowsError(try store.save(h))
        }
        XCTAssertTrue(try store.habits().isEmpty)
        h.windows = [.init(start:"00:00",end:"23:59",minutes:15)]
        XCTAssertThrowsError(try store.save(h))
    }
    func testLegacySingleWindowDecodesWithoutMigrationAndKeepsItsTimes() throws {
        var h = Habit(); h.name = "旧习惯"; h.reminderMode = "interval"; h.windowStart = "08:00"; h.windowEnd = "09:30"; h.windowMinutes = 45
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(h)) as? [String:Any]); json.removeValue(forKey:"windows")
        let legacy = try JSONDecoder().decode(Habit.self,from:JSONSerialization.data(withJSONObject:json))
        XCTAssertNil(legacy.windows); XCTAssertEqual(try legacy.intervalTimes(),["08:00","08:45","09:30"])
        try store.save(legacy)
        XCTAssertEqual(try store.habits().first?.times,["08:00","08:45","09:30"])
    }
    func testWindowEditPreservesDeliveredSnapshotAndBackupRestoresAllWindows() throws {
        var h = try habit("2026-10-26"); h.reminderMode = "interval"; h.windows = [.init(start:"09:00",end:"10:00",minutes:30),.init(start:"14:00",end:"15:00",minutes:60)]
        try store.save(h,now:at("2026-10-26","08:00")); try store.ensure(from:"2026-10-26",through:"2026-10-26",calendar:calendar)
        let shown = try XCTUnwrap(store.allOccurrences().first { $0.time == "09:00" })
        try store.update(shown.id,action:"shown",now:at("2026-10-26","09:00"))
        h.windows = [.init(start:"09:00",end:"10:00",minutes:30),.init(start:"16:00",end:"17:00",minutes:30)]
        try store.save(h,now:at("2026-10-26","12:00")); try store.ensure(from:"2026-10-26",through:"2026-10-26",calendar:calendar)
        let rows = try store.allOccurrences()
        XCTAssertEqual(try store.occurrence(shown.id).habit.windows?.last?.start,"14:00")
        XCTAssertFalse(rows.contains { $0.time == "14:00" }); XCTAssertTrue(rows.contains { $0.time == "16:30" })
        let backup = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".zboxhabits"); defer { try? FileManager.default.removeItem(at:backup) }
        try store.backup(to:backup,settings:[:]); try store.clear(); _ = try store.restore(from:backup)
        XCTAssertEqual(try store.habits().first?.windows,h.windows)
        XCTAssertEqual(try store.allOccurrences(),rows)
    }
    func testBackupRetainsSoundChoiceAndMute() throws {
        _ = try habit(); let backup = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".zboxhabits")
        defer { try? FileManager.default.removeItem(at: backup) }
        try store.backup(to: backup, settings: ["sound":"false", "soundName":"Bottle"])
        let restored = HabitPreferences(try XCTUnwrap(store.restore(from: backup)))
        XCTAssertFalse(restored.sound); XCTAssertEqual(restored.soundName, "Bottle")
    }
    func testValidationAndTransactionRollback() throws {
        var h = Habit(); h.name = "bad"; h.times = ["25:88"]; XCTAssertThrowsError(try store.save(h))
        XCTAssertThrowsError(try store.transaction { try store.setMetadata("rollback", "yes"); throw HabitError.invalid("test") })
        XCTAssertNil(try store.metadata("rollback"))
    }
    func testWeeklyQuotaAndCrossMidnightSnooze() throws {
        var h = try habit("2026-10-26", ["10:30"]); h.goal = "each"; h.frequency = "weekly"; h.weeklyDays = 1
        try store.save(h, now: at("2026-10-26", "08:00")); try store.ensure(from: "2026-10-26", through: "2026-10-28", calendar: calendar)
        let first = try store.allOccurrences().first { $0.day == "2026-10-26" }!
        try store.update(first.id, action: "complete", now: at("2026-10-26", "10:30"), calendar: calendar)
        let later = try store.allOccurrences().first { $0.day == "2026-10-27" }!
        XCTAssertTrue(store.suppressed(later, all: try store.allOccurrences(), calendar: calendar))
        try store.update(first.id, action: "undo")
        try store.update(first.id, action: "snooze", minutes: 60, now: at("2026-10-26", "23:50"), calendar: calendar)
        XCTAssertEqual(try store.occurrence(first.id).nextAt, at("2026-10-27", "00:50"))
        var changedZone = calendar!; changedZone.timeZone = TimeZone(identifier: "Europe/London")!
        try store.ensure(from: "2026-10-26", through: "2026-10-28", calendar: changedZone, now: at("2026-10-26", "23:51"))
        XCTAssertEqual(try store.occurrence(first.id).nextAt, at("2026-10-27", "00:50"))
        XCTAssertEqual(try store.occurrence(later.id).zone, "Europe/London")
    }
    func testInvalidBackupPreferencesLeaveCurrentDataIntact() throws {
        _ = try habit(); let backup = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".zboxhabits")
        defer { try? FileManager.default.removeItem(at: backup) }
        try store.backup(to: backup, settings: ["quietEnabled":"true"])
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(backup.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE metadata SET value='broken' WHERE key='backup-settings'", nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        XCTAssertThrowsError(try store.restore(from: backup)); XCTAssertEqual(try store.habits().count, 1)
        XCTAssertEqual(sqlite3_open(backup.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA user_version=99", nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        XCTAssertThrowsError(try store.restore(from: backup)); XCTAssertEqual(try store.habits().count, 1)
    }

    func testResumingHabitDoesNotReplayPausedTimes() throws {
        var h = try habit("2026-10-26", ["10:30", "14:30"])
        try store.ensure(from: "2026-10-26", through: "2026-10-26", calendar: calendar)
        h.paused = true; try store.save(h, now: at("2026-10-26", "10:00"))
        h.paused = false; try store.save(h, now: at("2026-10-26", "10:31"))
        let result = try HabitSchedule(store: store, preferences: HabitPreferences(["backgroundReminders":"true"]), now: at("2026-10-26", "10:31"), calendar: calendar)
        XCTAssertTrue(result.due.isEmpty); XCTAssertEqual(result.next, at("2026-10-26", "14:30"))
        XCTAssertTrue(try store.allOccurrences().contains { $0.time == "10:30" })
    }

    func testGroupBatchDeleteRenameSwapAndRestart() throws {
        let h = try habit()
        var other = Habit(); other.name = "阅读"; other.group = "growth"; other.startDay = h.startDay; try store.save(other)
        let order = try store.habits().map(\.id)
        try store.ensure(from:"2026-10-26",through:"2026-10-26",calendar:calendar)
        let record = try XCTUnwrap(store.allOccurrences().first { $0.habit.id == h.id })
        let custom = HabitGroup(name:"晨间习惯")
        var groups = try store.groups().filter { $0.id != "health" }
        groups[groups.firstIndex { $0.id == "growth" }!].name = "身心健康"
        groups[groups.firstIndex { $0.id == "life" }!].name = "其他"
        groups.append(custom); try store.saveGroups(groups)
        XCTAssertEqual(try store.habits().map(\.id),order)
        XCTAssertEqual(try store.habits().first { $0.id == h.id }?.group,"life")
        XCTAssertEqual(try store.occurrence(record.id).habit.group,"health")
        store = nil; store = try HabitStore(root:root)
        XCTAssertEqual(try store.groups(),groups); XCTAssertFalse(try store.groups().contains { $0.id == "health" })
        let first = groups[0].name; groups[0].name = groups[1].name; groups[1].name = first
        try store.saveGroups(groups); XCTAssertEqual(try store.groups(),groups)
    }
    func testInvalidGroupBatchKeepsAllData() throws {
        _ = try habit(); let original = try store.groups()
        var invalid = original; invalid[0].name = " "; XCTAssertThrowsError(try store.saveGroups(invalid))
        invalid = original; invalid[0].name = String(repeating:"长",count:21); XCTAssertThrowsError(try store.saveGroups(invalid))
        invalid = original; invalid[0].name = "Health"; invalid[1].name = " health "; XCTAssertThrowsError(try store.saveGroups(invalid))
        XCTAssertThrowsError(try store.saveGroups(original.filter { $0.id != "life" }))
        XCTAssertThrowsError(try store.saveGroups(original+[original[0]]))
        XCTAssertEqual(try store.groups(),original); XCTAssertEqual(try store.habits().first?.group,"health")
    }

}
