import AppKit
import SwiftUI

// MARK: - Main Popover Panel (Apple Pro Dark — Aligned with CleanLens)

public struct CalendarPanelView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var calendarState = CalendarState.shared
    @State private var eventStore = EventKitStore.shared
    @State private var settings = AppSettings.shared

    @State private var showMonthPicker: Bool = false
    @State private var showCalendarList: Bool = false
    @State private var editorContext: EventEditorContext?
    @State private var headerHovered: Bool = false

    public init() {}

    private var isViewingToday: Bool {
        calendarState.selectedDayKey == calendarState.todayKey
            && calendarState.displayedMonth == MonthKey(
                year: calendarState.todayKey.year,
                month: calendarState.todayKey.month
            )
    }

    public var body: some View {
        VStack(spacing: 10) {
            headerBar

            CalendarGridCard(
                calendarState: calendarState,
                eventStore: eventStore,
                settings: settings
            )

            selectedDayAgendaCard

            footerBar
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 332)
        .background(backgroundLayer.ignoresSafeArea())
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
            LunaTheme.canvas(scheme)
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                showMonthPicker.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text(calendarState.monthTitle)
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(LunaTheme.textPrimary(scheme))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .rotationEffect(.degrees(showMonthPicker ? 180 : 0))
                        .animation(.easeOut(duration: 0.16), value: showMonthPicker)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(headerHovered || showMonthPicker ? LunaTheme.controlHover(scheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { headerHovered = $0 }
            .popover(isPresented: $showMonthPicker, arrowEdge: .bottom) {
                MonthPickerView(
                    initialYear: calendarState.displayedMonth.year,
                    selectedMonth: calendarState.displayedMonth,
                    accentColor: settings.accentColor.color,
                    accentFill: settings.accentColor.fillColor
                ) { year, month in
                    calendarState.selectYearMonth(year: year, month: month)
                    showMonthPicker = false
                }
                .preferredColorScheme(settings.theme.colorScheme)
            }

            Spacer()

            // Unified compact segmented navigation capsule
            HStack(spacing: 2) {
                HeaderStepButton(systemName: "chevron.left", help: "上个月 (⌘←)") {
                    calendarState.moveMonth(by: -1)
                }

                Button {
                    calendarState.jumpToToday()
                } label: {
                    Text("今天")
                        .font(.system(size: 11.5, weight: isViewingToday ? .medium : .semibold))
                        .foregroundStyle(
                            isViewingToday
                                ? LunaTheme.textSecondary(scheme)
                                : settings.accentColor.color
                        )
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isViewingToday ? Color.clear : settings.accentColor.color.opacity(0.14))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
                .help("回到今天 (空格)")

                HeaderStepButton(systemName: "chevron.right", help: "下个月 (⌘→)") {
                    calendarState.moveMonth(by: 1)
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LunaTheme.recessed(scheme))
            )
        }
    }

    // MARK: - Selected Day Detail + Agenda Card

    private var selectedDayAgendaCard: some View {
        let lunar = calendarState.selectedLunarInfo
        let holiday = calendarState.selectedHolidayName
        let statutory = calendarState.selectedStatutoryStatus
        let weekNum = calendarState.selectedWeekOfYear

        return VStack(alignment: .leading, spacing: 0) {
            // Date & Lunar Metadata Header
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(Self.selectedDateFormatter.string(from: calendarState.selectedDate))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(LunaTheme.textPrimary(scheme))

                    Spacer(minLength: 4)

                    Text("第\(weekNum)周")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(LunaTheme.recessed(scheme)))
                }

                if settings.showLunar || (settings.showHoliday && holiday != nil) || (settings.showHolidayMarker && statutory != .normal) {
                    HStack(spacing: 6) {
                        if settings.showLunar {
                            Text(lunar.fullDescription)
                                .font(.system(size: 11))
                                .foregroundStyle(LunaTheme.textSecondary(scheme))
                                .lineLimit(1)
                        }

                        if settings.showHoliday, let holiday {
                            Text(holiday)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(LunaTheme.warmAmber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(LunaTheme.warmAmber.opacity(0.15)))
                        }

                        if settings.showHolidayMarker, let badge = statutory.badgeText {
                            let tint = statutory == .holiday ? LunaTheme.calmRed : LunaTheme.warmAmber
                            Text(statutory == .holiday ? "法定休" : "调休班")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(tint.opacity(0.15)))
                                .accessibilityLabel(badge)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            // Integrated Agenda List
            if settings.showEvents {
                Rectangle()
                    .fill(LunaTheme.hairline(scheme))
                    .frame(height: 0.5)
                    .padding(.horizontal, 12)

                EventsRemindersSection(
                    selectedDayKey: calendarState.selectedDayKey,
                    eventStore: eventStore,
                    accentColor: settings.accentColor.color,
                    accentFill: settings.accentColor.fillColor,
                    onCreateNew: { editorContext = .createNew },
                    onEditEvent: { item in editorContext = .editEvent(item) },
                    onEditReminder: { item in editorContext = .editReminder(item) }
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .lunaCard(cornerRadius: 14)
    }

    private static let selectedDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        df.dateFormat = "yyyy年M月d日 · EEEE"
        return df
    }()

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 4) {
            IconHoverButton(
                systemName: calendarState.isPopoverPinned ? "pin.fill" : "pin",
                tint: calendarState.isPopoverPinned ? settings.accentColor.color : LunaTheme.textSecondary(scheme),
                isActive: calendarState.isPopoverPinned,
                activeFill: settings.accentColor.color.opacity(0.15),
                help: calendarState.isPopoverPinned ? "取消固定面板" : "固定面板"
            ) {
                calendarState.isPopoverPinned.toggle()
                NotificationCenter.default.post(name: .lunaPinPopoverChanged, object: calendarState.isPopoverPinned)
            }

            if settings.showEvents && (eventStore.hasCalendarAccess || eventStore.hasReminderAccess) {
                IconHoverButton(
                    systemName: "line.3.horizontal.decrease.circle",
                    tint: showCalendarList ? settings.accentColor.color : LunaTheme.textSecondary(scheme),
                    isActive: showCalendarList,
                    activeFill: settings.accentColor.color.opacity(0.15),
                    help: "筛选日历与提醒列表"
                ) {
                    showCalendarList.toggle()
                }
                .popover(isPresented: $showCalendarList, arrowEdge: .top) {
                    CalendarListPopover(eventStore: eventStore)
                        .preferredColorScheme(settings.theme.colorScheme)
                }

                IconHoverButton(
                    systemName: "plus.circle",
                    tint: LunaTheme.textSecondary(scheme),
                    help: "新建日程或提醒"
                ) {
                    editorContext = .createNew
                }
            }

            Spacer()

            LunaCalUpdatePill(updater: AppDelegate.updater)

            IconHoverButton(
                systemName: "gearshape",
                tint: LunaTheme.textSecondary(scheme),
                help: "偏好设置"
            ) {
                SettingsWindowController.shared.show()
            }

            IconHoverButton(
                systemName: "power",
                tint: LunaTheme.textSecondary(scheme),
                hoverTint: LunaTheme.calmRed,
                help: "退出 LunaCal"
            ) {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Sculpted Calendar Grid Card (Fine-Grained Equatable Cells, Zero IPC)

private struct CalendarGridCard: View {
    @Environment(\.colorScheme) private var scheme
    let calendarState: CalendarState
    let eventStore: EventKitStore
    let settings: AppSettings

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 7)

    var body: some View {
        let showEventMarker = settings.showEventMarker
        let markedDays = showEventMarker ? eventStore.markedDays : []
        let accent = settings.accentColor.color
        let accentFill = settings.accentColor.fillColor
        let todayKey = calendarState.todayKey
        let selectedKey = calendarState.selectedDayKey

        VStack(spacing: 6) {
            // Static cached weekday headers
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(Array(calendarState.weekdaySymbols.enumerated()), id: \.offset) { _, sym in
                    let isWeekendCol = (sym == "日" || sym == "六" || sym == "S")
                    Text(sym)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isWeekendCol ? LunaTheme.textTertiary(scheme) : LunaTheme.textSecondary(scheme))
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
                        accentColor: accent,
                        accentFill: accentFill
                    )
                    .equatable()
                    .onTapGesture {
                        calendarState.selectDay(cell)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 11)
        .lunaCard(cornerRadius: 14, topGlowTint: accent)
    }
}

private struct DayCellView: View, Equatable {
    @Environment(\.colorScheme) private var scheme
    @State private var isHovered: Bool = false

    let cell: DayCellModel
    let isToday: Bool
    let isSelected: Bool
    let hasEventMarker: Bool
    let showLunar: Bool
    let showHoliday: Bool
    let showHolidayMarker: Bool
    let accentColor: Color
    let accentFill: Color

    static func == (lhs: DayCellView, rhs: DayCellView) -> Bool {
        lhs.cell == rhs.cell
            && lhs.isToday == rhs.isToday
            && lhs.isSelected == rhs.isSelected
            && lhs.hasEventMarker == rhs.hasEventMarker
            && lhs.showLunar == rhs.showLunar
            && lhs.showHoliday == rhs.showHoliday
            && lhs.showHolidayMarker == rhs.showHolidayMarker
            && lhs.accentColor == rhs.accentColor
            && lhs.accentFill == rhs.accentFill
    }

    var body: some View {
        let subtitle: String? = {
            if showHoliday, let fest = cell.holidayName { return fest }
            if showLunar { return cell.lunarLabel }
            return nil
        }()
        let isHolidaySubtitle = showHoliday && cell.holidayName != nil
        let cellHeight: CGFloat = (showLunar || showHoliday) ? 44 : 34
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        VStack(spacing: 1.5) {
            Text("\(cell.dayNumber)")
                .font(.system(size: 13.5, weight: isToday ? .bold : (isSelected ? .semibold : .medium), design: .rounded))
                .monospacedDigit()
                .foregroundStyle(dayForeground)

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 8.5, weight: (isHolidaySubtitle || cell.isLunarMonthStart) ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(subtitleForeground(isHoliday: isHolidaySubtitle))
            }

            Circle()
                .fill(eventDotColor)
                .frame(width: 3.5, height: 3.5)
                .padding(.top, 1)
                .opacity(hasEventMarker ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: cellHeight)
        .background(cellBackground(shape: shape))
        .overlay(alignment: .topTrailing) {
            if showHolidayMarker, let badge = cell.statutoryStatus.badgeText {
                statutoryMicroBadge(text: badge, isHoliday: cell.statutoryStatus == .holiday)
            }
        }
        .overlay {
            if isSelected && !isToday {
                shape.strokeBorder(accentColor.opacity(0.75), lineWidth: 1.1)
            }
        }
        .contentShape(shape)
        .onHover { isHovered = $0 }
    }

    private var dayForeground: Color {
        if isToday { return .white }
        if !cell.isCurrentMonth { return LunaTheme.textTertiary(scheme) }
        if cell.isWeekend { return LunaTheme.textPrimary(scheme).opacity(0.72) }
        return LunaTheme.textPrimary(scheme)
    }

    private func subtitleForeground(isHoliday: Bool) -> Color {
        if isToday { return Color.white.opacity(0.88) }
        if !cell.isCurrentMonth { return LunaTheme.textTertiary(scheme).opacity(0.72) }
        if isHoliday { return LunaTheme.warmAmber }
        if cell.isLunarMonthStart { return LunaTheme.textPrimary(scheme).opacity(0.74) }
        return LunaTheme.textSecondary(scheme)
    }

    private var eventDotColor: Color {
        if isToday { return Color.white.opacity(0.92) }
        if !cell.isCurrentMonth { return accentColor.opacity(0.45) }
        return accentColor
    }

    @ViewBuilder
    private func cellBackground(shape: RoundedRectangle) -> some View {
        if isToday {
            shape.fill(accentFill)
        } else if isSelected {
            shape.fill(accentColor.opacity(scheme == .dark ? 0.14 : 0.11))
        } else if isHovered {
            shape.fill(LunaTheme.controlHover(scheme))
        } else {
            Color.clear
        }
    }

    private func statutoryMicroBadge(text: String, isHoliday: Bool) -> some View {
        let baseTint = isHoliday ? LunaTheme.calmRed : LunaTheme.warmAmber
        return Text(text)
            .font(.system(size: 7.5, weight: .bold))
            .foregroundStyle(isToday ? Color.white : baseTint)
            .padding(.horizontal, 2.5)
            .padding(.vertical, 0.5)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(isToday ? Color.white.opacity(0.22) : baseTint.opacity(scheme == .dark ? 0.20 : 0.14))
            )
            .opacity(cell.isCurrentMonth || isToday ? 1.0 : 0.36)
            .padding(.top, 2)
            .padding(.trailing, 2)
    }
}

// MARK: - Events & Reminders List

private struct EventsRemindersSection: View {
    @Environment(\.colorScheme) private var scheme
    let selectedDayKey: DayKey
    let eventStore: EventKitStore
    let accentColor: Color
    let accentFill: Color
    let onCreateNew: () -> Void
    let onEditEvent: (CalendarEventItem) -> Void
    let onEditReminder: (ReminderTaskItem) -> Void

    var body: some View {
        if !eventStore.hasCalendarAccess && !eventStore.hasReminderAccess {
            permissionPromptCard
        } else {
            let dayEvents = eventStore.events(for: selectedDayKey)
            let dayReminders = eventStore.reminders(for: selectedDayKey)

            if dayEvents.isEmpty && dayReminders.isEmpty {
                HStack(spacing: 7) {
                    if eventStore.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                        Text("正在同步日程…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LunaTheme.textSecondary(scheme))
                    } else {
                        Image(systemName: "calendar")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(LunaTheme.textTertiary(scheme))
                        Text("当日无日程与待办")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LunaTheme.textSecondary(scheme))
                    }

                    Spacer()

                    if !eventStore.isLoading {
                        Button(action: onCreateNew) {
                            HStack(spacing: 3) {
                                Image(systemName: "plus")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text("新建")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(accentColor.opacity(0.13)))
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
                    }
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 28)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 4) {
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
                    .padding(.vertical, 1)
                }
                .frame(maxHeight: 176)
            }
        }
    }

    /// Clean, borderless recessed permission card.
    private var permissionPromptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("允许访问日历与提醒事项")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LunaTheme.textPrimary(scheme))
            Text("授权后可在面板内按月异步查看与管理日程，数据仅在本地处理。")
                .font(.system(size: 11))
                .foregroundStyle(LunaTheme.textSecondary(scheme))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Button {
                    Task { await eventStore.requestCalendarAccess() }
                } label: {
                    Text("授权日历")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(accentFill))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))

                Button {
                    Task { await eventStore.requestReminderAccess() }
                } label: {
                    Text("授权提醒")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LunaTheme.textPrimary(scheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(LunaTheme.recessed(scheme)))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))

                Spacer()

                Button("暂不需要") {
                    AppSettings.shared.showEvents = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(LunaTheme.textTertiary(scheme))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LunaTheme.recessed(scheme))
        )
    }
}

private struct EventRowView: View {
    @Environment(\.colorScheme) private var scheme
    let event: CalendarEventItem
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(event.color)
                .frame(width: 3, height: 26)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(event.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LunaTheme.textPrimary(scheme))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(event.timeLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .monospacedDigit()

                    if let loc = event.location, !loc.isEmpty {
                        Text("· \(loc)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(LunaTheme.textTertiary(scheme))
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? LunaTheme.controlHover(scheme) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct ReminderRowView: View {
    @Environment(\.colorScheme) private var scheme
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

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    if let badge = reminder.priorityBadge {
                        Text(badge)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(reminder.color)
                    }
                    Text(reminder.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(reminder.isCompleted ? LunaTheme.textTertiary(scheme) : LunaTheme.textPrimary(scheme))
                        .strikethrough(reminder.isCompleted)
                        .lineLimit(1)
                }

                if let time = reminder.dueTimeLabel {
                    Text(time)
                        .font(.system(size: 10.5))
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .monospacedDigit()
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? LunaTheme.controlHover(scheme) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

// MARK: - Reusable Buttons & Update Pill

private struct HeaderStepButton: View {
    @Environment(\.colorScheme) private var scheme
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovered ? LunaTheme.textPrimary(scheme) : LunaTheme.textSecondary(scheme))
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered ? LunaTheme.controlHover(scheme) : Color.clear)
                )
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
        .help(help)
        .onHover { hovered = $0 }
    }
}

public struct IconHoverButton: View {
    @Environment(\.colorScheme) private var scheme
    let systemName: String
    var tint: Color = .secondary
    var hoverTint: Color? = nil
    var isActive: Bool = false
    var activeFill: Color = .clear
    var help: String = ""
    let action: () -> Void

    @State private var hovered = false

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hovered ? (hoverTint ?? LunaTheme.textPrimary(scheme)) : tint)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isActive
                                ? activeFill
                                : (hovered ? LunaTheme.controlHover(scheme) : Color.clear)
                        )
                )
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.93))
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
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(LunaTheme.safeGreen)
                        .frame(width: 5.5, height: 5.5)
                    Text("更新 v\(release.version)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(LunaTheme.safeGreen)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(LunaTheme.safeGreen.opacity(0.14)))
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
            .help("发现新版本 \(release.displayVersion)，点击应用内一键更新")
        }
    }
}
