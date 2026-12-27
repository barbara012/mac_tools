import SwiftUI

public enum EventEditorContext: Identifiable {
    case createNew
    case editEvent(CalendarEventItem)
    case editReminder(ReminderTaskItem)

    public var id: String {
        switch self {
        case .createNew: return "new"
        case .editEvent(let e): return "ev_\(e.id)"
        case .editReminder(let r): return "rem_\(r.id)"
        }
    }
}

public struct EventEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let context: EventEditorContext
    @State private var eventStore = EventKitStore.shared

    @State private var isEvent: Bool = true
    @State private var title: String = ""
    @State private var location: String = ""
    @State private var notes: String = ""
    @State private var selectedCalendarID: String = ""
    @State private var isAllDay: Bool = false
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var recurrence: RecurrenceOption = .none
    @State private var alarm: AlarmOption = .none
    @State private var priority: PriorityOption = .none
    @State private var errorMessage: String?
    @State private var showDeleteConfirm: Bool = false

    public init(context: EventEditorContext, defaultDate: Date) {
        self.context = context
        let cal = Calendar.autoupdatingCurrent
        let nowHour = cal.component(.hour, from: Date())
        let baseStart = cal.date(bySettingHour: min(nowHour + 1, 23), minute: 0, second: 0, of: defaultDate) ?? defaultDate
        let baseEnd = baseStart.addingTimeInterval(3600)

        switch context {
        case .createNew:
            _isEvent = State(initialValue: EventKitStore.shared.hasCalendarAccess)
            _startDate = State(initialValue: baseStart)
            _endDate = State(initialValue: baseEnd)
            _selectedCalendarID = State(initialValue: EventKitStore.shared.defaultEventCalendarID ?? EventKitStore.shared.defaultReminderCalendarID ?? "")
        case .editEvent(let ev):
            _isEvent = State(initialValue: true)
            _title = State(initialValue: ev.title)
            _location = State(initialValue: ev.location ?? "")
            _notes = State(initialValue: ev.notes ?? "")
            _selectedCalendarID = State(initialValue: ev.calendarID)
            _isAllDay = State(initialValue: ev.isAllDay)
            _startDate = State(initialValue: ev.startDate)
            _endDate = State(initialValue: ev.endDate)
        case .editReminder(let rem):
            _isEvent = State(initialValue: false)
            _title = State(initialValue: rem.title)
            _notes = State(initialValue: rem.notes ?? "")
            _selectedCalendarID = State(initialValue: rem.calendarID)
            _isAllDay = State(initialValue: !rem.hasTime)
            _startDate = State(initialValue: rem.dueDate ?? baseStart)
            _endDate = State(initialValue: baseEnd)
            let pOpt: PriorityOption = {
                switch rem.priority {
                case 1...4: return .high
                case 5: return .medium
                case 6...9: return .low
                default: return .none
                }
            }()
            _priority = State(initialValue: pOpt)
        }
    }

    private var isEditing: Bool {
        if case .createNew = context { return false }
        return true
    }

    private var writableCalendars: [CalendarSourceInfo] {
        let list = isEvent ? eventStore.eventCalendars : eventStore.reminderCalendars
        return list.filter(\.allowsContentModifications)
    }

    public var body: some View {
        VStack(spacing: 12) {
            if !isEditing {
                Picker("", selection: $isEvent) {
                    Text("日程").tag(true)
                    Text("提醒事项").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: isEvent) { _, newValue in
                    selectedCalendarID = (newValue ? eventStore.defaultEventCalendarID : eventStore.defaultReminderCalendarID) ?? ""
                }
            } else {
                Text(isEvent ? "编辑日程" : "编辑提醒事项")
                    .font(.headline)
            }

            Form {
                TextField("标题", text: $title)

                if isEvent {
                    TextField("位置", text: $location)
                }

                if !writableCalendars.isEmpty {
                    Picker(isEvent ? "日历" : "列表", selection: $selectedCalendarID) {
                        ForEach(writableCalendars) { cal in
                            Text(cal.title).tag(cal.id)
                        }
                    }
                }

                Toggle("全天", isOn: $isAllDay)

                if isEvent {
                    DatePicker(
                        "开始时间",
                        selection: $startDate,
                        displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    DatePicker(
                        "结束时间",
                        selection: $endDate,
                        in: startDate...,
                        displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    Picker("重复", selection: $recurrence) {
                        ForEach(RecurrenceOption.allCases) { opt in
                            Text(opt.title).tag(opt)
                        }
                    }
                } else {
                    DatePicker(
                        "截止时间",
                        selection: $startDate,
                        displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    Picker("优先级", selection: $priority) {
                        ForEach(PriorityOption.allCases) { opt in
                            Text(opt.title).tag(opt)
                        }
                    }
                }

                Picker("提醒", selection: $alarm) {
                    ForEach(AlarmOption.allCases) { opt in
                        Text(opt.title).tag(opt)
                    }
                }

                TextField("备注", text: $notes, axis: .vertical)
                    .lineLimit(2...4)
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if isEditing {
                    Button("删除", role: .destructive) {
                        showDeleteConfirm = true
                    }
                    .confirmationDialog("确定要删除此条目吗？", isPresented: $showDeleteConfirm) {
                        Button("删除", role: .destructive) { performDelete() }
                        Button("取消", role: .cancel) {}
                    }
                }

                Spacer()

                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("保存") { performSave() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppSettings.shared.accentColor.fillColor)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func performSave() {
        do {
            if isEvent {
                let existingID: String? = {
                    if case .editEvent(let ev) = context { return ev.eventIdentifier }
                    return nil
                }()
                try eventStore.saveEvent(
                    existingIdentifier: existingID,
                    title: title,
                    location: location,
                    notes: notes,
                    calendarID: selectedCalendarID.isEmpty ? nil : selectedCalendarID,
                    isAllDay: isAllDay,
                    startDate: startDate,
                    endDate: max(endDate, startDate),
                    recurrence: recurrence,
                    alarm: alarm
                )
            } else {
                let existingID: String? = {
                    if case .editReminder(let rem) = context { return rem.id }
                    return nil
                }()
                try eventStore.saveReminder(
                    existingIdentifier: existingID,
                    title: title,
                    notes: notes,
                    calendarID: selectedCalendarID.isEmpty ? nil : selectedCalendarID,
                    dueDate: startDate,
                    isAllDay: isAllDay,
                    priority: priority,
                    alarm: alarm
                )
            }
            dismiss()
        } catch {
            errorMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func performDelete() {
        do {
            switch context {
            case .editEvent(let ev):
                try eventStore.deleteEvent(eventIdentifier: ev.eventIdentifier)
            case .editReminder(let rem):
                try eventStore.deleteReminder(identifier: rem.id)
            case .createNew:
                break
            }
            dismiss()
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }
}
