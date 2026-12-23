import Foundation
import SwiftUI

struct Certificate: Identifiable {
    let id: Int
    let name: String
    let commonName: String
    let issuer: String
    let san: [String]        // Subject Alternative Names
    /// Unknown when the server sends no date, or one the app cannot read.
    let from: Date?
    let until: Date?
    let keyType: String      // RSA, EC
    let keyLength: Int

    var daysUntilExpiry: Int? {
        until.flatMap { Calendar.current.dateComponents([.day], from: Date(), to: $0).day }
    }

    var expiryColor: Color {
        guard let days = daysUntilExpiry else { return .secondary }
        switch days {
        case ..<30:  return .red
        case ..<90:  return .orange
        default:     return .green
        }
    }

    var expiryLabel: String {
        guard let until, let d = daysUntilExpiry else { return "Expiry unknown" }
        if until < Date() { return "Expired" }
        if d < 1  { return "Expires today" }
        if d < 30 { return "Expires in \(d) day\(d == 1 ? "" : "s")" }
        return "Valid"
    }

    /// The server writes "Tue Dec 22 10:00:00 2026", padding single-digit days with a space.
    nonisolated static func date(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return format.date(from: text.split(separator: " ").joined(separator: " "))
    }
}
