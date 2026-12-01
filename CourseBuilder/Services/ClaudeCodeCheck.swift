import Foundation

/// Whether Claude Code is installed and signed in. Scorecards are read with it.
enum ClaudeCodeStatus: Equatable {
    case ready
    case notInstalled
    case notSignedIn
    case loginExpired
    /// The check itself did not work. Holds what went wrong.
    case unknown(String)

    var isReady: Bool { self == .ready }

    /// What is wrong, in a few words. Nil when Claude Code is ready.
    var problem: String? {
        switch self {
        case .ready: nil
        case .notInstalled: "Claude Code is not installed."
        case .notSignedIn: "Claude Code is not signed in."
        case .loginExpired: "The Claude Code login has expired."
        case .unknown(let message): "Claude Code could not be checked. \(message)"
        }
    }

    /// How to fix it. Nil when Claude Code is ready.
    var fix: String? {
        switch self {
        case .ready: nil
        case .notInstalled: "Install Claude Code, then run \"claude\" in Terminal and sign in."
        case .notSignedIn, .loginExpired: "Run \"claude\" in Terminal and sign in with /login."
        case .unknown: "Run \"claude\" in Terminal to see if it works."
        }
    }
}

/// Checks Claude Code without sending it a prompt, so the check uses none of the user's plan.
enum ClaudeCodeCheck {
    static let installURL = URL(string: "https://claude.com/claude-code")!

    /// Runs `claude auth status` and returns what it prints.
    typealias Runner = @Sendable () async throws -> Data

    static func status(
        isInstalled: Bool = ScorecardReader.claudeExecutable() != nil,
        now: Date = Date(),
        runner: Runner = runAuthStatus
    ) async -> ClaudeCodeStatus {
        guard isInstalled else { return .notInstalled }
        do {
            return status(fromOutput: try await runner(), now: now)
        } catch ScorecardReader.ReadError.claudeNotFound {
            return .notInstalled
        } catch {
            return .unknown(error.localizedDescription)
        }
    }

    @Sendable static func runAuthStatus() async throws -> Data {
        try await ScorecardReader.runClaude(arguments: ["auth", "status"], folder: FileManager.default.temporaryDirectory, timeout: 20)
    }

    private struct Output: Decodable {
        let loggedIn: Bool?
        let loginExpiresAt: String?
    }

    /// Reads the JSON that `claude auth status` prints.
    static func status(fromOutput data: Data, now: Date = Date()) -> ClaudeCodeStatus {
        guard let output = try? JSONDecoder().decode(Output.self, from: data), let loggedIn = output.loggedIn else {
            return .unknown("It gave an answer that could not be read.")
        }
        guard loggedIn else { return .notSignedIn }
        if let text = output.loginExpiresAt, let expires = date(from: text), expires <= now {
            return .loginExpired
        }
        return .ready
    }

    private static func date(from text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
