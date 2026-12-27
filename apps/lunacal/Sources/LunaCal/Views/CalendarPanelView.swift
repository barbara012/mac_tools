import AppKit
import SwiftUI

// MARK: - Main Popover Panel

public struct CalendarPanelView: View {
    @State private var calendarState = CalendarState.shared
    @State private var eventStore = EventKitStore.shared
    @State private var settings = AppSettings.shared

    @State private var showMonthPicker: Bool = false
    @State private var showCalendarList: Bool = false
    @State private var editorContext: EventEditorContext?

    public init() {}

    public var body: some View {
        VStack(spacing: 8) {
            headerBar

            CalendarGridSection(
                calendarState: calendarState,
                eventStore: eventStore,
                settings: settings
            )

            Divider()
                .opacity(0.6)

            dateDetailBar

            if settings.showEvents {
                EventsRemindersSection(
                    selectedDayKey: calendarState.selectedDayKey,
                    eventStore: eventStore,
                    accentColor: settings.accentColor.color,
                    onEditEvent: { item in
                        editorContext = .editEvent(item)
                    },
                    onEditReminder: { item in
                        editorContext = .editReminder(item)
                    }
                )
            }

            Divider()
                .opacity(0.6)

            footerBar
        }
        .padding(12)
        .frame(width: 312)
        .background(backgroundLayer)
        .preferredColorScheme(settings.theme.colorScheme)
        .task(id: calendarState.displayedMonth) {
            eventStore.ensureMonthLoaded(
                calendarState.displayedMonth,
                range: calendarState.gridRange
            )
        }
        .sheet(item: $editorContext) { ctx in
            EventEditorView(context: ctx, defaultDate: calendarState.selectedDate)
                .preferredColorScheme(settings.theme.colorScheme)
        }
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if settings.background == .solid {
            Color(nsColor: .windowBackgroundColor)
        } else {
            Color.clear
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button {
                showMonthPicker.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(calendarState.monthTitle)
                        .font(.system(size: 15, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showMonthPicker, arrowEdge: .bottom) {
                MonthPickerView(
                    initialYear: calendarState.displayedMonth.year,
                    selectedMonth: calendarState.displayedMonth,
                    accentColor: settings.accentColor.color
                ) { year, month in
                    calendarState.selectYearMonth(year: year, month: month)
                    showMonthPicker = false
                }
            }

            Spacer()

            HStack(spacing: 2) {
                IconHoverButton(systemName: "chevron.left", help: "上个月") {
                    calendarState.moveMonth(by: -1)
                }

                Button {
                    calendarState.jumpToToday()
                } label: {
                    Text("今天")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                }
                .buttonStyle(.plain)
                .help("回到今天")

                IconHoverButton(systemName: "chevron.right", help: "下个月") {
                    calendarState.moveMonth(by: 1)
                }
            }
        }
    }

    // MARK: - Selected Date Detail Bar

    private var dateDetailBar: some View {
        let lunar = calendarState.selectedLunarInfo
        let holiday = calendarState.selectedHolidayName
        let weekNum = calendarState.selectedWeekOfYear

        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.selectedDateFormatter.string(from: calendarState.selectedDate))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer()

                Text("第\(weekNum)周")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if settings.showLunar || (settings.showHoliday && holiday != nil) {
                HStack(spacing: 6) {
                    if settings.showLunar {
                        Text(lunar.fullDescription)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if settings.showHoliday, let holiday {
                        Text(holiday)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(settings.accentColor.color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule()
                                    .fill(settings.accentColor.color.opacity(0.14))
                            )
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private static let selectedDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        df.dateFormat = "yyyy年M月d日 EEEE"
        return df
    }()

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 4) {
            IconHoverButton(
                systemName: calendarState.isPopoverPinned ? "pin.fill" : "pin",
                tint: calendarState.isPopoverPinned ? settings.accentColor.color : .secondary,
                help: calendarState.isPopoverPinned ? "取消固定面板" : "固定面板"
            ) {
                calendarState.isPopoverPinned.toggle()
                NotificationCenter.default.post(name: .lunaPinPopoverChanged, object: calendarState.isPopoverPinned)
            }

            if settings.showEvents && (eventStore.hasCalendarAccess || eventStore.hasReminderAccess) {
                IconHoverButton(systemName: "line.3.horizontal.decrease.circle", help: "筛选日历与提醒列表") {
                    showCalendarList.toggle()
                }
                .popover(isPresented: $showCalendarList, arrowEdge: .top) {
                    CalendarListPopover(eventStore: eventStore)
                }

                IconHoverButton(systemName: "plus.circle", help: "新建日程或提醒") {
                    editorContext = .createNew
                }
            }

            Spacer()

            LunaCalUpdatePill(updater: AppDelegate.updater)

            IconHoverButton(systemName: "gearshape", help: "偏好设置") {
                SettingsWindowController.shared.show()
            }

            IconHoverButton(systemName: "power", help: "退出 LunaCal") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

// MARK: - Calendar Grid (Fine-Grained Equatable Cells, Zero IPC)

private struct CalendarGridSection: View {
    let calendarState: CalendarState
    let eventStore: EventKitStore
    let settings: AppSettings

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    var body: some View {
        let showEventMarker = settings.showEventMarker
        let markedDays = showEventMarker ? eventStore.markedDays : []
        let accent = settings.accentColor.color
        let todayKey = calendarState.todayKey
        let selectedKey = calendarState.selectedDayKey

        VStack(spacing: 4) {
            // Static cached weekday headers
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(calendarState.weekdaySymbols.enumerated()), id: \.offset) { _, sym in
                    Text(sym)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 18)
                }
            }

            // 42 precomputed cells — ZERO Calendar/EventKit work inside body!
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(calendarState.cells) { cell in
                    DayCellView(
                        cell: cell,
                        isToday: cell.id == todayKey,
                        isSelected: cell.id == selectedKey,
                        hasEventMarker: showEventMarker && markedDays.contains(cell.id),
                        showLunar: settings.showLunar,
                        showHoliday: settings.showHoliday,
                        showHolidayMarker: settings.showHolidayMarker,
                        accentColor: accent
                    )
                    .equatable()
                    .onTapGesture {
                        calendarState.selectDay(cell)
                    }
                }
            }
        }
    }
}

private struct DayCellView: View, Equatable {
    let cell: DayCellModel
    let isToday: Bool
    let isSelected: Bool
    let hasEventMarker: Bool
    let showLunar: Bool
    let showHoliday: Bool
    let showHolidayMarker: Bool
    let accentColor: Color

    static func == (lhs: DayCellView, rhs: DayCellView) -> Bool {
        lhs.cell == rhs.cell
            && lhs.isToday == rhs.isToday
            && lhs.isSelected == rhs.isSelected
            && lhs.hasEventMarker == rhs.hasEventMarker
            && lhs.showLunar == rhs.showLunar
            && lhs.showHoliday == rhs.showHoliday
            && lhs.showHolidayMarker == rhs.showHolidayMarker
            && lhs.accentColor == rhs.accentColor
    }

    var body: some View {
        let subtitle: String? = {
            if showHoliday, let fest = cell.holidayName { return fest }
            if showLunar { return cell.lunarLabel }
            return nil
        }()
        let isHolidaySubtitle = showHoliday && cell.holidayName != nil

        VStack(spacing: 1) {
            Text("\(cell.dayNumber)")
                .font(.system(size: 13.5, weight: isToday ? .bold : .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(dayForeground)

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 8.5, weight: (isHolidaySubtitle || cell.isLunarMonthStart) ? .medium : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(subtitleForeground(isHoliday: isHolidaySubtitle))
            }

            Circle()
                .fill(isToday ? Color.white.opacity(0.9) : accentColor)
                .frame(width: 3.5, height: 3.5)
                .opacity(hasEventMarker ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: (showLunar || showHoliday) ? 40 : 32)
        .background(cellBackground)
        .overlay(alignment: .topTrailing) {
            if showHolidayMarker, let badge = cell.statutoryStatus.badgeText {
                Text(badge)
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 2.5)
                    .padding(.vertical, 0.5)
                    .background(
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(cell.statutoryStatus == .holiday ? Color.red.opacity(0.85) : Color.secondary.opacity(0.85))
                    )
                    .padding(.top, 1.5)
                    .padding(.trailing, 1.5)
            }
        }
        .overlay {
            if isSelected && !isToday {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(accentColor, lineWidth: 1.4)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var dayForeground: Color {
        if isToday { return .white }
        if !cell.isCurrentMonth { return .secondary.opacity(0.42) }
        if cell.isWeekend { return .primary.opacity(0.72) }
        return .primary
    }

    private func subtitleForeground(isHoliday: Bool) -> Color {
        if isToday { return .white.opacity(0.92) }
        if !cell.isCurrentMonth { return .secondary.opacity(0.35) }
        if isHoliday { return accentColor }
        return .secondary
    }

    @ViewBuilder
    private var cellBackground: some View {
        if isToday {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(accentColor)
        } else if isSelected {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(accentColor.opacity(0.12))
        } else {
            Color.clear
        }
    }
}

// MARK: - Events & Reminders List

private struct EventsRemindersSection: View {
    let selectedDayKey: DayKey
    let eventStore: EventKitStore
    let accentColor: Color
    let onEditEvent: (CalendarEventItem) -> Void
    let onEditReminder: (ReminderTaskItem) -> Void

    var body: some View {
        if !eventStore.hasCalendarAccess && !eventStore.hasReminderAccess {
            permissionPromptCard
        } else {
            let dayEvents = eventStore.events(for: selectedDayKey)
            let dayReminders = eventStore.reminders(for: selectedDayKey)

            if dayEvents.isEmpty && dayReminders.isEmpty {
                HStack(spacing: 6) {
                    if eventStore.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                        Text("正在同步日程…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("当日无日程与待办")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 34)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(dayEvents) { ev in
                            EventRowView(event: ev)
                                .onTapGesture { onEditEvent(ev) }
                        }

                        ForEach(dayReminders) { rem in
                            ReminderRowView(
                                reminder: rem,
                                onToggle: {
                                    try? eventStore.toggleReminderCompletion(identifier: rem.id)
                                },
                                onTap: { onEditReminder(rem) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 180)
            }
        }
    }

    /// Clean, static permission banner — NO repeatForever animation!
    private var permissionPromptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("允许访问日历与提醒事项")
                .font(.system(size: 12, weight: .semibold))
            Text("授权后可在面板内高效查看和管理日程与待办，数据仅在本地异步按月读取。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("授权日历") {
                    Task { await eventStore.requestCalendarAccess() }
                }
                .controlSize(.small)

                Button("授权提醒") {
                    Task { await eventStore.requestReminderAccess() }
                }
                .controlSize(.small)

                Spacer()

                Button("暂不需要") {
                    AppSettings.shared.showEvents = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.35), lineWidth: 1)
                )
        )
    }
}

private struct EventRowView: View {
    let event: CalendarEventItem
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(event.color)
                .frame(width: 3, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(event.timeLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    if let loc = event.location, !loc.isEmpty {
                        Text("· \(loc)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.07) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct ReminderRowView: View {
    let reminder: ReminderTaskItem
    let onToggle: () -> Void
    let onTap: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(reminder.color)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let badge = reminder.priorityBadge {
                        Text(badge)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(reminder.color)
                    }
                    Text(reminder.title)
                        .font(.system(size: 12, weight: .medium))
                        .strikethrough(reminder.isCompleted)
                        .lineLimit(1)
                }

                if let time = reminder.dueTimeLabel {
                    Text(time)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.07) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

// MARK: - Reusable Icon Button

public struct IconHoverButton: View {
    let systemName: String
    var tint: Color = .secondary
    var help: String = ""
    let action: () -> Void

    @State private var hovered = false

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hovered ? .primary : tint)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(hovered ? Color.primary.opacity(0.09) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }
}

private struct LunaCalUpdatePill: View {
    @ObservedObject var updater: MacToolsUpdater

    var body: some View {
        if let release = updater.status.availableRelease {
            Button {
                updater.presentUpdateWindow()
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(red: 0.188, green: 0.820, blue: 0.345))
                        .frame(width: 5.5, height: 5.5)
                    Text("v\(release.version)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(red: 0.188, green: 0.820, blue: 0.345))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color(red: 0.188, green: 0.820, blue: 0.345).opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("发现新版本 \(release.displayVersion)，点击应用内一键更新")
        }
    }
}
