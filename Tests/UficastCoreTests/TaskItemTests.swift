import Foundation
import Testing
import UficastCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let locale = Locale(identifier: "en_US")

private func date(_ iso: String, calendar: Calendar = utc) -> Date {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let text = iso.count == 10 ? iso + " 00:00:00" : iso.count == 16 ? iso + ":00" : iso
    return formatter.date(from: text)!
}

private func task(_ text: String = "Report for Anna", due: Date, hasTime: Bool = false,
                  createdAt: Date = Date(timeIntervalSince1970: 0), id: UUID = UUID()) -> TaskItem {
    TaskItem(id: id, text: text, title: nil, due: due, dueHasTime: hasTime, dueIsDefault: false,
             createdAt: createdAt, completedAt: nil, enrichment: .done)
}

@Test func newTaskGetsSevenDayDateOnlyDefault() {
    let created = TaskItem.new(text: "  Report for Anna \n", now: date("2026-12-03 15:00:00"), calendar: utc)
    #expect(created.text == "Report for Anna")
    #expect(created.title == nil)
    #expect(created.due == date("2026-12-10"))
    #expect(created.dueHasTime == false)
    #expect(created.dueIsDefault)
    #expect(created.createdAt == date("2026-12-03 15:00:00"))
    #expect(created.completedAt == nil)
    #expect(created.enrichment == .pending)
    #expect(TaskItem.maximumTextLength == 2000)
}

@Test func defaultDueCrossesMonthEnd() {
    let created = TaskItem.new(text: "Call Bob", now: date("2026-12-28 08:30:00"), calendar: utc)
    #expect(created.due == date("2027-01-04"))
}

@Test func dateOnlyDueIsOverdueOnlyAfterItsDay() {
    let item = task(due: date("2026-12-10"))
    #expect(item.deadline(calendar: utc) == date("2026-12-11"))
    #expect(!item.isOverdue(now: date("2026-12-10 00:00:00"), calendar: utc))
    #expect(!item.isOverdue(now: date("2026-12-10 23:59:59"), calendar: utc))
    #expect(item.isOverdue(now: date("2026-12-11 00:00:00"), calendar: utc))
}

@Test func timedDueIsOverdueAfterTheTime() {
    let item = task(due: date("2026-12-10 15:00:00"), hasTime: true)
    #expect(item.deadline(calendar: utc) == date("2026-12-10 15:00:00"))
    #expect(!item.isOverdue(now: date("2026-12-10 14:59:59"), calendar: utc))
    #expect(!item.isOverdue(now: date("2026-12-10 15:00:00"), calendar: utc))
    #expect(item.isOverdue(now: date("2026-12-10 15:00:01"), calendar: utc))
}

@Test func daysLeftCountsCalendarDays() {
    let item = task(due: date("2026-12-10"))
    #expect(item.daysLeft(now: date("2026-12-10 12:00:00"), calendar: utc) == 0)
    #expect(item.daysLeft(now: date("2026-12-09 12:00:00"), calendar: utc) == 1)
    #expect(item.daysLeft(now: date("2026-12-11 12:00:00"), calendar: utc) == -1)
    // 23:59 on one day and 00:01 on the next are one calendar day apart.
    #expect(item.daysLeft(now: date("2026-12-09 23:59:00"), calendar: utc) == 1)
    #expect(item.daysLeft(now: date("2026-12-10 00:01:00"), calendar: utc) == 0)
    let timed = task(due: date("2026-12-10 00:01:00"), hasTime: true)
    #expect(timed.daysLeft(now: date("2026-12-09 23:59:00"), calendar: utc) == 1)
}

@Test func daysLeftAcrossDSTWeek() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    // Fall back: 2026-11-01 has 25 hours.
    let fall = task(due: date("2026-11-04", calendar: calendar))
    #expect(fall.daysLeft(now: date("2026-10-31 23:30:00", calendar: calendar), calendar: calendar) == 4)
    #expect(fall.daysLeft(now: date("2026-11-01 12:00:00", calendar: calendar), calendar: calendar) == 3)
    #expect(fall.daysLeft(now: date("2026-11-02 00:10:00", calendar: calendar), calendar: calendar) == 2)
    // Spring forward: 2027-03-14 has 23 hours.
    let spring = task(due: date("2027-03-16", calendar: calendar))
    #expect(spring.daysLeft(now: date("2027-03-13 23:30:00", calendar: calendar), calendar: calendar) == 3)
    #expect(spring.daysLeft(now: date("2027-03-14 12:00:00", calendar: calendar), calendar: calendar) == 2)
    #expect(spring.daysLeft(now: date("2027-03-15 00:10:00", calendar: calendar), calendar: calendar) == 1)
    // Default due keeps local midnight across the change.
    let created = TaskItem.new(text: "Call Bob", now: date("2027-03-10 18:00:00", calendar: calendar),
                               calendar: calendar)
    #expect(created.due == date("2027-03-17", calendar: calendar))
}

@Test func urgencyOrdersByDeadlineThenCreation() {
    let idLow = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let idHigh = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    let dateOnlyToday = task("date-only today", due: date("2026-12-03"), createdAt: date("2026-11-01"))
    let timedMorning = task("timed 09:00", due: date("2026-12-03 09:00:00"), hasTime: true,
                            createdAt: date("2026-11-20"))
    let overdue = task("overdue", due: date("2026-12-01"), createdAt: date("2026-11-30"))
    let tomorrow = task("tomorrow", due: date("2026-12-04"), createdAt: date("2026-11-02"))
    let tieOld = task("tie old", due: date("2026-12-09"), createdAt: date("2026-11-01"), id: idHigh)
    let tieNew = task("tie new", due: date("2026-12-09"), createdAt: date("2026-11-05"), id: idLow)
    let tieSameHigh = task("same high", due: date("2026-12-12"), createdAt: date("2026-11-05"), id: idHigh)
    let tieSameLow = task("same low", due: date("2026-12-12"), createdAt: date("2026-11-05"), id: idLow)
    let ordered = TaskOrder.urgency(
        [tieSameHigh, tomorrow, tieNew, dateOnlyToday, tieSameLow, tieOld, timedMorning, overdue], calendar: utc)
    #expect(ordered.map(\.text) == [
        "overdue", "timed 09:00", "date-only today", "tomorrow", "tie old", "tie new", "same low", "same high",
    ])
}

@Test func displayTitleFallsBackToFirstLineCut60() {
    var item = task("Call Bob\nabout the invoice", due: date("2026-12-10"))
    #expect(item.displayTitle == "Call Bob")
    item.title = "Invoice call"
    #expect(item.displayTitle == "Invoice call")

    let emoji = task(String(repeating: "🙂", count: 80) + "\nsecond", due: date("2026-12-10"))
    #expect(emoji.displayTitle == String(repeating: "🙂", count: 60))

    let longWord = task(String(repeating: "a", count: 200), due: date("2026-12-10"))
    #expect(longWord.displayTitle.count == 60)
    #expect(longWord.displayTitle == String(repeating: "a", count: 60))

    let short = task("Short", due: date("2026-12-10"))
    #expect(short.displayTitle == "Short")
}

@Test func dueLabelCategories() {
    // 2026-12-01 is a Tuesday.
    let now = date("2026-12-01 10:00:00")
    func label(_ due: Date, hasTime: Bool = false) -> TaskDueLabel {
        TaskDueLabel.launcher(task(due: due, hasTime: hasTime), now: now, calendar: utc, locale: locale)
    }
    #expect(label(date("2026-11-29")) == TaskDueLabel(text: "2 d late", isOverdue: true))
    #expect(label(date("2026-11-30")) == TaskDueLabel(text: "1 d late", isOverdue: true))
    #expect(label(date("2026-12-01")) == TaskDueLabel(text: "Today", isOverdue: false))
    #expect(label(date("2026-12-01 15:00:00"), hasTime: true) == TaskDueLabel(text: "Today 15:00", isOverdue: false))
    #expect(label(date("2026-12-01 09:00:00"), hasTime: true) == TaskDueLabel(text: "Today 09:00", isOverdue: true))
    #expect(label(date("2026-12-02")) == TaskDueLabel(text: "Tomorrow", isOverdue: false))
    #expect(label(date("2026-12-02 08:30:00"), hasTime: true)
        == TaskDueLabel(text: "Tomorrow 08:30", isOverdue: false))
    #expect(label(date("2026-12-04")) == TaskDueLabel(text: "Fri", isOverdue: false))
    #expect(label(date("2026-12-04 15:00:00"), hasTime: true) == TaskDueLabel(text: "Fri 15:00", isOverdue: false))
    #expect(label(date("2026-12-07")) == TaskDueLabel(text: "Mon", isOverdue: false))
    #expect(label(date("2026-12-08")) == TaskDueLabel(text: "Dec 8", isOverdue: false))
    #expect(label(date("2026-12-12")) == TaskDueLabel(text: "Dec 12", isOverdue: false))
    #expect(label(date("2026-12-12 09:00:00"), hasTime: true) == TaskDueLabel(text: "Dec 12 09:00", isOverdue: false))
    // A timed due on an earlier day reads as days late, without the time.
    #expect(label(date("2026-11-29 09:00:00"), hasTime: true) == TaskDueLabel(text: "2 d late", isOverdue: true))
}

@Test func enrichmentRoundTripsThroughJSON() throws {
    let cases: [TaskItem.Enrichment] = [.pending, .done, .failed("Interrupted")]
    for enrichment in cases {
        var item = task(due: date("2026-12-10"))
        item.enrichment = enrichment
        let data = try JSONEncoder().encode(item)
        #expect(try JSONDecoder().decode(TaskItem.self, from: data) == item)
    }
    let pending = try JSONEncoder().encode(TaskItem.Enrichment.pending)
    #expect(try JSONSerialization.jsonObject(with: pending) as? [String: String] == ["state": "pending"])
    let failed = try JSONEncoder().encode(TaskItem.Enrichment.failed("Timed out"))
    #expect(try JSONSerialization.jsonObject(with: failed) as? [String: String]
        == ["state": "failed", "message": "Timed out"])
    let unknown = Data(#"{"state":"weird"}"#.utf8)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(TaskItem.Enrichment.self, from: unknown) }
}

@Test func taskLauncherEntryUsesTitleAndLabelButNotText() {
    let id = UUID()
    let item = TaskItem(id: id, text: "Call Bob about the quarterly report\nsecond line", title: nil,
                        due: date("2026-12-04"), dueHasTime: false, dueIsDefault: true,
                        createdAt: date("2026-12-03"), completedAt: nil, enrichment: .pending)
    let entry = LauncherEntry.task(item, label: TaskDueLabel(text: "Tomorrow", isOverdue: false))
    #expect(entry.kind == .task && entry.kind.title == "Task")
    #expect(entry.id == "task:\(id.uuidString)")
    #expect(entry.name == "Call Bob about the quarterly report")
    #expect(entry.alias == "Tomorrow")
    #expect(!entry.fileURL.absoluteString.contains("Bob"))
}
