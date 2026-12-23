import SwiftUI

public struct MonthPickerView: View {
    @State private var year: Int
    let selectedMonth: MonthKey
    let accentColor: Color
    let onSelect: (Int, Int) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    public init(
        initialYear: Int,
        selectedMonth: MonthKey,
        accentColor: Color,
        onSelect: @escaping (Int, Int) -> Void
    ) {
        self._year = State(initialValue: initialYear)
        self.selectedMonth = selectedMonth
        self.accentColor = accentColor
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                IconHoverButton(systemName: "chevron.left", help: "上一年") {
                    year -= 1
                }
                Spacer()
                Text("\(String(year))年")
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                IconHoverButton(systemName: "chevron.right", help: "下一年") {
                    year += 1
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(1...12, id: \.self) { m in
                    let isCurrent = (year == selectedMonth.year && m == selectedMonth.month)
                    Button {
                        onSelect(year, m)
                    } label: {
                        Text("\(m)月")
                            .font(.system(size: 12.5, weight: isCurrent ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(isCurrent ? .white : .primary)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isCurrent ? accentColor : Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 210)
    }
}

public struct CalendarListPopover: View {
    let eventStore: EventKitStore

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !eventStore.eventCalendars.isEmpty {
                    Text("日历")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(eventStore.eventCalendars) { cal in
                        calendarRow(cal)
                    }
                }

                if !eventStore.reminderCalendars.isEmpty {
                    if !eventStore.eventCalendars.isEmpty {
                        Divider()
                    }
                    Text("提醒事项")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(eventStore.reminderCalendars) { cal in
                        calendarRow(cal)
                    }
                }

                if eventStore.eventCalendars.isEmpty && eventStore.reminderCalendars.isEmpty {
                    Text("暂无可用日历或提醒列表")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .frame(width: 220)
        .frame(maxHeight: 280)
    }

    private func calendarRow(_ cal: CalendarSourceInfo) -> some View {
        let isOn = eventStore.isCalendarVisible(cal.id)
        return Button {
            eventStore.toggleCalendarVisibility(cal.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(cal.color)
                Text(cal.title)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
