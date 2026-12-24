import Foundation

/// When a task runs, in the server's cron fields.
nonisolated struct CronSchedule: Decodable, Equatable, Sendable {
    var minute = "0"
    var hour = "0"
    var dom = "*"
    var month = "*"
    /// 1 is Monday and 7 is Sunday.
    var dow = "*"

    enum Frequency: String, CaseIterable, Identifiable {
        case hourly, daily, weekly, monthly, custom
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    private enum CodingKeys: String, CodingKey { case minute, hour, dom, month, dow }

    init(minute: String = "0", hour: String = "0", dom: String = "*", month: String = "*", dow: String = "*") {
        self.minute = minute; self.hour = hour; self.dom = dom; self.month = month; self.dow = dow
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minute = try c.decodeIfPresent(String.self, forKey: .minute) ?? "0"
        hour   = try c.decodeIfPresent(String.self, forKey: .hour) ?? "0"
        dom    = try c.decodeIfPresent(String.self, forKey: .dom) ?? "*"
        month  = try c.decodeIfPresent(String.self, forKey: .month) ?? "*"
        dow    = try c.decodeIfPresent(String.self, forKey: .dow) ?? "*"
    }

    /// In words where possible, otherwise as cron writes it.
    var summary: String {
        month == "*" ? TrueNASNetworkManager.shared.scheduleString(hour, minute, dow: dow, dom: dom) : "Cron: \(minute) \(hour) \(dom) \(month) \(dow)"
    }

    var parameters: [String: String] { ["minute": minute, "hour": hour, "dom": dom, "month": month, "dow": dow] }

    /// Days chosen, or `nil` when `dow` is not a plain list of them.
    var days: Set<Int>? {
        if dow == "*" { return Set(1...7) }
        let names = ["sun": 7, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6]
        var result: Set<Int> = []
        for part in dow.lowercased().split(separator: ",") {
            guard let day = Int(part) ?? names[String(part)], (0...7).contains(day) else { return nil }
            result.insert(day == 0 ? 7 : day)
        }
        return result.isEmpty ? nil : result
    }

    /// Custom when the simple choices cannot express it without losing something.
    var frequency: Frequency {
        guard month == "*", let m = Int(minute), (0...59).contains(m) else { return .custom }
        if hour == "*" { return dom == "*" && dow == "*" ? .hourly : .custom }
        guard let h = Int(hour), (0...23).contains(h) else { return .custom }
        if dom == "*" { return dow == "*" ? .daily : days == nil ? .custom : .weekly }
        guard let d = Int(dom), (1...31).contains(d), dow == "*" else { return .custom }
        return .monthly
    }

    /// Keeps whatever the new frequency can still use.
    mutating func change(to new: Frequency) {
        guard new != .custom else { return }
        if Int(minute) == nil { minute = "0" }
        month = "*"
        if new == .hourly { hour = "*" } else if Int(hour) == nil { hour = "0" }
        dom = new == .monthly ? (Int(dom) == nil ? "1" : dom) : "*"
        dow = new == .weekly ? (days == nil || dow == "*" ? "7" : dow) : "*"
    }

    var time: (hour: Int, minute: Int) {
        get { (Int(hour) ?? 0, Int(minute) ?? 0) }
        set { hour = String(newValue.hour); minute = String(newValue.minute) }
    }
}
