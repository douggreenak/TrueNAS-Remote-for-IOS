import Foundation

/// How the app proves who it is to a server.
nonisolated enum Credentials: Hashable, Sendable {
    case apiKey(String)
    case password(username: String, password: String)

    var isComplete: Bool {
        switch self {
        case .apiKey(let key):                      return !key.isEmpty
        case .password(let username, let password): return !username.isEmpty && !password.isEmpty
        }
    }
}

/// The messages that sign in on a new connection. Checked against `auth.login_ex`
/// in middleware 25.10 and 27.0.
nonisolated enum SignIn {
    enum Outcome: Equatable, Sendable {
        /// `token` signs in once more without a password or code, for about ten minutes.
        case signedIn(token: String?)
        case needsCode(username: String)
    }

    typealias Send = @Sendable (_ method: String, _ params: Data) async throws -> Data

    private struct Reply: Decodable {
        let response_type: String
        let reconnect_token: String?
        let username: String?
    }

    /// `token` is tried first, as it spares the user a code. `code` answers an earlier `.needsCode`.
    static func run(_ credentials: Credentials, token: String?, code: String?, send: Send) async throws -> Outcome {
        switch credentials {
        case .apiKey(let key):
            let data: Data
            do { data = try await send("auth.login_with_api_key", params([key])) }
            catch NetworkError.rpcError { throw NetworkError.authFailed }
            guard (try? JSONDecoder().decode(Bool.self, from: data)) == true else { throw NetworkError.authFailed }
            return .signedIn(token: nil)

        case .password(let username, let password):
            if let token {
                // An old or used token is refused in one of several ways; the password still works.
                do {
                    let reply = try await login(["mechanism": "TOKEN_PLAIN", "token": token], send)
                    if reply.response_type == "SUCCESS" { return .signedIn(token: reply.reconnect_token) }
                } catch NetworkError.rpcError, NetworkError.invalid {}
            }
            let first = try await login(["mechanism": "PASSWORD_PLAIN", "username": username,
                                         "password": password], send)
            guard first.response_type == "OTP_REQUIRED" else { return try finish(first) }
            guard let code else { return .needsCode(username: first.username ?? username) }

            let second = try await login(["mechanism": "OTP_TOKEN", "otp_token": code], send)
            // The password was right, so either of these means the code was not.
            if ["OTP_REQUIRED", "AUTH_ERR"].contains(second.response_type) {
                return .needsCode(username: first.username ?? username)
            }
            return try finish(second)
        }
    }

    private static func login(_ data: [String: Any], _ send: Send) async throws -> Reply {
        var data = data
        data["login_options"] = ["user_info": false, "reconnect_token": true]
        let reply = try await send("auth.login_ex", params([data]))
        do { return try JSONDecoder().decode(Reply.self, from: reply) }
        catch { throw NetworkError.decodingError(error.localizedDescription) }
    }

    private static func finish(_ reply: Reply) throws -> Outcome {
        switch reply.response_type {
        case "SUCCESS":  return .signedIn(token: reply.reconnect_token)
        case "EXPIRED":  throw NetworkError.signInRefused("The password has expired. Change it in the TrueNAS web interface.")
        case "DENIED":   throw NetworkError.signInRefused("This account is not allowed to use the TrueNAS API.")
        case "REDIRECT": throw NetworkError.signInRefused("This is the standby controller. Use the address of the active one.")
        default:         throw NetworkError.authFailed
        }
    }

    private static func params(_ values: [Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: values)
    }
}
