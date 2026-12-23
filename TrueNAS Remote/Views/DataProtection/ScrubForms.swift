import SwiftUI

struct ScrubForm: View {
    let task: ScrubTask?
    /// Pools that have no schedule yet; the server allows one each.
    let pools: [StoragePool]
    let vm: DataProtectionViewModel
    @State private var pool: Int?
    @State private var threshold: Int
    @State private var description: String
    @State private var enabled: Bool
    @State private var schedule: CronSchedule

    init(task: ScrubTask?, pools: [StoragePool], vm: DataProtectionViewModel) {
        self.task = task
        self.pools = pools
        self.vm = vm
        _pool = State(initialValue: task?.poolID ?? pools.first?.id)
        _threshold = State(initialValue: task?.threshold ?? 35)
        _description = State(initialValue: task?.description ?? "")
        _enabled = State(initialValue: task?.enabled ?? true)
        _schedule = State(initialValue: task?.cron ?? CronSchedule(dow: "7"))
    }

    var body: some View {
        ServerForm(title: task == nil ? "New Scrub Schedule" : "Scrub Schedule", submitLabel: task == nil ? "Create" : "Save",
                   shownFields: ["pool", "threshold", "description"], canSubmit: pool != nil, isLong: true) {
            var data: [String: Any] = ["threshold": threshold, "description": description, "enabled": enabled,
                                       "schedule": schedule.parameters]
            if task == nil { data["pool"] = pool }
            try await vm.saveScrub(id: task?.id, data)
        } fields: { errors in
            Section {
                ValidatedField(key: "pool", errors: errors) {
                    if let task {
                        LabeledContent("Pool", value: task.poolName)
                    } else if pools.isEmpty {
                        Text("Every pool already has a scrub schedule.").foregroundStyle(.secondary)
                    } else {
                        Picker("Pool", selection: $pool) { ForEach(pools) { Text($0.name).tag(Optional($0.id)) } }
                    }
                }
                ValidatedField(key: "description", errors: errors) { TextField("Description", text: $description) }
                Toggle("Enabled", isOn: $enabled)
            }
            ScheduleEditor(schedule: $schedule)
            Section {
                ValidatedField(key: "threshold", errors: errors) {
                    Stepper("At least \(threshold) days apart", value: $threshold, in: 0...365)
                }
            } footer: {
                Text("A run is skipped if the last scrub finished more recently than this. With a weekly schedule, 35 days means about once a month.")
            }
        }
    }
}

/// When rebuilding a pool may take priority over other work.
struct ResilverForm: View {
    let settings: ResilverSettings
    @State private var draft: ResilverSettings

    init(settings: ResilverSettings) {
        self.settings = settings
        _draft = State(initialValue: settings)
    }

    var body: some View {
        ServerForm(title: "Resilver Priority", submitLabel: "Save", shownFields: ["begin", "end", "weekday"],
                   canSubmit: draft != settings, isLong: true) {
            try await TrueNASNetworkManager.shared.updateResilver(draft)
            Notices.shared.show("Changes saved")
        } fields: { errors in
            Section {
                Toggle("Rebuild faster at set times", isOn: $draft.enabled)
            } footer: { Text("Rebuilding a pool after replacing a disk then takes priority over other work, which may be slower.") }
            if draft.enabled {
                Section {
                    ValidatedField(key: "weekday", errors: errors) { DayPicker(days: $draft.days) }
                    ValidatedField(key: "begin", errors: errors) {
                        ClockPicker(title: "From", hour: $draft.begin.hour, minute: $draft.begin.minute)
                    }
                    ValidatedField(key: "end", errors: errors) {
                        ClockPicker(title: "Until", hour: $draft.end.hour, minute: $draft.end.minute)
                    }
                } footer: { Text("Times are the server\u{2019}s.") }
            }
        }
    }
}
