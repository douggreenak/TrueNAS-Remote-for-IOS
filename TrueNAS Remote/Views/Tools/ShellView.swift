import SwiftUI
import UIKit

struct ShellView: View {
    @State private var session: ShellSession
    @State private var isTyping = false
    @State private var holdsControl = false
    @AppStorage("shellFontSize") private var fontSize = 12.0
    @Environment(\.scenePhase) private var scenePhase

    init(target: ShellTarget) { _session = State(initialValue: ShellSession(target: target)) }

    private var font: UIFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    private var cell: CGSize {
        let width = ("MMMMMMMMMM" as NSString).size(withAttributes: [.font: font]).width / 10
        return CGSize(width: width, height: ceil(font.lineHeight))
    }

    var body: some View {
        screen
            .background(Color.black)
            .contentShape(Rectangle())
            .onTapGesture { isTyping = true }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Terminal")
            .accessibilityValue(session.terminal.text)
            .accessibilityIdentifier("terminal")
            .background { KeyCatcher(isActive: $isTyping, holdsControl: $holdsControl, session: session).frame(width: 1, height: 1) }
            .overlay { status }
            .safeAreaInset(edge: .bottom, spacing: 0) { if session.phase == .open { keyBar } }
            .navigationTitle(session.target.title)
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    actions
                }
            }
            .onAppear { if session.phase == .connecting { session.start() } }
            .onDisappear { session.stop() }
            .onChange(of: session.phase) { _, phase in isTyping = phase == .open }
            .task { if session.phase == .open { isTyping = true } }
    }

    private var actions: some View {
        Menu("Shell Actions", systemImage: "ellipsis") {
            Button("Copy Everything", systemImage: "doc.on.doc") { UIPasteboard.general.string = session.terminal.text; Notices.shared.show("Copied") }
            Button("Paste", systemImage: "doc.on.clipboard") { if let text = UIPasteboard.general.string { session.paste(text) } }.disabled(session.phase != .open)
            Divider()
            Button("Larger Text", systemImage: "textformat.size.larger") { fontSize = min(24, fontSize + 1) }
            Button("Smaller Text", systemImage: "textformat.size.smaller") { fontSize = max(7, fontSize - 1) }
        }
    }

    private var screen: some View {
        GeometryReader { area in
            let size = cell
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let terminal = session.terminal
                    ForEach(Array(terminal.history.enumerated()), id: \.offset) { _, line in row(line, nil, size) }
                    ForEach(Array(terminal.screen.enumerated()), id: \.offset) { index, line in
                        row(line, terminal.showsCursor && index == terminal.cursor.row ? terminal.cursor.column : nil, size)
                    }
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: area.size, initial: true) { fit(area.size) }
            .onChange(of: fontSize) { fit(area.size) }
        }
    }

    private func fit(_ area: CGSize) {
        let size = cell
        guard area.width > 40, area.height > 40 else { return }
        session.resize(columns: max(10, Int((area.width - 12) / size.width)), rows: max(3, Int(area.height / size.height)))
    }

    private func row(_ line: Terminal.Line, _ cursor: Int?, _ size: CGSize) -> some View {
        Text(TerminalPalette.text(line, cursor: cursor)).font(Font(font)).lineLimit(1).fixedSize().frame(height: size.height, alignment: .leading)
    }

    @ViewBuilder private var status: some View {
        switch session.phase {
        case .connecting: ProgressView().controlSize(.large).tint(.white)
        case .open: EmptyView()
        case .ended(let reason):
            VStack(spacing: 12) {
                Label(reason == nil ? "Session Ended" : "Could Not Continue", systemImage: reason == nil ? "checkmark.circle" : "exclamationmark.triangle").font(.headline)
                if let reason { Text(reason).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                Button("Connect Again") { session.start() }.buttonStyle(.borderedProminent)
            }
            .padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).padding()
        }
    }

    private var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("esc", "Escape") { session.press(.escape) }
                key("tab", "Tab") { session.press(.tab) }
                key("ctrl", "Control", isOn: holdsControl) { holdsControl.toggle() }
                key("^C", "Control C") { session.send(Data([3])) }
                symbol("arrow.up", "Up", .up); symbol("arrow.down", "Down", .down); symbol("arrow.left", "Left", .left); symbol("arrow.right", "Right", .right)
                ForEach(["/", "-", "|", "~", "*", "$"], id: \.self) { text in key(text, text) { session.send(Data(text.utf8)) } }
                symbol("arrow.up.to.line", "Page Up", .pageUp); symbol("arrow.down.to.line", "Page Down", .pageDown)
                key("home", "Home") { session.press(.home) }
                key("end", "End") { session.press(.end) }
                Button { isTyping.toggle() } label: { Image(systemName: isTyping ? "keyboard.chevron.compact.down" : "keyboard").frame(minWidth: 34, minHeight: 34) }
                    .accessibilityLabel(isTyping ? "Hide Keyboard" : "Show Keyboard")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .background(.bar)
    }

    private func key(_ text: String, _ name: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(.callout.monospaced()).frame(minWidth: 34, minHeight: 34).padding(.horizontal, 4) }
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? Color.accentColor : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(name)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
    private func symbol(_ icon: String, _ name: String, _ key: TerminalKey) -> some View {
        Button { session.press(key) } label: { Image(systemName: icon).frame(minWidth: 34, minHeight: 34).padding(.horizontal, 2) }
            .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(name)
    }
}

enum TerminalPalette {
    private static let basic: [UInt32] = [0x000000, 0xCD3131, 0x0DBC79, 0xE5E510, 0x3B8EEA, 0xBC3FBC, 0x11A8CD, 0xE5E5E5, 0x7F7F7F, 0xF14C4C, 0x23D18B, 0xF5F543, 0x6CB2FF, 0xD670D6, 0x29B8DB, 0xFFFFFF]

    static func value(_ shade: Terminal.Shade) -> UInt32 {
        switch shade {
        case .rgb(let value): return value
        case .index(let index) where index < 16: return basic[Int(index)]
        case .index(let index) where index < 232:
            let steps: [UInt32] = [0, 95, 135, 175, 215, 255], i = Int(index) - 16
            return steps[i / 36] << 16 | steps[i / 6 % 6] << 8 | steps[i % 6]
        case .index(let index):
            let gray = 8 + 10 * UInt32(index - 232)
            return gray << 16 | gray << 8 | gray
        }
    }
    private static func color(_ shade: Terminal.Shade) -> Color {
        let value = value(shade)
        return Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// One line, with neighbors of the same style joined.
    static func text(_ line: Terminal.Line, cursor: Int?) -> AttributedString {
        var result = AttributedString()
        var start = 0
        func style(_ i: Int) -> Terminal.Style {
            var style = line[i].style
            if i == cursor { style.isInverse.toggle() }
            return style
        }
        while start < line.count {
            let style = style(start)
            var end = start + 1
            while end < line.count, self.style(line, end, cursor) == style { end += 1 }
            var part = AttributedString(String(line[start..<end].map(\.character)))
            var foreground = style.foreground.map(color) ?? Color(white: 0.9), background = style.background.map(color)
            if style.isInverse { (foreground, background) = (background ?? .black, style.foreground.map(color) ?? Color(white: 0.9)) }
            part.foregroundColor = style.isDim ? foreground.opacity(0.6) : foreground
            part.backgroundColor = background
            if style.isUnderlined { part.underlineStyle = .single }
            if style.isBold { part.inlinePresentationIntent = .stronglyEmphasized }
            result += part
            start = end
        }
        return result
    }
    private static func style(_ line: Terminal.Line, _ i: Int, _ cursor: Int?) -> Terminal.Style {
        var style = line[i].style
        if i == cursor { style.isInverse.toggle() }
        return style
    }
}

/// Brings up the keyboard and passes on what is typed, without a text field in between.
private struct KeyCatcher: UIViewRepresentable {
    @Binding var isActive: Bool
    @Binding var holdsControl: Bool
    let session: ShellSession

    func makeUIView(context: Context) -> KeyView { KeyView() }

    func updateUIView(_ view: KeyView, context: Context) {
        view.type = { text in
            if holdsControl, let first = text.first, let data = TerminalKey.control(first) {
                holdsControl = false
                session.send(data)
            } else { session.send(Data(text.replacing("\n", with: "\r").utf8)) }
        }
        view.press = { session.press($0) }
        view.control = { if let data = TerminalKey.control($0) { session.send(data) } }
        view.pasteText = { session.paste($0) }
        view.resigned = { if isActive { isActive = false } }
        let wanted = isActive
        // Changing the first responder during an update would change state during it too.
        Task { @MainActor in
            if wanted, !view.isFirstResponder { _ = view.becomeFirstResponder() } else if !wanted, view.isFirstResponder { _ = view.resignFirstResponder() }
        }
    }

    static func dismantleUIView(_ view: KeyView, coordinator: ()) { view.resigned = {}; _ = view.resignFirstResponder() }

    final class KeyView: UIView, UIKeyInput {
        var type: (String) -> Void = { _ in }
        var press: (TerminalKey) -> Void = { _ in }
        var control: (Character) -> Void = { _ in }
        var pasteText: (String) -> Void = { _ in }
        var resigned: () -> Void = {}

        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
        var keyboardType: UIKeyboardType = .asciiCapable
        var keyboardAppearance: UIKeyboardAppearance = .dark

        override var canBecomeFirstResponder: Bool { true }
        override func resignFirstResponder() -> Bool { defer { resigned() }; return super.resignFirstResponder() }
        var hasText: Bool { true }
        func insertText(_ text: String) { type(text) }
        func deleteBackward() { type("\u{7F}") }
        override func paste(_ sender: Any?) { if let text = UIPasteboard.general.string { pasteText(text) } }

        /// Keys of a hardware keyboard that type no text.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var others = presses
            for item in presses {
                guard let key = item.key else { continue }
                let special: TerminalKey? = switch key.keyCode {
                case .keyboardEscape: .escape
                case .keyboardTab: .tab
                case .keyboardUpArrow: .up
                case .keyboardDownArrow: .down
                case .keyboardLeftArrow: .left
                case .keyboardRightArrow: .right
                case .keyboardHome: .home
                case .keyboardEnd: .end
                case .keyboardPageUp: .pageUp
                case .keyboardPageDown: .pageDown
                default: nil
                }
                if let special { press(special); others.remove(item) }
                else if key.modifierFlags.contains(.control), let character = key.charactersIgnoringModifiers.first { control(character); others.remove(item) }
            }
            if !others.isEmpty { super.pressesBegan(others, with: event) }
        }
    }
}
