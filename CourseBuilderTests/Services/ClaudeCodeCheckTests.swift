import Foundation
import Testing
@testable import CourseBuilder

struct ClaudeCodeCheckTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z")!

    private func output(_ json: String) -> Data { Data(json.utf8) }

    @Test func signedInWithALoginThatHasNotExpiredIsReady() {
        let data = output(#"{"loggedIn": true, "authMethod": "claude.ai", "loginExpiresAt": "2026-12-29T16:22:01.243Z"}"#)
        #expect(ClaudeCodeCheck.status(fromOutput: data, now: now) == .ready)
    }

    @Test func signedInWithNoExpiryDateIsReady() {
        #expect(ClaudeCodeCheck.status(fromOutput: output(#"{"loggedIn": true, "loginExpiresAt": null}"#), now: now) == .ready)
        #expect(ClaudeCodeCheck.status(fromOutput: output(#"{"loggedIn": true}"#), now: now) == .ready)
    }

    @Test func signedOutIsNotSignedIn() {
        let data = output(#"{"loggedIn": false, "authMethod": "none", "loginExpiresAt": null}"#)
        #expect(ClaudeCodeCheck.status(fromOutput: data, now: now) == .notSignedIn)
    }

    @Test func aLoginPastItsExpiryDateIsExpired() {
        let withFraction = output(#"{"loggedIn": true, "loginExpiresAt": "2026-11-30T16:22:01.243Z"}"#)
        #expect(ClaudeCodeCheck.status(fromOutput: withFraction, now: now) == .loginExpired)
        let plain = output(#"{"loggedIn": true, "loginExpiresAt": "2026-11-30T16:22:01Z"}"#)
        #expect(ClaudeCodeCheck.status(fromOutput: plain, now: now) == .loginExpired)
    }

    @Test func anAnswerThatIsNotTheExpectedJSONIsUnknown() {
        #expect(ClaudeCodeCheck.status(fromOutput: output("unknown command"), now: now).isReady == false)
        #expect(ClaudeCodeCheck.status(fromOutput: output("{}"), now: now).problem?.contains("could not be checked") == true)
    }

    @Test func claudeIsNotRunWhenItIsNotInstalled() async {
        let status = await ClaudeCodeCheck.status(isInstalled: false, now: now) {
            Issue.record("Claude Code should not be run")
            return Data()
        }
        #expect(status == .notInstalled)
        #expect(status.fix?.contains("Install") == true)
    }

    @Test func aRunThatFailsIsUnknownAndOneThatWorksIsReady() async {
        let failed = await ClaudeCodeCheck.status(isInstalled: true, now: now) { throw ScorecardReader.ReadError.timedOut }
        #expect(failed.isReady == false)
        #expect(failed != .notInstalled)
        let missing = await ClaudeCodeCheck.status(isInstalled: true, now: now) { throw ScorecardReader.ReadError.claudeNotFound }
        #expect(missing == .notInstalled)
        let ready = await ClaudeCodeCheck.status(isInstalled: true, now: now) { Data(#"{"loggedIn": true}"#.utf8) }
        #expect(ready == .ready)
        #expect(ready.problem == nil && ready.fix == nil)
    }
}
