import SwiftUI

/// Sections of a form for choosing when a task runs.
struct ScheduleEditor: View {
    @Binding var schedule: CronSchedule
    @State private var frequency: CronSchedule.Frequency

    init(schedule: Binding<CronSchedule>) {
        _schedule = schedule
        _frequency = State(initialValue: schedule.wrappedValue.frequency)
    }

    var body: some View {
        Section {
            Picker("Repeats", selection: $frequency) {
                ForEach(CronSchedule.Frequency.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: frequency) { _, new in schedule.change(to: new) }

            switch frequency {
            case .custom:
                field("Minute", $schedule.minute)
                field("Hour", $schedule.hour)
                field("Day of month", $schedule.dom)
                field("Month", $schedule.month)
                field("Day of week", $schedule.dow)
            case .hourly:
                Picker("Minute", selection: $schedule.time.minute) {
                    ForEach(0..<60, id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                }
                .onChange(of: schedule.minute) { schedule.hour = "*" }
            case .weekly:
                DayPicker(days: Binding(get: { schedule.days ?? [] },
                                        set: { schedule.dow = $0.sorted().map(String.init).joined(separator: ",") }))
                time
            case .monthly:
                Picker("Day", selection: $schedule.dom) {
                    ForEach(1...31, id: \.self) { Text("\($0)").tag(String($0)) }
                }
                time
            case .daily:
                time
            }
        } header: { Text("Schedule") } footer: {
            switch frequency {
            case .custom:  Text("Cron fields. * means every, and 1 is Monday. Example: hour */6 runs every six hours.")
            case .monthly: Text((Int(schedule.dom) ?? 1) > 28 ? "Skipped in months without this day. Times are the server\u{2019}s." : "Times are the server\u{2019}s.")
            default:       Text("Times are the server\u{2019}s.")
            }
        }
    }

    private var time: some View { ClockPicker(title: "Time", hour: $schedule.time.hour, minute: $schedule.time.minute) }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .font(.body.monospaced())
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }
}

/// A time of day on the server's clock, so the phone's time zone plays no part.
struct ClockPicker: View {
    let title: String
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)) ?? Date() },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                hour = parts.hour ?? 0
                minute = parts.minute ?? 0
            }), displayedComponents: .hourAndMinute)
    }
}

/// Seven round buttons. At least one day stays chosen.
struct DayPicker: View {
    @Binding var days: Set<Int>

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { day in
                let chosen = days.contains(day)
                // The calendar counts from Sunday.
                let index = day % 7
                Button {
                    if !chosen { days.insert(day) } else if days.count > 1 { days.remove(day) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[index])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(chosen ? Color.white : Color.primary)
                        .background(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[index])
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}
