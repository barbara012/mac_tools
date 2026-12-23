import AppKit
import EventKit
import Foundation
import Observation
import SwiftUI

// MARK: - Immutable Value Snapshots (Sendable across concurrency boundaries)

public struct CalendarSourceInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let colorComponents: (r: Double, g: Double, b: Double, a: Double)
    public let allowsContentModifications: Bool
    public let isReminder: Bool

    public var color: Color {
        Color(.sRGB, red: colorComponents.r, green: colorComponents.g, blue: colorComponents.b, opacity: colorComponents.a)
    }

    public static func == (lhs: CalendarSourceInfo, rhs: CalendarSourceInfo) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.isReminder == rhs.isReminder
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(isReminder)
    }

    init(ekCalendar: EKCalendar, isReminder: Bool) {
        self.id = ekCalendar.calendarIdentifier
        self.title = ekCalendar.title
        self.allowsContentModifications = ekCalendar.allowsContentModifications
        self.isReminder = isReminder
        if let cg = ekCalendar.cgColor, let srgb = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) {
            self.colorComponents = (Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent), Double(srgb.alphaComponent))
        } else {
            self.colorComponents = (0.2, 0.55, 0.95, 1.0)
        }
    }
}

public struct CalendarEventItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let eventIdentifier: String
    public let calendarID: String
    public let calendarTitle: String
    public let title: String
    public let location: String?
    public let notes: String?
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let colorR: Double
    public let colorG: Double
    public let colorB: Double
    public let occurrenceKey: String

    public var color: Color {
        Color(.sRGB, red: colorR, green: colorG, blue: colorB, opacity: 1.0)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    public var timeLabel: String {
        if isAllDay { return "全天" }
        return "\(Self.timeFormatter.string(from: startDate)) - \(Self.timeFormatter.string(from: endDate))"
    }
}

public struct ReminderTaskItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let calendarID: String
    public let calendarTitle: String
    public let title: String
    public let notes: String?
    public let dueDate: Date?
    public let hasTime: Bool
    public let isCompleted: Bool
    public let priority: Int
    public let colorR: Double
    public let colorG: Double
    public let colorB: Double

    public var color: Color {
        Color(.sRGB, red: colorR, green: colorG, blue: colorB, opacity: 1.0)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    public var dueTimeLabel: String? {
        guard let dueDate, hasTime else { return nil }
        return Self.timeFormatter.string(from: dueDate)
    }

    public var priorityBadge: String? {
        switch priority {
        case 1...4: return "!!!"
        case 5: return "!!"
        case 6...9: return "!"
        default: return nil
        }
    }
}

public enum RecurrenceOption: Int, CaseIterable, Identifiable {
    case none = 0, daily, weekly, monthly, yearly
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .none: return "无"
        case .daily: return "每天"
        case .weekly: return "每周"
        case .monthly: return "每月"
        case .yearly: return "每年"
        }
    }

    public var ekRule: EKRecurrenceRule? {
        switch self {
        case .none: return nil
        case .daily: return EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        case .weekly: return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        case .monthly: return EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
        case .yearly: return EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        }
    }
}

public enum AlarmOption: Int, CaseIterable, Identifiable {
    case none = 0, atTime, min5, min10, min15, min30, hour1, hour2, day1, day2
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .none: return "无"
        case .atTime: return "事件发生时"
        case .min5: return "5分钟前"
        case .min10: return "10分钟前"
        case .min15: return "15分钟前"
        case .min30: return "30分钟前"
        case .hour1: return "1小时前"
        case .hour2: return "2小时前"
        case .day1: return "1天前"
        case .day2: return "2天前"
        }
    }

    public var relativeOffset: TimeInterval? {
        switch self {
        case .none: return nil
        case .atTime: return 0
        case .min5: return -5 * 60
        case .min10: return -10 * 60
        case .min15: return -15 * 60
        case .min30: return -30 * 60
        case .hour1: return -60 * 60
        case .hour2: return -2 * 60 * 60
        case .day1: return -24 * 60 * 60
        case .day2: return -48 * 60 * 60
        }
    }
}

public enum PriorityOption: Int, CaseIterable, Identifiable {
    case none = 0, low = 9, medium = 5, high = 1
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .none: return "无"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }
}

/// Cached bucketed events and reminders for a 42-day month view.
public struct MonthEventCacheEntry: Sendable {
    public let eventsByDay: [DayKey: [CalendarEventItem]]
    public let remindersByDay: [DayKey: [ReminderTaskItem]]
    public let markedDays: Set<DayKey>
}

// MARK: - Pure Bucketing Helper (Tested directly in XCTest)

public enum EventBucketer {
    /// Distributes events (including multi-day events) into DayKey buckets clipped to [rangeStart, rangeEnd).
    public static func bucketEvents(
        _ events: [CalendarEventItem],
        rangeStart: Date,
        rangeEnd: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [DayKey: [CalendarEventItem]] {
        var buckets: [DayKey: [CalendarEventItem]] = [:]
        for item in events {
            let clippedStart = max(calendar.startOfDay(for: item.startDate), rangeStart)
            // For an event ending exactly at 00:00:00 of the next day (non-all-day or all-day), subtract 1s so it doesn't spill into next day.
            let effectiveEnd: Date
            if item.endDate > item.startDate {
                effectiveEnd = item.endDate.addingTimeInterval(-1)
            } else {
                effectiveEnd = item.startDate
            }
            let clippedEnd = min(calendar.startOfDay(for: effectiveEnd), rangeEnd.addingTimeInterval(-1))

            var cursor = clippedStart
            var safety = 0
            while cursor <= clippedEnd && safety < 45 {
                let key = DayKey(date: cursor, calendar: calendar)
                buckets[key, default: []].append(item)
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
                safety += 1
            }
        }
        // Sort each day: all-day first, then startDate ascending
        for (k, list) in buckets {
            buckets[k] = list.sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                return lhs.title < rhs.title
            }
        }
        return buckets
    }

    public static func bucketReminders(
        _ reminders: [ReminderTaskItem],
        calendar: Calendar = .autoupdatingCurrent
    ) -> [DayKey: [ReminderTaskItem]] {
        var buckets: [DayKey: [ReminderTaskItem]] = [:]
        for item in reminders {
            guard let due = item.dueDate else { continue }
            let key = DayKey(date: due, calendar: calendar)
            buckets[key, default: []].append(item)
        }
        for (k, list) in buckets {
            buckets[k] = list.sorted { lhs, rhs in
                if lhs.priority != rhs.priority {
                    let lp = lhs.priority == 0 ? 99 : lhs.priority
                    let rp = rhs.priority == 0 ? 99 : rhs.priority
                    return lp < rp
                }
                return (lhs.dueDate ?? .distantFuture) < (rhs.dueDate ?? .distantFuture)
            }
        }
        return buckets
    }
}

// MARK: - Background EventKit Worker Actor (Off Main Thread, ZERO Semaphores)

private actor EventKitWorker {
    private let store: EKEventStore

    init(store: EKEventStore) {
        self.store = store
    }

    func fetchMonth(
        start: Date,
        end: Date,
        hasCalendarAccess: Bool,
        hasReminderAccess: Bool,
        hiddenCalendarIDs: Set<String>
    ) async -> MonthEventCacheEntry {
        let cal = Calendar.autoupdatingCurrent

        // 1. Single batch EventKit fetch for the entire 42-day grid!
        var rawEvents: [CalendarEventItem] = []
        if hasCalendarAccess {
            let calendars = store.calendars(for: .event).filter { !hiddenCalendarIDs.contains($0.calendarIdentifier) }
            if !calendars.isEmpty {
                let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
                let ekEvents = store.events(matching: predicate)
                rawEvents.reserveCapacity(ekEvents.count)
                for ev in ekEvents {
                    guard let s = ev.startDate, let e = ev.endDate else { continue }
                    let rgb = Self.extractRGB(ev.calendar?.cgColor)
                    let occKey = "\(ev.eventIdentifier ?? UUID().uuidString)_\(Int(s.timeIntervalSince1970))"
                    rawEvents.append(CalendarEventItem(
                        id: occKey,
                        eventIdentifier: ev.eventIdentifier ?? "",
                        calendarID: ev.calendar?.calendarIdentifier ?? "",
                        calendarTitle: ev.calendar?.title ?? "",
                        title: ev.title?.isEmpty == false ? ev.title : "(无标题)",
                        location: ev.location,
                        notes: ev.notes,
                        startDate: s,
                        endDate: e,
                        isAllDay: ev.isAllDay,
                        colorR: rgb.0,
                        colorG: rgb.1,
                        colorB: rgb.2,
                        occurrenceKey: occKey
                    ))
                }
            }
        }

        // 2. Single async batch ReminderKit fetch using checked continuation (NO DispatchSemaphore!)
        var rawReminders: [ReminderTaskItem] = []
        if hasReminderAccess {
            let calendars = store.calendars(for: .reminder).filter { !hiddenCalendarIDs.contains($0.calendarIdentifier) }
            if !calendars.isEmpty {
                let predicate = store.predicateForIncompleteReminders(
                    withDueDateStarting: start,
                    ending: end,
                    calendars: calendars
                )
                let ekReminders: [EKReminder] = await withCheckedContinuation { continuation in
                    store.fetchReminders(matching: predicate) { items in
                        continuation.resume(returning: items ?? [])
                    }
                }
                rawReminders.reserveCapacity(ekReminders.count)
                for rem in ekReminders {
                    let dueComps = rem.dueDateComponents
                    let dueDate = dueComps.flatMap { cal.date(from: $0) }
                    let hasTime = (dueComps?.hour != nil)
                    let rgb = Self.extractRGB(rem.calendar?.cgColor)
                    rawReminders.append(ReminderTaskItem(
                        id: rem.calendarItemIdentifier,
                        calendarID: rem.calendar?.calendarIdentifier ?? "",
                        calendarTitle: rem.calendar?.title ?? "",
                        title: rem.title?.isEmpty == false ? rem.title : "(无标题)",
                        notes: rem.notes,
                        dueDate: dueDate,
                        hasTime: hasTime,
                        isCompleted: rem.isCompleted,
                        priority: rem.priority,
                        colorR: rgb.0,
                        colorG: rgb.1,
                        colorB: rgb.2
                    ))
                }
            }
        }

        let eventsByDay = EventBucketer.bucketEvents(rawEvents, rangeStart: start, rangeEnd: end, calendar: cal)
        let remindersByDay = EventBucketer.bucketReminders(rawReminders, calendar: cal)
        var marked = Set<DayKey>(eventsByDay.keys)
        marked.formUnion(remindersByDay.keys)
        return MonthEventCacheEntry(eventsByDay: eventsByDay, remindersByDay: remindersByDay, markedDays: marked)
    }

    private static func extractRGB(_ cgColor: CGColor?) -> (Double, Double, Double) {
        if let cgColor, let srgb = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) {
            return (Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent))
        }
        return (0.2, 0.55, 0.95)
    }
}

// MARK: - Main-Actor Observable Store

@MainActor
@Observable
public final class EventKitStore {
    public static let shared = EventKitStore()

    public private(set) var hasCalendarAccess: Bool = false
    public private(set) var hasReminderAccess: Bool = false
    public private(set) var eventCalendars: [CalendarSourceInfo] = []
    public private(set) var reminderCalendars: [CalendarSourceInfo] = []

    /// Set of hidden calendar/reminder-list IDs persisted in UserDefaults.
    public private(set) var hiddenCalendarIDs: Set<String> = []

    /// Currently displayed month's pre-fetched O(1) lookup structures.
    public private(set) var markedDays: Set<DayKey> = []
    public private(set) var eventsByDay: [DayKey: [CalendarEventItem]] = [:]
    public private(set) var remindersByDay: [DayKey: [ReminderTaskItem]] = [:]
    public private(set) var isLoading: Bool = false

    private let store = EKEventStore()
    private let worker: EventKitWorker
    private var monthCache: [MonthKey: MonthEventCacheEntry] = [:]
    private var cacheOrder: [MonthKey] = []
    private let maxCachedMonths = 6

    private var activeMonth: MonthKey?
    private var activeRange: (start: Date, end: Date)?
    private var fetchTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var storeChangeObserver: NSObjectProtocol?

    private static let hiddenCalendarsKey = "LunaCal.hiddenCalendarIDs"

    private init() {
        self.worker = EventKitWorker(store: store)
        if let saved = UserDefaults.standard.stringArray(forKey: Self.hiddenCalendarsKey) {
            self.hiddenCalendarIDs = Set(saved)
        }
        refreshAuthorizationStatus()
        loadCalendars()
        observeExternalChanges()
    }

    // MARK: - O(1) Read APIs for SwiftUI Views (ZERO IPC, ZERO Allocation!)

    public func hasMarker(for dayKey: DayKey) -> Bool {
        markedDays.contains(dayKey)
    }

    public func events(for dayKey: DayKey) -> [CalendarEventItem] {
        eventsByDay[dayKey] ?? []
    }

    public func reminders(for dayKey: DayKey) -> [ReminderTaskItem] {
        remindersByDay[dayKey] ?? []
    }

    public func isCalendarVisible(_ calendarID: String) -> Bool {
        !hiddenCalendarIDs.contains(calendarID)
    }

    // MARK: - Authorization

    public func refreshAuthorizationStatus() {
        let evStatus = EKEventStore.authorizationStatus(for: .event)
        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        self.hasCalendarAccess = (evStatus == .fullAccess)
        self.hasReminderAccess = (remStatus == .fullAccess)
    }

    public func requestCalendarAccess() async {
        do {
            let granted = try await store.requestFullAccessToEvents()
            hasCalendarAccess = granted
            loadCalendars()
            invalidateCacheAndReload()
        } catch {
            refreshAuthorizationStatus()
        }
    }

    public func requestReminderAccess() async {
        do {
            let granted = try await store.requestFullAccessToReminders()
            hasReminderAccess = granted
            loadCalendars()
            invalidateCacheAndReload()
        } catch {
            refreshAuthorizationStatus()
        }
    }

    public func openCalendarPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openReminderPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Calendar Lists

    public func loadCalendars() {
        if hasCalendarAccess {
            eventCalendars = store.calendars(for: .event)
                .map { CalendarSourceInfo(ekCalendar: $0, isReminder: false) }
                .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        } else {
            eventCalendars = []
        }

        if hasReminderAccess {
            reminderCalendars = store.calendars(for: .reminder)
                .map { CalendarSourceInfo(ekCalendar: $0, isReminder: true) }
                .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        } else {
            reminderCalendars = []
        }
    }

    public func toggleCalendarVisibility(_ calendarID: String) {
        if hiddenCalendarIDs.contains(calendarID) {
            hiddenCalendarIDs.remove(calendarID)
        } else {
            hiddenCalendarIDs.insert(calendarID)
        }
        UserDefaults.standard.set(Array(hiddenCalendarIDs), forKey: Self.hiddenCalendarsKey)
        invalidateCacheAndReload()
    }

    // MARK: - Async Monthly Prefetch & LRU Cache

    /// Ensures the displayed 42-day month is loaded. Uses LRU cache for instant 0-IPC switching.
    public func ensureMonthLoaded(_ month: MonthKey, range: (start: Date, end: Date), forceRefresh: Bool = false) {
        activeMonth = month
        activeRange = range

        guard hasCalendarAccess || hasReminderAccess else {
            markedDays = []
            eventsByDay = [:]
            remindersByDay = [:]
            return
        }

        if !forceRefresh, let cached = monthCache[month] {
            applyEntry(cached)
            return
        }

        fetchTask?.cancel()
        isLoading = true
        let calAccess = hasCalendarAccess
        let remAccess = hasReminderAccess
        let hidden = hiddenCalendarIDs

        fetchTask = Task { [weak self] in
            guard let self else { return }
            let entry = await self.worker.fetchMonth(
                start: range.start,
                end: range.end,
                hasCalendarAccess: calAccess,
                hasReminderAccess: remAccess,
                hiddenCalendarIDs: hidden
            )
            guard !Task.isCancelled else { return }
            self.storeInCache(month: month, entry: entry)
            if self.activeMonth == month {
                self.applyEntry(entry)
                self.isLoading = false
            }
        }
    }

    public func invalidateCacheAndReload() {
        monthCache.removeAll()
        cacheOrder.removeAll()
        if let month = activeMonth, let range = activeRange {
            ensureMonthLoaded(month, range: range, forceRefresh: true)
        }
    }

    private func applyEntry(_ entry: MonthEventCacheEntry) {
        if markedDays != entry.markedDays {
            markedDays = entry.markedDays
        }
        if eventsByDay != entry.eventsByDay {
            eventsByDay = entry.eventsByDay
        }
        if remindersByDay != entry.remindersByDay {
            remindersByDay = entry.remindersByDay
        }
    }

    private func storeInCache(month: MonthKey, entry: MonthEventCacheEntry) {
        monthCache[month] = entry
        cacheOrder.removeAll { $0 == month }
        cacheOrder.append(month)
        while cacheOrder.count > maxCachedMonths {
            let oldest = cacheOrder.removeFirst()
            monthCache.removeValue(forKey: oldest)
        }
    }

    private func observeExternalChanges() {
        storeChangeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.debounceTask?.cancel()
                self.debounceTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 200_000_000) // 200ms debounce
                    guard !Task.isCancelled, let self else { return }
                    self.refreshAuthorizationStatus()
                    self.loadCalendars()
                    self.invalidateCacheAndReload()
                }
            }
        }
    }

    // MARK: - Event & Reminder Mutations

    public var defaultEventCalendarID: String? {
        store.defaultCalendarForNewEvents?.calendarIdentifier ?? eventCalendars.first(where: { $0.allowsContentModifications })?.id
    }

    public var defaultReminderCalendarID: String? {
        store.defaultCalendarForNewReminders()?.calendarIdentifier ?? reminderCalendars.first(where: { $0.allowsContentModifications })?.id
    }

    public func saveEvent(
        existingIdentifier: String? = nil,
        title: String,
        location: String,
        notes: String,
        calendarID: String?,
        isAllDay: Bool,
        startDate: Date,
        endDate: Date,
        recurrence: RecurrenceOption,
        alarm: AlarmOption
    ) throws {
        guard hasCalendarAccess else { return }
        let ev: EKEvent
        if let existingIdentifier, let found = store.event(withIdentifier: existingIdentifier) {
            ev = found
        } else {
            ev = EKEvent(eventStore: store)
        }

        ev.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        ev.location = location.isEmpty ? nil : location
        ev.notes = notes.isEmpty ? nil : notes
        ev.isAllDay = isAllDay
        ev.startDate = startDate
        ev.endDate = max(endDate, startDate)

        if let calendarID, let cal = store.calendar(withIdentifier: calendarID) {
            ev.calendar = cal
        } else {
            ev.calendar = store.defaultCalendarForNewEvents
        }

        ev.recurrenceRules = recurrence.ekRule.map { [$0] }
        if let offset = alarm.relativeOffset {
            ev.alarms = [EKAlarm(relativeOffset: offset)]
        } else {
            ev.alarms = nil
        }

        try store.save(ev, span: .thisEvent, commit: true)
        invalidateCacheAndReload()
    }

    public func deleteEvent(eventIdentifier: String) throws {
        guard hasCalendarAccess, let ev = store.event(withIdentifier: eventIdentifier) else { return }
        try store.remove(ev, span: .thisEvent, commit: true)
        invalidateCacheAndReload()
    }

    public func saveReminder(
        existingIdentifier: String? = nil,
        title: String,
        notes: String,
        calendarID: String?,
        dueDate: Date,
        isAllDay: Bool,
        priority: PriorityOption,
        alarm: AlarmOption
    ) throws {
        guard hasReminderAccess else { return }
        let rem: EKReminder
        if let existingIdentifier,
           let found = store.calendarItem(withIdentifier: existingIdentifier) as? EKReminder {
            rem = found
        } else {
            rem = EKReminder(eventStore: store)
        }

        rem.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        rem.notes = notes.isEmpty ? nil : notes
        rem.priority = priority.rawValue

        if let calendarID, let cal = store.calendar(withIdentifier: calendarID) {
            rem.calendar = cal
        } else {
            rem.calendar = store.defaultCalendarForNewReminders()
        }

        let cal = Calendar.autoupdatingCurrent
        let comps: Set<Calendar.Component> = isAllDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
        rem.dueDateComponents = cal.dateComponents(comps, from: dueDate)

        if let offset = alarm.relativeOffset {
            rem.alarms = [EKAlarm(absoluteDate: dueDate.addingTimeInterval(offset))]
        } else {
            rem.alarms = nil
        }

        try store.save(rem, commit: true)
        invalidateCacheAndReload()
    }

    public func toggleReminderCompletion(identifier: String) throws {
        guard hasReminderAccess,
              let rem = store.calendarItem(withIdentifier: identifier) as? EKReminder else { return }
        rem.isCompleted.toggle()
        rem.completionDate = rem.isCompleted ? Date() : nil
        try store.save(rem, commit: true)
        invalidateCacheAndReload()
    }

    public func deleteReminder(identifier: String) throws {
        guard hasReminderAccess,
              let rem = store.calendarItem(withIdentifier: identifier) as? EKReminder else { return }
        try store.remove(rem, commit: true)
        invalidateCacheAndReload()
    }
}
