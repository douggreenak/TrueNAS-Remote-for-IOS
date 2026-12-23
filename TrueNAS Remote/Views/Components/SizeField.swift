import SwiftUI

/// A number of bytes, typed in a convenient unit. Empty means `nil`.
struct SizeField: View {
    let title: String
    @Binding var bytes: Int64?
    @State private var text: String
    @State private var unit: Unit

    enum Unit: Int64, CaseIterable {
        case mib = 1_048_576, gib = 1_073_741_824, tib = 1_099_511_627_776
        var label: String {
            switch self {
            case .mib: "MiB"
            case .gib: "GiB"
            case .tib: "TiB"
            }
        }
    }

    init(_ title: String, bytes: Binding<Int64?>) {
        self.title = title
        _bytes = bytes
        let value = bytes.wrappedValue
        let unit = Self.unit(for: value)
        _unit = State(initialValue: unit)
        _text = State(initialValue: value.map {
            (Double($0) / Double(unit.rawValue)).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
        } ?? "")
    }

    /// The largest unit that shows the value without a long fraction.
    static func unit(for bytes: Int64?) -> Unit {
        guard let bytes, bytes > 0 else { return .gib }
        return Unit.allCases.last { bytes % $0.rawValue == 0 } ?? (bytes >= Unit.gib.rawValue ? .gib : .mib)
    }

    static func bytes(_ text: String, _ unit: Unit) -> Int64? {
        guard let number = try? Double(text, format: .number), number >= 0, number < 1_000_000 else { return nil }
        return Int64(number * Double(unit.rawValue))
    }

    var body: some View {
        HStack {
            TextField(title, text: $text, prompt: Text("None"))
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
            Picker("Unit", selection: $unit) {
                ForEach(Unit.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
        }
        // Only what the user changes is written back, so opening a form alters nothing.
        .onChange(of: text) { bytes = Self.bytes(text, unit) }
        .onChange(of: unit) { bytes = Self.bytes(text, unit) }
        .labeled(title)
    }
}

private extension View {
    func labeled(_ title: String) -> some View { LabeledContent(title) { self } }
}
