import Foundation

// MARK: - Errors
enum NetworkError: Error, LocalizedError {
    case notConfigured
    case connectionFailed(String)
    case authFailed
    case signInRefused(String)
    case codeRequired
    case untrustedCertificate(CertificateTrust.Rejection)
    case rpcError(Int, String)
    case invalid([FieldError])
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:           return "No server is set up yet. Go to Settings."
        case .connectionFailed(let m): return "Connection failed: \(m)"
        case .authFailed:              return "Sign-in failed. Check the API key, or the username and password, in Settings."
        case .signInRefused(let m):    return m
        case .codeRequired:            return "Sign-in needs a two-factor code."
        case .untrustedCertificate(let r):
            return r.changed ? "The server's certificate has changed." : "The server's certificate has not been approved."
        // -32001 only says that the call failed; the message says why.
        case .rpcError(-32001, let m): return m
        case .rpcError(let c, let m):  return "Server error \(c): \(m)"
        case .invalid(let errors):     return errors.map { "\($0.field): \($0.message)" }.joined(separator: "\n")
        case .decodingError(let m):    return "Decode error: \(m)"
        }
    }
}

/// The server's objection to one value it was sent.
nonisolated struct FieldError: Equatable, Sendable {
    /// The attribute's own name, without the method prefix the server puts on it.
    let field: String
    let message: String

    /// Reads a JSON-RPC error object. Validation failures carry
    /// `data.extra` as `[attribute, message, errno]` rows.
    static func list(from error: [String: Any]) -> [FieldError] {
        guard error["code"] as? Int == -32602,
              let data = error["data"] as? [String: Any],
              let rows = data["extra"] as? [[Any]] else { return [] }
        return rows.compactMap { row in
            guard row.count >= 2, let attribute = row[0] as? String, let message = row[1] as? String
            else { return nil }
            return FieldError(field: attribute.split(separator: ".").last.map(String.init) ?? attribute,
                              message: message)
        }
    }
}

// MARK: - Core Manager
///
/// JSON-RPC 2.0 over WSS (encrypted WebSocket) — connects to `wss://<host>/api/current`.
/// Plain `ws://` (HTTP) is rejected by TrueNAS as insecure — all connections are upgraded.
/// One persistent connection is maintained and reused across all calls.
/// Authentication is performed once per connection; see `SignIn`.
///
actor TrueNASNetworkManager {
    static let shared = TrueNASNetworkManager()

    private var hostURL = ""
    private var credentials = Credentials.apiKey("")

    private struct Account: Hashable { let host: String; let credentials: Credentials }
    /// Reconnect tokens, kept only in memory. They save asking for a code again
    /// after a short break or when switching between servers.
    private var tokens: [Account: String] = [:]
    /// Why the server turned these credentials away, until they change or the user retries.
    private var refusal: NetworkError?

    private var ws:           URLSessionWebSocketTask?
    private var pending:      [String: CheckedContinuation<Data, Error>] = [:]
    private var authenticated = false
    private var connecting:   Task<Void, Error>?

    private let certificates: CertificateDelegate
    private let session: URLSession
    /// For files and shells, which may take longer than any answer should.
    private let longSession: URLSession

    init() {
        let certificates = CertificateDelegate()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest  = 30
        cfg.timeoutIntervalForResource = 300
        self.certificates = certificates
        session = URLSession(configuration: cfg, delegate: certificates, delegateQueue: nil)
        let long = URLSessionConfiguration.default
        long.timeoutIntervalForResource = 24 * 3600
        longSession = URLSession(configuration: long, delegate: certificates, delegateQueue: nil)
    }

    // MARK: - Configuration

    /// Updates credentials and drops the active connection so the next call reconnects.
    /// Declared `nonisolated` so callers do not need `await`.
    nonisolated func configure(host: String, credentials: Credentials) {
        Task { await self._apply(host: host, credentials: credentials) }
    }

    private func _apply(host: String, credentials: Credentials) async {
        hostURL = Self.clean(host)
        self.credentials = Self.clean(credentials)
        refusal = nil
        connecting = nil
        _drop(reason: "credentials changed")
        await ConnectionMonitor.shared.answerCode(nil)
    }

    private nonisolated static func clean(_ host: String) -> String {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        while h.hasSuffix("/") { h.removeLast() }
        return h
    }

    /// Strips what pasting adds. A password is left alone: spaces may be part of it.
    private nonisolated static func clean(_ credentials: Credentials) -> Credentials {
        switch credentials {
        case .apiKey(let key):
            return .apiKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
        case .password(let username, let password):
            return .password(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        }
    }

    // MARK: - Public API

    func testConnection() async throws {
        try await _ensureConnected()
    }

    /// Applies credentials and connects in one atomic actor operation.
    /// Using this instead of separate `configure()` + `testConnection()` calls
    /// eliminates the race where `_apply` (fire-and-forget Task) might not have
    /// completed before `_ensureConnected` runs with stale credentials.
    func configureAndTest(host: String, credentials: Credentials) async throws {
        guard !Self.clean(host).isEmpty, Self.clean(credentials).isComplete else { throw NetworkError.notConfigured }
        await _apply(host: host, credentials: credentials)
        // The point is to try the password itself, not a token from last time.
        tokens[Account(host: hostURL, credentials: self.credentials)] = nil
        if DemoServer.isEnabled {
            try await _connect()
        } else {
            try await _ensureConnected()
        }
    }

    /// Pre-warms the WebSocket connection in the background.
    /// Call on app launch (when credentials exist) so the first data fetch
    /// doesn't pay the full connection + TLS + auth cost.
    nonisolated func preconnect() {
        Task { try? await self._ensureConnected() }
    }

    /// Checks that the connection still works, and replaces it if it does not. A
    /// socket left over from before the app was suspended looks open but is dead.
    func verifyConnection() async {
        if DemoServer.isEnabled {
            _ = try? await call(method: "core.ping")
            return
        }
        if ws != nil && authenticated {
            do {
                _ = try await _send(method: "core.ping", params: nil, timeout: 5)
                await _report(nil)
                return
            } catch {
                _drop(reason: "connection went stale")
            }
        }
        refusal = nil
        try? await _ensureConnected()
    }

    /// Reads can safely be sent again. Anything else might already have happened.
    nonisolated static func isSafeToRepeat(_ method: String) -> Bool {
        [".query", ".config", ".info", ".list", ".get_data", ".details", ".temperatures",
         ".get_jobs", ".ping"].contains { method.hasSuffix($0) }
    }

    private func _report(_ reason: String?) async {
        await ConnectionMonitor.shared.report(reason)
    }

    /// Raw JSON-RPC call. `params` is a pre-serialised JSON array (e.g. `Data("[42]")`).
    /// Pass `nil` for methods that take no parameters — an empty array `[]` is sent.
    ///
    /// A per-call timeout (`callTimeout`) is enforced independently of the URLSession
    /// timeout. Any call that receives no server response within that window is failed
    /// with a `.connectionFailed("Timed out: …")` error so a single slow or missing
    /// response can never block the app indefinitely. Reads that lose the connection
    /// are sent once more on a new one.
    @discardableResult
    func call(method: String, params: Data? = nil) async throws -> Data {
        if DemoServer.isEnabled {
            do {
                let data = try DemoServer.respond(method: method, params: params)
                await _report(nil)
                return data
            } catch NetworkError.connectionFailed(let reason) {
                await _report(reason)
                throw NetworkError.connectionFailed(reason)
            }
        }
        try await _ensureConnected()
        do {
            return try await _send(method: method, params: params, timeout: Self.callTimeout)
        } catch NetworkError.connectionFailed where Self.isSafeToRepeat(method) && ws == nil {
            try await _ensureConnected()
            return try await _send(method: method, params: params, timeout: Self.callTimeout)
        }
    }

    /// `socket` insists on one connection, for messages that make no sense on another.
    private func _send(method: String, params: Data?, timeout: Double,
                       on socket: URLSessionWebSocketTask? = nil) async throws -> Data {
        let id = UUID().uuidString
        // Build the JSON-RPC frame directly from the pre-serialised params Data.
        // This avoids a double-serialisation roundtrip (Data→Any→Data) and keeps
        // the actor free during each outgoing message assembly.
        // `id` is a UUID (hex + dashes only) and `method` is a dotted identifier —
        // neither requires JSON escaping, so direct string interpolation is safe.
        let paramsStr = params.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let msgStr = "{\"jsonrpc\":\"2.0\",\"id\":\"\(id)\",\"method\":\"\(method)\",\"params\":\(paramsStr)}"
        guard let ws, socket == nil || socket === ws else {
            throw NetworkError.connectionFailed("Not connected")
        }

        return try await withCheckedThrowingContinuation { cont in
            pending[id] = cont
            // Per-request timeout — resumes the continuation with an error if the
            // server never responds. _fail() is a no-op when the response already
            // arrived (continuation was removed from `pending` by _receiveLoop).
            Task {
                do { try await Task.sleep(for: .seconds(timeout)) }
                catch { return }   // Task was cancelled — skip the timeout
                self._fail(id: id, err: .connectionFailed("Timed out: \(method)"))
            }
            ws.send(.string(msgStr)) { error in
                guard let error else { return }
                Task { await self._fail(id: id, err: .connectionFailed(error.localizedDescription)) }
            }
        }
    }

    /// Per-request timeout in seconds. Large snapshot and reporting queries can take
    /// a while; dead connections are caught sooner by `verifyConnection`.
    private static let callTimeout: Double = 60

    /// Typed JSON-RPC call — decodes the `result` field directly to `T`.
    /// Marked `nonisolated` so the JSONDecoder work runs on the cooperative thread
    /// pool after the actor returns the raw `Data`, keeping the actor free.
    nonisolated func call<T: Decodable>(method: String, params: Data? = nil, as type: T.Type = T.self) async throws -> T {
        let data = try await call(method: method, params: params)
        // Inline decoder avoids the @MainActor-isolated JSONDecoder.truenas static.
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy  = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .secondsSince1970
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(error.localizedDescription)
        }
    }

    // MARK: - Connection lifecycle

    private func _ensureConnected() async throws {
        if DemoServer.isEnabled { return }   // never touch the network in demo mode
        guard !hostURL.isEmpty, credentials.isComplete else { throw NetworkError.notConfigured }
        if ws != nil && authenticated { return }

        // Serialise concurrent first-call connection attempts
        if let existing = connecting {
            try await existing.value
            return
        }

        if let refusal { throw refusal }

        let task = Task<Void, Error> { try await self._connect() }
        connecting = task
        // New credentials abandon this attempt; its result then says nothing about them.
        defer { if connecting == task { connecting = nil } }
        do {
            try await task.value
            if connecting == task { await _report(nil) }
        } catch {
            if connecting == task {
                refusal = Self.refusal(from: error)
                await _report(error.localizedDescription)
            }
            throw error
        }
    }

    /// Errors that trying again by itself cannot fix. Repeating a wrong password on
    /// every refresh could lock the account, and a cancelled code would be asked for again.
    nonisolated static func refusal(from error: any Error) -> NetworkError? {
        switch error as? NetworkError {
        case .authFailed?, .signInRefused?, .codeRequired?: return error as? NetworkError
        default: return nil
        }
    }

    /// Opens a connection and signs in, asking for a two-factor code if the server wants one.
    private func _connect() async throws {
        let account = Account(host: hostURL, credentials: credentials)
        var code: String?
        while true {
            // A token works once, so it is spent by trying it.
            let token = code == nil ? tokens.removeValue(forKey: account) : nil
            switch try await _signIn(account, token: token, code: code) {
            case .signedIn(let token):
                tokens[account] = token
                return
            case .needsCode(let username):
                // The user may leave the app to fetch the code, which would break an open
                // connection. So close it, and start over once there is a code to send.
                _drop(reason: "waiting for a two-factor code")
                code = await ConnectionMonitor.shared.askForCode(username: username, rejected: code != nil)
                guard account == Account(host: hostURL, credentials: credentials) else {
                    throw NetworkError.connectionFailed("credentials changed")
                }
                if code == nil { throw NetworkError.codeRequired }
            }
        }
    }

    private func _signIn(_ account: Account, token: String?, code: String?) async throws -> SignIn.Outcome {
        if DemoServer.isEnabled {
            return try await SignIn.run(account.credentials, token: token, code: code) {
                try DemoServer.respond(method: $0, params: $1)
            }
        }
        let task = try _open(account.host)
        do {
            let outcome = try await SignIn.run(account.credentials, token: token, code: code) { method, params in
                try await self._send(method: method, params: params, timeout: 15, on: task)
            }
            guard ws === task else { throw NetworkError.connectionFailed("The connection was lost") }
            if case .signedIn = outcome {
                authenticated = true
                await ServerEvents.shared.connected()
                Task { await self._subscribe(on: task) }
            }
            return outcome
        } catch {
            // Clean up so the next call reconnects fresh.
            if ws === task { _drop(reason: "auth failed: \(error.localizedDescription)") }
            // A refused certificate surfaces as a generic "cancelled"; say why.
            if let rejection = certificates.takeRejection() {
                await ConnectionMonitor.shared.askToTrust(rejection)
                throw NetworkError.untrustedCertificate(rejection)
            }
            throw error
        }
    }

    /// The server's name or address, with its port if it has one.
    var serverAddress: String {
        for prefix in ["wss://", "ws://", "https://", "http://"] where hostURL.lowercased().hasPrefix(prefix) { return String(hostURL.dropFirst(prefix.count)) }
        return hostURL
    }

    /// The file a method writes. The server hands these out over HTTPS, at an address it gives once.
    func download(_ method: String, _ arguments: [Any], filename: String) async throws -> Data {
        let params = try JSONSerialization.data(withJSONObject: [method, arguments, filename] as [Any])
        let answer = try await call(method: "core.download", params: params, as: [JSONValue].self)
        if DemoServer.isEnabled { return Data("Demo log of \(filename)\n".utf8) }
        guard let path = answer.last?.string, path.hasPrefix("/"), let url = URL(string: "https://\(serverAddress)\(path)") else {
            throw NetworkError.connectionFailed("The server gave no address for the file")
        }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NetworkError.connectionFailed("The server did not send the file") }
        return data
    }

    /// Like `download`, for files too large to hold in memory. The caller owns the file.
    func downloadFile(_ method: String, _ arguments: [Any], filename: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: filename)
        let params = try JSONSerialization.data(withJSONObject: [method, arguments, filename] as [Any])
        let answer = try await call(method: "core.download", params: params, as: [JSONValue].self)
        if DemoServer.isEnabled { try Data("Demo file \(filename)\n".utf8).write(to: target); return target }
        guard let path = answer.last?.string, path.hasPrefix("/"), let url = URL(string: "https://\(serverAddress)\(path)") else {
            throw NetworkError.connectionFailed("The server gave no address for the file")
        }
        // The first byte comes only once the server has made the file.
        let (file, response) = try await longSession.download(for: URLRequest(url: url, timeoutInterval: 900))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NetworkError.connectionFailed("The server did not send the file") }
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    /// Opens one upload or shell within a minute, from this address only. Servers in high-security mode refuse reusable tokens.
    static let tokenParameters = Data("[60, {}, true, true]".utf8)
    private func oneTimeToken() async throws -> String {
        try await call(method: "auth.generate_token", params: Self.tokenParameters, as: String.self)
    }

    /// Hands a file to a method that reads one. Returns the number of the job.
    func upload(_ method: String, _ arguments: [Any] = [], file: Data, filename: String) async throws -> Int {
        let description = try JSONSerialization.data(withJSONObject: ["method": method, "params": arguments] as [String: Any])
        if DemoServer.isEnabled { return try await call(method: method, params: Data("[]".utf8), as: Int.self) }
        let token = try await oneTimeToken()
        guard let url = URL(string: "https://\(serverAddress)/_upload") else { throw NetworkError.notConfigured }
        let boundary = UUID().uuidString
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: request, from: Self.multipart(description, file: file, filename: filename, boundary: boundary))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw NetworkError.connectionFailed(String(data: data.prefix(300), encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 } ?? "The server did not take the file")
        }
        struct Answer: Decodable { let job_id: Int }
        return try JSONDecoder().decode(Answer.self, from: data).job_id
    }

    /// Like `upload`, for a file too large to hold in memory.
    func uploadFile(_ method: String, _ arguments: [Any], file: URL) async throws -> Int {
        if DemoServer.isEnabled { return try await call(method: method, params: Data("[]".utf8), as: Int.self) }
        let description = try JSONSerialization.data(withJSONObject: ["method": method, "params": arguments] as [String: Any])
        let boundary = UUID().uuidString
        let body = try await Self.multipartFile(description, file: file, boundary: boundary)
        defer { try? FileManager.default.removeItem(at: body) }
        // Asked for last, as it soon expires.
        let token = try await oneTimeToken()
        guard let url = URL(string: "https://\(serverAddress)/_upload") else { throw NetworkError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 900)
        request.httpMethod = "POST"
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await longSession.upload(for: request, fromFile: body)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw NetworkError.connectionFailed(String(data: data.prefix(300), encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 } ?? "The server did not take the file")
        }
        struct Answer: Decodable { let job_id: Int }
        return try JSONDecoder().decode(Answer.self, from: data).job_id
    }

    /// Writes what `multipart` makes to a file, a piece at a time.
    @concurrent nonisolated static func multipartFile(_ description: Data, file: URL, boundary: String) async throws -> URL {
        // The parts around the file, which goes where the empty one is.
        let frame = multipart(description, file: Data(), filename: file.lastPathComponent, boundary: boundary)
        let end = Data("\r\n--\(boundary)--\r\n".utf8)
        let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        guard FileManager.default.createFile(atPath: target.path, contents: frame.dropLast(end.count), attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let input = try FileHandle(forReadingFrom: file), output = try FileHandle(forWritingTo: target)
            defer { try? input.close(); try? output.close() }
            try output.seekToEnd()
            while let piece = try input.read(upToCount: 1 << 20), !piece.isEmpty { try output.write(contentsOf: piece) }
            try output.write(contentsOf: end)
        } catch { try? FileManager.default.removeItem(at: target); throw error }
        return target
    }

    /// A connection for a shell, and the token that opens it.
    func openShell() async throws -> (URLSessionWebSocketTask, String) {
        let token = try await oneTimeToken()
        guard let url = URL(string: "wss://\(serverAddress)/websocket/shell") else { throw NetworkError.notConfigured }
        let task = longSession.webSocketTask(with: url)
        task.resume()
        return (task, token)
    }

    /// The server wants the description first and the file second.
    nonisolated static func multipart(_ description: Data, file: Data, filename: String, boundary: String) -> Data {
        let safeName = filename.filter { $0 != "\"" && !$0.isNewline }
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"data\"\r\n\r\n".utf8)
        body += description
        body += Data("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body += file
        body += Data("\r\n--\(boundary)--\r\n".utf8)
        return body
    }

    private func _open(_ host: String) throws -> URLSessionWebSocketTask {
        // Always use WSS — TrueNAS revokes API keys used over plain (unencrypted) ws://.
        // Strip any existing scheme and re-prefix with wss://.
        var stripped = host
        for prefix in ["wss://", "ws://", "https://", "http://"] {
            if stripped.lowercased().hasPrefix(prefix) {
                stripped = String(stripped.dropFirst(prefix.count))
                break
            }
        }
        let base = "wss://" + stripped
        guard let url = URL(string: base + "/api/current") else {
            throw NetworkError.connectionFailed("Invalid server URL: \(base)/api/current")
        }

        let task = session.webSocketTask(with: url)
        ws = task
        task.resume()

        // Start background receive loop (unstructured — runs independently)
        Task { await self._receiveLoop(task: task) }

        return task
    }

    /// Subscriptions belong to a connection, so each new one asks again.
    private func _subscribe(on task: URLSessionWebSocketTask) async {
        for name in ServerEvents.collections where ws === task {
            guard let params = try? JSONSerialization.data(withJSONObject: [name]) else { continue }
            // An account may not be allowed every collection; the others still work.
            _ = try? await _send(method: "core.subscribe", params: params, timeout: Self.callTimeout)
        }
    }

    // MARK: - Receive loop

    /// Parsed result from a single WebSocket message — Sendable so it can cross
    /// the actor boundary after being produced by the off-actor parsing task.
    struct ParsedMessage: Sendable {
        enum Outcome: Sendable {
            case rpcError(Int, String)
            case result(Data)
            case parseFailure          // malformed message — drop silently
            case event(Data)           // a notification, not a reply
            case invalid([FieldError])
        }
        let id: String
        let outcome: Outcome
    }

    /// Heavy JSON work runs on the cooperative thread pool (off-actor) via Task.detached.
    /// Calling with `nonisolated static` keeps it off @MainActor as well.
    nonisolated static func _parseMessage(
        _ message: URLSessionWebSocketTask.Message
    ) -> ParsedMessage {
        var rawStr: String?
        switch message {
        case .string(let s): rawStr = s
        case .data(let d):   rawStr = String(data: d, encoding: .utf8)
        @unknown default:    break
        }
        guard let s = rawStr,
              let d = s.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        else { return ParsedMessage(id: "", outcome: .parseFailure) }

        if json["method"] as? String == "collection_update", let params = json["params"],
           JSONSerialization.isValidJSONObject(params),
           let body = try? JSONSerialization.data(withJSONObject: params) {
            return ParsedMessage(id: "", outcome: .event(body))
        }

        let msgId = json["id"] as? String ?? ""

        // Error response
        if let err = json["error"] as? [String: Any] {
            let code = err["code"]    as? Int    ?? -32000
            // "message" is generic ("Method call error"); data.reason says what went wrong.
            let msg  = (err["data"] as? [String: Any])?["reason"] as? String
                    ?? err["message"] as? String ?? "RPC error"
            let fields = FieldError.list(from: err)
            if !fields.isEmpty { return ParsedMessage(id: msgId, outcome: .invalid(fields)) }
            return ParsedMessage(id: msgId, outcome: .rpcError(code, msg))
        }

        // Result response. Fragments cover plain strings, numbers and booleans.
        if let result = json["result"],
           let body = try? JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed) {
            return ParsedMessage(id: msgId, outcome: .result(body))
        }

        return ParsedMessage(id: msgId, outcome: .result(Data("null".utf8)))
    }

    private func _receiveLoop(task: URLSessionWebSocketTask) async {
        while true {
            do {
                let message = try await task.receive()
                // If this socket was replaced while we were awaiting, exit silently.
                guard task === ws else { return }

                // Off-load the heavy JSONSerialization work to the cooperative thread pool
                // so the actor is not held during large response parsing (e.g. reporting
                // data that can be 100 KB+). Task.detached guarantees no actor inheritance.
                // The actor is free during this await for other calls/dispatches.
                let parsed = await Task.detached {
                    TrueNASNetworkManager._parseMessage(message)
                }.value

                // Dispatch is fast (dict lookup + resume) — fine to do on the actor.
                if case .parseFailure = parsed.outcome { continue }   // malformed — skip
                if case .event(let body) = parsed.outcome {
                    await ServerEvents.shared.receive(body)
                    continue
                }
                guard let cont = pending.removeValue(forKey: parsed.id) else { continue }
                switch parsed.outcome {
                case .rpcError(let c, let m): cont.resume(throwing: NetworkError.rpcError(c, m))
                case .result(let data):       cont.resume(returning: data)
                case .invalid(let fields):    cont.resume(throwing: NetworkError.invalid(fields))
                case .parseFailure, .event:   break   // unreachable — handled above
                }

            } catch {
                // Only call _drop if this is still the active socket.
                // A stale loop (replaced by a reconnect) must exit silently.
                if task === ws {
                    _drop(reason: error.localizedDescription)
                    await _report(error.localizedDescription)
                    // Events only arrive on an open connection, so try to get one back.
                    Task {
                        try? await Task.sleep(for: .seconds(5))
                        try? await self._ensureConnected()
                    }
                }
                return
            }
        }
    }

    // MARK: - Helpers

    private func _drop(reason: String) {
        ws?.cancel(with: .normalClosure, reason: nil)
        ws = nil
        authenticated = false
        let err = NetworkError.connectionFailed(reason)
        let p = pending
        pending = [:]
        p.values.forEach { $0.resume(throwing: err) }
    }

    private func _fail(id: String, err: NetworkError) {
        pending.removeValue(forKey: id)?.resume(throwing: err)
    }
}

// MARK: - JSONDecoder with snake_case + date strategy
extension JSONDecoder {
    static let truenas: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy  = .convertFromSnakeCase
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}
