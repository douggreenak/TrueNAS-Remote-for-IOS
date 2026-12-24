import SwiftUI

/// The server's jobs and alerts, over whichever screen is showing.
struct ActivityView: View {
    enum Page: String, CaseIterable { case alerts = "Alerts", jobs = "Jobs" }

    @Environment(\.dismiss) private var dismiss
    @State private var page: Page
    private let center = JobCenter.shared

    init() {
        _page = State(initialValue: Navigator.shared.activityPage
            ?? (JobCenter.shared.runningCount > 0 ? .jobs : .alerts))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch page {
                case .alerts: AlertsList()
                case .jobs:   JobsList()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Show", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle("Activity")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .notices()
        .task {
            // Events keep this current too; polling covers any that were missed.
            while !Task.isCancelled {
                await center.refresh()
                try? await Task.sleep(for: .seconds(center.runningCount > 0 ? 2 : 10))
            }
        }
    }
}

// MARK: - Button

private struct ActivityButton: ViewModifier {
    @Environment(SystemViewModel.self) private var system
    @Environment(\.dynamicTypeSize) private var typeSize
    private let center = JobCenter.shared

    func body(content: Content) -> some View {
        let running = center.runningCount, alerts = system.activeAlerts.count
        // The badge grows with the text, whatever the button allows, and would cover the bell.
        let besideBell = typeSize > .xLarge
        content.toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Navigator.shared.showActivity() } label: {
                    HStack(spacing: 6) {
                        if running > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                Text("\(running)").monospacedDigit()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        HStack(spacing: 2) {
                            Image(systemName: "bell")
                            if besideBell && alerts > 0 {
                                Text("\(alerts)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.red)
                            }
                        }
                    }
                }
                .badge(besideBell ? 0 : alerts)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .accessibilityLabel("Activity")
                .accessibilityValue("\(running) running, \(alerts) alerts")
                .accessibilityIdentifier("activity")
            }
        }
    }
}

extension View {
    /// Opens the jobs and alerts. Every screen that can be navigated to has one.
    func activityButton() -> some View { modifier(ActivityButton()) }
}

// MARK: - Jobs

private struct JobsList: View {
    private let center = JobCenter.shared

    var body: some View {
        ListState(isEmpty: center.serverJobs.isEmpty, failures: center.failures, sections: ["jobs"],
                  empty: EmptyText("No Jobs", icon: "checklist", detail: "The server has not run any jobs recently."),
                  refresh: { await center.refresh() }) {
            List {
                let running = center.serverJobs.filter(\.isRunning)
                let recent = center.serverJobs.filter { !$0.isRunning }
                if !running.isEmpty {
                    Section("Running (\(running.count))") { rows(running) }
                }
                if !recent.isEmpty {
                    Section("Recent") { rows(recent) }
                }
            }
        }
        .navigationDestination(for: Int.self) { JobDetailView(id: $0) }
    }

    private func rows(_ jobs: [ServerJob]) -> some View {
        ForEach(jobs) { job in
            NavigationLink(value: job.id) {
                HStack(spacing: 12) {
                    Image(systemName: job.icon).foregroundStyle(job.color).frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.title).font(.subheadline.weight(.medium)).lineLimit(2)
                        if job.isRunning, let percent = job.progress?.percent {
                            ProgressView(value: min(max(percent, 0), 100), total: 100)
                        }
                        Text(job.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct JobDetailView: View {
    let id: Int
    @State private var pending: PendingAction?
    @State private var abortError: String?
    private let center = JobCenter.shared

    var body: some View {
        List {
            if let job = center.serverJobs.first(where: { $0.id == id }) {
                Section {
                    LabeledContent("Status", value: job.stateLabel)
                    if job.isRunning, let percent = job.progress?.percent {
                        ProgressView(value: min(max(percent, 0), 100), total: 100) {
                            Text(job.progress?.description ?? "").font(.caption)
                        }
                    }
                    LabeledContent("Method", value: job.method)
                    if let date = job.timeStarted?.date {
                        LabeledContent("Started", value: date.formatted(date: .abbreviated, time: .standard))
                    }
                    if let date = job.timeFinished?.date {
                        LabeledContent("Finished", value: date.formatted(date: .abbreviated, time: .standard))
                    }
                }
                if let error = job.error, !error.isEmpty {
                    Section("Error") { Text(error).font(.callout).textSelection(.enabled) }
                }
                if let logs = job.logsExcerpt, !logs.isEmpty {
                    Section("Log") { Text(logs).font(.caption.monospaced()).textSelection(.enabled) }
                }
                if job.isRunning && job.abortable == true {
                    Section {
                        Button("Abort Job", role: .destructive) {
                            pending = PendingAction(title: "Abort", target: job.title,
                                                    effects: ["The job stops and its work may be left unfinished."],
                                                    button: "Abort Job") {
                                Task {
                                    do { try await center.abort(id: job.id) }
                                    catch { abortError = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
            } else {
                Text("The server no longer lists this job.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Job")
        .confirmation($pending)
        .alert("Could Not Abort", isPresented: .constant(abortError != nil)) {
            Button("OK") { abortError = nil }
        } message: { Text(abortError ?? "") }
    }
}

// MARK: - Alerts

/// Also the Alerts tab of the System screen.
struct AlertsList: View {
    @Environment(SystemViewModel.self) private var vm
    @Environment(\.isCompactMode) private var isCompactMode
    @State private var failure: String?

    var body: some View {
        ListState(isEmpty: vm.alerts.isEmpty, failures: vm.failures, sections: ["alerts"],
                  empty: EmptyText("No Alerts", icon: "checkmark.circle.fill", detail: "System is healthy."),
                  refresh: { await vm.refreshAlerts() }) {
            List {
                let active = vm.activeAlerts
                let dismissed = vm.alerts.filter(\.dismissed)
                if !active.isEmpty {
                    Section("Active (\(active.count))") {
                        ForEach(active) { row($0, action: "Dismiss", icon: "checkmark.circle", method: "alert.dismiss") }
                    }
                }
                if !dismissed.isEmpty {
                    Section("Dismissed") {
                        ForEach(dismissed) {
                            row($0, action: "Restore", icon: "arrow.uturn.backward.circle", method: "alert.restore")
                        }
                    }
                }
            }
        }
        .alert("Could Not Change Alert", isPresented: .constant(failure != nil)) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func row(_ alert: TrueNASAlert, action: String, icon: String, method: String) -> some View {
        let change = {
            _ = Task {
                do { try await vm.setDismissed(!alert.dismissed, alert) }
                catch { failure = error.localizedDescription }
            }
        }
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: alert.level.icon)
                    .foregroundStyle(alert.level.color)
                    .frame(minWidth: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.message).font(.subheadline)
                    HStack(spacing: 8) {
                        Text(alert.source)
                        Text(alert.relativeTime)
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .opacity(alert.dismissed ? 0.5 : 1)
            Spacer(minLength: 0)
            Button(action, systemImage: icon, action: change)
                .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                .requires(method)
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
        .compactListRow(isCompactMode)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(action, systemImage: icon, action: change).tint(.blue).requires(method)
        }
    }
}
