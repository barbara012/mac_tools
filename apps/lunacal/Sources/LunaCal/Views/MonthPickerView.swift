import SwiftUI

public struct MonthPickerView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var year: Int
    @State private var hoveredMonth: Int?
    let selectedMonth: MonthKey
    let accentColor: Color
    let accentFill: Color
    let onSelect: (Int, Int) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    public init(
        initialYear: Int,
        selectedMonth: MonthKey,
        accentColor: Color,
        accentFill: Color? = nil,
        onSelect: @escaping (Int, Int) -> Void
    ) {
        self._year = State(initialValue: initialYear)
        self.selectedMonth = selectedMonth
        self.accentColor = accentColor
        self.accentFill = accentFill ?? accentColor
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                IconHoverButton(
                    systemName: "chevron.left",
                    tint: LunaTheme.textSecondary(scheme),
                    help: "上一年"
                ) {
                    year -= 1
                }
                Spacer()
                Text("\(String(year))年")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(LunaTheme.textPrimary(scheme))
                Spacer()
                IconHoverButton(
                    systemName: "chevron.right",
                    tint: LunaTheme.textSecondary(scheme),
                    help: "下一年"
                ) {
                    year += 1
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(1...12, id: \.self) { m in
                    let isCurrent = (year == selectedMonth.year && m == selectedMonth.month)
                    let isHovered = hoveredMonth == m
                    Button {
                        onSelect(year, m)
                    } label: {
                        Text("\(m)月")
                            .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(isCurrent ? .white : LunaTheme.textPrimary(scheme))
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(
                                        isCurrent
                                            ? accentFill
                                            : (isHovered ? LunaTheme.controlHover(scheme) : LunaTheme.recessed(scheme))
                                    )
                            )
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                    .onHover { hovering in
                        if hovering { hoveredMonth = m }
                        else if hoveredMonth == m { hoveredMonth = nil }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 220)
        .background(LunaTheme.canvas(scheme).ignoresSafeArea())
    }
}

public struct CalendarListPopover: View {
    @Environment(\.colorScheme) private var scheme
    let eventStore: EventKitStore
    @State private var hoveredID: String?

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !eventStore.eventCalendars.isEmpty {
                    Text("日历")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .padding(.horizontal, 6)

                    VStack(spacing: 2) {
                        ForEach(eventStore.eventCalendars) { cal in
                            calendarRow(cal)
                        }
                    }
                }

                if !eventStore.reminderCalendars.isEmpty {
                    if !eventStore.eventCalendars.isEmpty {
                        Rectangle()
                            .fill(LunaTheme.hairline(scheme))
                            .frame(height: 0.5)
                            .padding(.vertical, 2)
                    }
                    Text("提醒事项")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .padding(.horizontal, 6)

                    VStack(spacing: 2) {
                        ForEach(eventStore.reminderCalendars) { cal in
                            calendarRow(cal)
                        }
                    }
                }

                if eventStore.eventCalendars.isEmpty && eventStore.reminderCalendars.isEmpty {
                    Text("暂无可用日历或提醒列表")
                        .font(.system(size: 12))
                        .foregroundStyle(LunaTheme.textSecondary(scheme))
                        .padding(6)
                }
            }
            .padding(10)
        }
        .frame(width: 228)
        .frame(maxHeight: 280)
        .background(LunaTheme.canvas(scheme).ignoresSafeArea())
    }

    private func calendarRow(_ cal: CalendarSourceInfo) -> some View {
        let isOn = eventStore.isCalendarVisible(cal.id)
        let isHovered = hoveredID == cal.id
        return Button {
            eventStore.toggleCalendarVisibility(cal.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(isOn ? cal.color : LunaTheme.textTertiary(scheme))
                Text(cal.title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LunaTheme.textPrimary(scheme))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? LunaTheme.controlHover(scheme) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredID = cal.id }
            else if hoveredID == cal.id { hoveredID = nil }
        }
    }
}
