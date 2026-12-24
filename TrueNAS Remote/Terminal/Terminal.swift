import Foundation

/// The screen of a terminal: takes the bytes a program writes and keeps what they draw.
/// Understands the parts of xterm that shells, editors and tools such as htop use.
nonisolated struct Terminal: Sendable {
    /// One of the 256 terminal colors, or a color of its own as 0xRRGGBB.
    enum Shade: Hashable, Sendable { case index(UInt8), rgb(UInt32) }

    struct Style: Hashable, Sendable {
        var foreground: Shade?
        var background: Shade?
        var isBold = false, isDim = false, isItalic = false, isUnderlined = false, isInverse = false
    }
    struct Cell: Hashable, Sendable {
        var character: Character = " "
        var style = Style()
    }
    typealias Line = [Cell]

    private(set) var columns: Int
    private(set) var rows: Int
    private(set) var screen: [Line]
    /// Lines that left the top, oldest first.
    private(set) var history: [Line] = []
    private(set) var cursor = (row: 0, column: 0)
    private(set) var showsCursor = true
    /// Programs ask for a different form of the arrow keys and for marked pastes.
    private(set) var usesApplicationCursor = false
    private(set) var marksPaste = false
    /// What must be sent back, such as the position a program asked for.
    private var replies = Data()

    static let historyLimit = 2000

    private var style = Style()
    private var top = 0
    private var bottom: Int
    private var wrapsNext = false
    private var wraps = true
    private var saved = (row: 0, column: 0, style: Style())
    /// The normal screen while a full-screen program uses the other one.
    private var hidden: (screen: [Line], cursor: (row: Int, column: Int))?
    private var drawsLines = false

    private enum State { case ground, escape, charset(isFirst: Bool), control, text, textEscape }
    private var state = State.ground
    private var parameters = ""
    /// The start of a character whose other bytes have not arrived.
    private var partial: [UInt8] = []

    init(columns: Int, rows: Int) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        bottom = self.rows - 1
        screen = Array(repeating: Array(repeating: Cell(), count: self.columns), count: self.rows)
    }

    mutating func takeReplies() -> Data { defer { replies = Data() }; return replies }

    mutating func resize(columns newColumns: Int, rows newRows: Int) {
        let newColumns = max(1, newColumns), newRows = max(1, newRows)
        guard newColumns != columns || newRows != rows else { return }
        func fit(_ lines: [Line]) -> [Line] { lines.map { Array($0.prefix(newColumns)) + Array(repeating: Cell(), count: max(0, newColumns - $0.count)) } }
        screen = fit(screen)
        // A lower screen keeps the lines around the cursor.
        while screen.count > newRows {
            if cursor.row < screen.count - 1 { screen.removeLast() } else {
                let line = screen.removeFirst()
                if hidden == nil { remember(line) }
                cursor.row -= 1
            }
        }
        while screen.count < newRows { screen.append(Array(repeating: Cell(), count: newColumns)) }
        if let old = hidden {
            var lines = fit(Array(old.screen.suffix(newRows)))
            while lines.count < newRows { lines.append(Array(repeating: Cell(), count: newColumns)) }
            hidden = (lines, (min(old.cursor.row, newRows - 1), min(old.cursor.column, newColumns - 1)))
        }
        columns = newColumns
        rows = newRows
        top = 0
        bottom = rows - 1
        cursor = (min(max(cursor.row, 0), rows - 1), min(cursor.column, columns - 1))
        wrapsNext = false
    }

    /// Everything on it as plain text.
    var text: String {
        (history + screen).map { line in
            var text = String(line.map(\.character))
            while text.last == " " { text.removeLast() }
            return text
        }.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    // MARK: - Input

    mutating func feed(_ data: Data) { for byte in data { feed(byte) } }

    private mutating func feed(_ byte: UInt8) {
        switch state {
        case .ground:
            if byte >= 0x80 || !partial.isEmpty { feedText(byte) } else if byte < 0x20 || byte == 0x7F { control(byte) } else { put(Character(UnicodeScalar(byte))) }
        case .escape: escape(byte)
        case .charset(let isFirst):
            if isFirst { drawsLines = byte == UInt8(ascii: "0") }
            state = .ground
        case .control:
            switch byte {
            case 0x40...0x7E: state = .ground; command(Character(UnicodeScalar(byte)))
            case 0x1B: state = .escape
            case 0x20...0x3F: if parameters.count < 256 { parameters.append(Character(UnicodeScalar(byte))) }
            default: control(byte)
            }
        case .text:
            // A window title or the like, which is not shown.
            if byte == 0x07 { state = .ground } else if byte == 0x1B { state = .textEscape }
        case .textEscape: state = byte == UInt8(ascii: "\\") ? .ground : .text
        }
    }

    private mutating func feedText(_ byte: UInt8) {
        if !partial.isEmpty, byte & 0xC0 != 0x80 {
            partial = []
            put("\u{FFFD}")
            feed(byte)
            return
        }
        partial.append(byte)
        let length = switch partial[0] { case 0xC2...0xDF: 2; case 0xE0...0xEF: 3; case 0xF0...0xF4: 4; default: 1 }
        guard partial.count >= length else { return }
        let text = String(decoding: partial, as: UTF8.self)
        partial = []
        for character in text { put(character) }
    }

    private mutating func control(_ byte: UInt8) {
        switch byte {
        case 0x08: cursor.column = max(0, cursor.column - 1); wrapsNext = false
        case 0x09: cursor.column = min(columns - 1, (cursor.column / 8 + 1) * 8); wrapsNext = false
        case 0x0A, 0x0B, 0x0C: lineFeed()
        case 0x0D: cursor.column = 0; wrapsNext = false
        case 0x1B: state = .escape
        default: break
        }
    }

    private mutating func escape(_ byte: UInt8) {
        state = .ground
        switch byte {
        case UInt8(ascii: "["): parameters = ""; state = .control
        case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"), UInt8(ascii: "^"): state = .text
        case UInt8(ascii: "("): state = .charset(isFirst: true)
        case UInt8(ascii: ")"), UInt8(ascii: "*"), UInt8(ascii: "+"), UInt8(ascii: "#"), UInt8(ascii: "%"): state = .charset(isFirst: false)
        case UInt8(ascii: "7"): save()
        case UInt8(ascii: "8"): restore()
        case UInt8(ascii: "D"): lineFeed()
        case UInt8(ascii: "E"): cursor.column = 0; lineFeed()
        case UInt8(ascii: "M"): if cursor.row == top { scrollDown(1) } else { cursor.row = max(0, cursor.row - 1) }
        case UInt8(ascii: "c"): let old = history; self = Terminal(columns: columns, rows: rows); history = old
        default: break
        }
    }

    // MARK: - Drawing

    private static let lineDrawing: [Character: Character] = [
        "j": "┘", "k": "┐", "l": "┌", "m": "└", "n": "┼", "q": "─", "t": "├", "u": "┤", "v": "┴", "w": "┬", "x": "│", "a": "▒", "`": "◆", "f": "°", "g": "±", "~": "·",
        "y": "≤", "z": "≥", "0": "█"]

    private mutating func put(_ character: Character) {
        let scalars = character.unicodeScalars
        if let first = scalars.first, [.nonspacingMark, .enclosingMark, .format].contains(first.properties.generalCategory) {
            // Belongs to the character before it.
            let column = wrapsNext ? cursor.column : cursor.column - 1
            if column >= 0, let joined = Optional(String(screen[cursor.row][column].character) + String(character)), joined.count == 1 { screen[cursor.row][column].character = Character(joined) }
            return
        }
        if wrapsNext { cursor.column = 0; lineFeed() }
        screen[cursor.row][cursor.column] = Cell(character: drawsLines ? Self.lineDrawing[character] ?? character : character, style: style)
        if cursor.column < columns - 1 { cursor.column += 1 } else { wrapsNext = wraps }
    }

    /// Erased cells keep the background color.
    private var blank: Cell { Cell(style: Style(background: style.background)) }
    private var blankLine: Line { Array(repeating: blank, count: columns) }

    private mutating func remember(_ line: Line) {
        history.append(line)
        // Trims many at once, as removing from the front moves all the rest.
        if history.count > Self.historyLimit + 200 { history.removeFirst(history.count - Self.historyLimit) }
    }

    private mutating func lineFeed() {
        wrapsNext = false
        if cursor.row == bottom { scrollUp(1) } else if cursor.row < rows - 1 { cursor.row += 1 }
    }
    private mutating func scrollUp(_ count: Int) {
        for _ in 0..<min(count, bottom - top + 1) {
            let line = screen.remove(at: top)
            if top == 0, hidden == nil { remember(line) }
            screen.insert(blankLine, at: bottom)
        }
    }
    private mutating func scrollDown(_ count: Int) {
        for _ in 0..<min(count, bottom - top + 1) { screen.remove(at: bottom); screen.insert(blankLine, at: top) }
    }

    private mutating func save() { saved = (cursor.row, cursor.column, style) }
    private mutating func restore() {
        cursor = (min(saved.row, rows - 1), min(saved.column, columns - 1))
        style = saved.style
        wrapsNext = false
    }
    private mutating func move(row: Int, column: Int) {
        cursor = (min(max(row, 0), rows - 1), min(max(column, 0), columns - 1))
        wrapsNext = false
    }
    private mutating func erase(row: Int, _ range: Range<Int>) { for column in range.clamped(to: 0..<columns) { screen[row][column] = blank } }

    // MARK: - Commands

    private mutating func command(_ name: Character) {
        let isPrivate = parameters.first == "?"
        if let first = parameters.first, "<=>".contains(first) { return }
        let numbers = parameters.drop { $0 == "?" }.split(separator: ";", omittingEmptySubsequences: false).map { min(Int($0.prefix { $0 != ":" }) ?? 0, 100_000) }
        func number(_ index: Int, or other: Int = 1) -> Int { index < numbers.count && numbers[index] > 0 ? numbers[index] : other }
        let row = cursor.row, column = cursor.column

        switch name {
        case "A": move(row: max(row - number(0), row >= top ? top : 0), column: column)
        case "B", "e": move(row: min(row + number(0), row <= bottom ? bottom : rows - 1), column: column)
        case "C", "a": move(row: row, column: column + number(0))
        case "D": move(row: row, column: column - number(0))
        case "E": move(row: row + number(0), column: 0)
        case "F": move(row: row - number(0), column: 0)
        case "G", "`": move(row: row, column: number(0) - 1)
        case "H", "f": move(row: number(0) - 1, column: number(1) - 1)
        case "d": move(row: number(0) - 1, column: column)
        case "J":
            switch numbers.first ?? 0 {
            case 0: erase(row: row, column..<columns); for other in (row + 1)..<max(rows, row + 1) { screen[other] = blankLine }
            case 1: for other in 0..<row { screen[other] = blankLine }; erase(row: row, 0..<column + 1)
            case 2: for other in 0..<rows { screen[other] = blankLine }
            default: history = []
            }
        case "K":
            switch numbers.first ?? 0 {
            case 0: erase(row: row, column..<columns)
            case 1: erase(row: row, 0..<column + 1)
            default: erase(row: row, 0..<columns)
            }
        case "L" where (top...bottom).contains(row): for _ in 0..<min(number(0), bottom - row + 1) { screen.remove(at: bottom); screen.insert(blankLine, at: row) }
        case "M" where (top...bottom).contains(row): for _ in 0..<min(number(0), bottom - row + 1) { screen.remove(at: row); screen.insert(blankLine, at: bottom) }
        case "P": for _ in 0..<min(number(0), columns - column) { screen[row].remove(at: column); screen[row].append(blank) }
        case "@": for _ in 0..<min(number(0), columns - column) { screen[row].removeLast(); screen[row].insert(blank, at: column) }
        case "X": erase(row: row, column..<column + number(0))
        case "S": scrollUp(number(0))
        case "T": scrollDown(number(0))
        case "r" where !isPrivate:
            let first = number(0) - 1, last = min(number(1, or: rows), rows) - 1
            if first < last { top = first; bottom = last; move(row: 0, column: 0) }
        case "s": save()
        case "u": restore()
        case "m": setStyle(numbers.isEmpty ? [0] : numbers)
        case "n": if numbers.first == 6 { replies += Data("\u{1B}[\(row + 1);\(column + 1)R".utf8) } else if numbers.first == 5 { replies += Data("\u{1B}[0n".utf8) }
        case "c": replies += Data("\u{1B}[?1;2c".utf8)
        case "h" where isPrivate: numbers.forEach { setMode($0, true) }
        case "l" where isPrivate: numbers.forEach { setMode($0, false) }
        default: break
        }
    }

    private mutating func setMode(_ mode: Int, _ isOn: Bool) {
        switch mode {
        case 1: usesApplicationCursor = isOn
        case 7: wraps = isOn
        case 25: showsCursor = isOn
        case 2004: marksPaste = isOn
        case 47, 1047, 1049:
            if isOn, hidden == nil {
                hidden = (screen, cursor)
                screen = Array(repeating: Array(repeating: Cell(), count: columns), count: rows)
            } else if !isOn, let old = hidden {
                screen = old.screen
                cursor = old.cursor
                hidden = nil
                style = Style()
            }
            top = 0
            bottom = rows - 1
            wrapsNext = false
        default: break
        }
    }

    private mutating func setStyle(_ numbers: [Int]) {
        var i = 0
        func shade() -> Shade? {
            defer { i += numbers.dropFirst(i + 1).first == 5 ? 2 : 4 }
            let rest = numbers.dropFirst(i + 1)
            if rest.first == 5, rest.count >= 2 { return .index(UInt8(clamping: rest[rest.startIndex + 1])) }
            guard rest.first == 2, rest.count >= 4 else { return nil }
            return .rgb(rest.dropFirst().prefix(3).reduce(0) { $0 << 8 | UInt32(UInt8(clamping: $1)) })
        }
        while i < numbers.count {
            switch numbers[i] {
            case 0: style = Style()
            case 1: style.isBold = true
            case 2: style.isDim = true
            case 3: style.isItalic = true
            case 4: style.isUnderlined = true
            case 7: style.isInverse = true
            case 22: style.isBold = false; style.isDim = false
            case 23: style.isItalic = false
            case 24: style.isUnderlined = false
            case 27: style.isInverse = false
            case 30...37: style.foreground = .index(UInt8(numbers[i] - 30))
            case 38: style.foreground = shade()
            case 39: style.foreground = nil
            case 40...47: style.background = .index(UInt8(numbers[i] - 40))
            case 48: style.background = shade()
            case 49: style.background = nil
            case 90...97: style.foreground = .index(UInt8(numbers[i] - 90 + 8))
            case 100...107: style.background = .index(UInt8(numbers[i] - 100 + 8))
            default: break
            }
            i += 1
        }
    }
}

/// A key that is not a character, and what a terminal sends for it.
nonisolated enum TerminalKey: CaseIterable {
    case escape, tab, up, down, left, right, home, end, pageUp, pageDown

    func bytes(application: Bool) -> Data {
        let lead = application ? "\u{1B}O" : "\u{1B}["
        let text = switch self {
        case .escape:   "\u{1B}"
        case .tab:      "\t"
        case .up:       lead + "A"
        case .down:     lead + "B"
        case .right:    lead + "C"
        case .left:     lead + "D"
        case .home:     lead + "H"
        case .end:      lead + "F"
        case .pageUp:   "\u{1B}[5~"
        case .pageDown: "\u{1B}[6~"
        }
        return Data(text.utf8)
    }

    /// What Control with a character sends: C becomes 3.
    static func control(_ character: Character) -> Data? {
        guard let value = character.uppercased().first?.asciiValue else { return nil }
        if value == UInt8(ascii: " ") { return Data([0]) }
        return (0x40...0x5F).contains(value) ? Data([value & 0x1F]) : nil
    }
}
