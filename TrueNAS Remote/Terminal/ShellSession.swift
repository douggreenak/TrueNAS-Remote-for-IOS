import Foundation
import Observation

/// Whose shell to open.
enum ShellTarget: Hashable {
    case server
    case virtualMachine(id: Int, name: String)
    case app(name: String, container: String)
    case container(id: Int, name: String)

    var title: String {
        switch self {
        case .server: "Shell"
        case .virtualMachine(_, let name), .app(let name, _), .container(_, let name): name
        }
    }
    var options: [String: Any] {
        switch self {
        case .server: [:]
        case .virtualMachine(let id, _): ["vm_id": id]
        case .app(let name, let container): ["app_name": name, "container_id": container]
        case .container(let id, _): ["container_id": id]
        }
    }
}

/// A shell on the server, over a connection of its own.
@Observable
final class ShellSession {
    enum Phase: Equatable { case connecting, open, ended(String?) }

    private(set) var terminal = Terminal(columns: 80, rows: 24)
    private(set) var phase = Phase.connecting
    let target: ShellTarget

    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var sender: Task<Void, Never>?
    @ObservationIgnored private var redraw: Task<Void, Never>?
    @ObservationIgnored private var resizing: Task<Void, Never>?
    @ObservationIgnored private var id: String?
    /// Ahead of `terminal` while output pours in, so that the screen is drawn 30 times a second at most.
    @ObservationIgnored private var latest = Terminal(columns: 80, rows: 24)
    @ObservationIgnored private var demo: DemoShell?

    init(target: ShellTarget) { self.target = target }

    func start() {
        stop()
        latest = Terminal(columns: latest.columns, rows: latest.rows)
        terminal = latest
        phase = .connecting
        if DemoServer.isEnabled {
            demo = DemoShell()
            phase = .open
            receive(DemoShell.greeting)
            return
        }
        reader = Task { [weak self, target] in
            do {
                let (socket, token) = try await TrueNASNetworkManager.shared.openShell()
                guard !Task.isCancelled, let self else { socket.cancel(); return }
                self.socket = socket
                let hello = try JSONSerialization.data(withJSONObject: ["token": token, "options": target.options] as [String: Any])
                try await socket.send(.string(String(decoding: hello, as: UTF8.self)))
                while !Task.isCancelled {
                    switch try await socket.receive() {
                    case .data(let data): self.receive(data)
                    case .string(let text): try self.handle(text)
                    @unknown default: break
                    }
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                // Leaving the shell closes the connection, which is no failure.
                let left = self.phase == .open && self.socket?.closeCode != .invalid
                self.finish(left ? nil : error.localizedDescription)
            }
        }
    }

    func stop() {
        reader?.cancel(); sender?.cancel(); redraw?.cancel(); resizing?.cancel()
        socket?.cancel(with: .normalClosure, reason: nil)
        reader = nil; sender = nil; redraw = nil; resizing = nil; socket = nil; id = nil; demo = nil
    }

    private func finish(_ reason: String?) {
        terminal = latest
        phase = .ended(reason)
        stop()
    }

    private func handle(_ text: String) throws {
        guard let message = try? JSONDecoder().decode(Draft.self, from: Data(text.utf8)) else { return }
        if message.text("msg") == "connected" {
            id = message.text("id")
            phase = .open
            tellSize()
        } else if message.text("msg") == "failed" {
            throw NetworkError.connectionFailed(message["error"].object?["reason"]?.string ?? "The server refused to open a shell")
        }
    }

    private func receive(_ data: Data) {
        latest.feed(data)
        let replies = latest.takeReplies()
        if !replies.isEmpty { send(replies) }
        guard redraw == nil else { return }
        redraw = Task {
            try? await Task.sleep(for: .milliseconds(33))
            guard !Task.isCancelled else { return }
            terminal = latest
            redraw = nil
        }
    }

    /// Bytes go out one after another, in the order they were typed.
    func send(_ data: Data) {
        guard phase == .open, !data.isEmpty else { return }
        if demo != nil {
            if let answer = demo?.answer(data) { receive(answer) } else { finish(nil) }
            return
        }
        let before = sender, socket = socket
        sender = Task {
            await before?.value
            // A failure also ends `receive`, which reports it.
            try? await socket?.send(.data(data))
        }
    }

    func press(_ key: TerminalKey) { send(key.bytes(application: latest.usesApplicationCursor)) }

    func paste(_ text: String) {
        let plain = text.replacing("\r\n", with: "\r").replacing("\n", with: "\r")
        // An end marker inside the text would let the rest run as if it were typed.
        send(Data((latest.marksPaste ? "\u{1B}[200~\(plain.replacing("\u{1B}", with: ""))\u{1B}[201~" : plain).utf8))
    }

    func resize(columns: Int, rows: Int) {
        guard columns != latest.columns || rows != latest.rows else { return }
        latest.resize(columns: columns, rows: rows)
        terminal = latest
        tellSize()
    }

    private func tellSize() {
        guard let id else { return }
        resizing?.cancel()
        resizing = Task { [columns = latest.columns, rows = latest.rows] in
            // The keyboard changes the height in many small steps.
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { try? await TrueNASNetworkManager.shared.send("core.resize_shell", [id, columns, rows]) }
        }
    }
}

/// Stands in for a shell in demo mode.
struct DemoShell {
    static let prompt = "\u{1B}[1;32mdemo-nas\u{1B}[0m:\u{1B}[1;34m~\u{1B}[0m# "
    static let greeting = Data("This is a demo. Try \u{1B}[1mhelp\u{1B}[0m.\r\n\(prompt)".utf8)
    private var line = ""

    /// Nil once the shell is left.
    mutating func answer(_ data: Data) -> Data? {
        var output = ""
        for character in String(decoding: data, as: UTF8.self) {
            switch character {
            case "\r":
                let command = line.trimmingCharacters(in: .whitespaces)
                line = ""
                if command == "exit" { return nil }
                output += "\r\n"
                switch command {
                case "":         break
                case "help":     output += "help  pools  exit\r\n"
                case "pools":    output += "NAME   SIZE  HEALTH\r\ntank   \u{1B}[33m40T\u{1B}[0m   \u{1B}[32mONLINE\u{1B}[0m\r\n"
                default:         output += "\(command): command not found\r\n"
                }
                output += Self.prompt
            case "\u{7F}": if !line.isEmpty { line.removeLast(); output += "\u{8} \u{8}" }
            case "\u{3}": line = ""; output += "^C\r\n" + Self.prompt
            case _ where character.asciiValue.map({ $0 < 0x20 }) == true: break
            default: line.append(character); output.append(character)
            }
        }
        return Data(output.utf8)
    }
}
