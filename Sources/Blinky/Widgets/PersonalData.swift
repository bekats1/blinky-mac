import AppKit
import EventKit
import BlinkyCore

/// The user's own calendar and reminders, from macOS (every account in Calendar and Reminders shows up here).
/// macOS asks the user the first time each is needed.
@MainActor
final class PersonalData {
    private let store = EKEventStore()
    private var calendar: Calendar { Calendar.current }

    // MARK: Calendar

    func agenda(_ span: DaySpan, addedID: String? = nil) async throws -> BlinkyWidget.Agenda {
        try await allow(.event)
        let range = span.range(now: Date(), calendar: calendar)
        // Day by day, with what lasts all day first.
        let key = { [calendar] (event: EKEvent) in (calendar.startOfDay(for: event.startDate), event.isAllDay ? 0 : 1, event.startDate as Date) }
        let found = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil))
            .filter { $0.status != .canceled && !Self.isDeclined($0) }
            .sorted { key($0) < key($1) }
        return .init(span: span, events: found.map(Self.event), addedID: addedID)
    }

    func addEvent(_ title: String, start: WidgetMoment, minutes: Int) async throws -> BlinkyWidget.Agenda {
        guard let date = start.date(in: calendar) else { throw WidgetProblem("there is no such day") }
        guard start.hasTime ? date > Date() : date >= calendar.startOfDay(for: Date()) else { throw WidgetProblem("that time has already passed") }
        try await allow(.event)
        guard let calendar = store.defaultCalendarForNewEvents else { throw WidgetProblem("no calendar takes new events; the user can add one in the Calendar app") }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.calendar = calendar
        event.startDate = date
        event.isAllDay = !start.hasTime
        event.endDate = start.hasTime ? date.addingTimeInterval(Double(minutes) * 60) : date
        do { try store.save(event, span: .thisEvent) } catch { throw WidgetProblem("the calendar refused the event: \(error.localizedDescription)") }
        return try await agenda(.day(start), addedID: event.eventIdentifier)
    }

    func removeEvent(_ id: String) -> Bool {
        guard let event = store.event(withIdentifier: id) else { return false }
        return (try? store.remove(event, span: .thisEvent)) != nil
    }

    private static func event(_ event: EKEvent) -> BlinkyWidget.Event {
        let color = event.calendar?.color.usingColorSpace(.sRGB) ?? .systemBlue
        let channel = { (value: CGFloat) in UInt32(max(0, min(255, (value * 255).rounded()))) }
        return .init(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? "", start: event.startDate, end: event.endDate,
                     isAllDay: event.isAllDay, color: channel(color.redComponent) << 16 | channel(color.greenComponent) << 8 | channel(color.blueComponent),
                     location: event.location.flatMap { $0.isEmpty ? nil : $0 })
    }

    private static func isDeclined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }

    // MARK: Reminders

    func reminders(_ span: ReminderSpan) async throws -> BlinkyWidget.Reminders {
        try await allow(.reminder)
        let end = span == .today ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))?.addingTimeInterval(-1) : nil
        return .init(span: span, items: await open(dueBefore: end))
    }

    func addReminder(_ title: String, due: WidgetMoment?) async throws -> BlinkyWidget.Reminders {
        var date: Date?
        if let due {
            guard let found = due.date(in: calendar) else { throw WidgetProblem("there is no such day") }
            guard due.hasTime ? found > Date() : found >= calendar.startOfDay(for: Date()) else { throw WidgetProblem("that time has already passed") }
            date = found
        }
        try await allow(.reminder)
        guard let list = store.defaultCalendarForNewReminders() else { throw WidgetProblem("no list takes new reminders; the user can add one in the Reminders app") }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        reminder.dueDateComponents = due?.components
        if let date, due?.hasTime == true { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
        do { try store.save(reminder, commit: true) } catch { throw WidgetProblem("Reminders refused it: \(error.localizedDescription)") }
        return .init(span: .all, items: [Self.reminder(reminder)], addedID: reminder.calendarItemIdentifier)
    }

    func completeReminder(titled title: String) async throws -> BlinkyWidget.Reminders {
        try await allow(.reminder)
        let all = await open(dueBefore: nil)
        let exact = all.filter { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }
        let matches = exact.isEmpty ? all.filter { $0.title.localizedCaseInsensitiveContains(title) } : exact
        guard let match = matches.first else { throw WidgetProblem("no open reminder is called “\(title)”; `show reminders all` lists them") }
        guard matches.count == 1 else {
            throw WidgetProblem("several reminders match: " + matches.prefix(4).map { "“\($0.title)”" }.joined(separator: ", ") + "; ask which one")
        }
        guard setReminder(match.id, isDone: true) else { throw WidgetProblem("Reminders refused the change") }
        var done = match
        done.isDone = true
        return .init(span: .all, items: [done])
    }

    func setReminder(_ id: String, isDone: Bool) -> Bool {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        reminder.isCompleted = isDone
        return (try? store.save(reminder, commit: true)) != nil
    }

    func removeReminder(_ id: String) -> Bool {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        return (try? store.remove(reminder, commit: true)) != nil
    }

    private func open(dueBefore end: Date?) async -> [BlinkyWidget.Reminder] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let items: [BlinkyWidget.Reminder] = await withCheckedContinuation { continuation in
            // Called on a thread of EventKit's own: only plain values leave it.
            store.fetchReminders(matching: predicate) { @Sendable found in continuation.resume(returning: (found ?? []).map(Self.reminder)) }
        }
        return items.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
    }

    private nonisolated static func reminder(_ reminder: EKReminder) -> BlinkyWidget.Reminder {
        let due = reminder.dueDateComponents
        return .init(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due.flatMap { Calendar.current.date(from: $0) },
                     hasTime: due?.hour != nil, isDone: reminder.isCompleted)
    }

    // MARK: Permission

    private func allow(_ type: EKEntityType) async throws {
        let what = type == .event ? "calendar" : "reminders"
        if EKEventStore.authorizationStatus(for: type) == .notDetermined {
            let isGranted = type == .event ? try? await store.requestFullAccessToEvents() : try? await store.requestFullAccessToReminders()
            if isGranted == true { store.reset() }
        }
        guard EKEventStore.authorizationStatus(for: type) == .fullAccess else {
            throw WidgetProblem("Blinky may not read the user's \(what). They can allow it in Blinky Settings under Widgets")
        }
    }
}
