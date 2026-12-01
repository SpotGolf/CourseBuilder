import SwiftUI

struct ContentView: View {
    @AppStorage(OpenGolfAPIClient.apiKeyDefaultsKey) private var apiKey: String = ""
    /// Nil until Claude Code has been checked.
    @State private var claudeStatus: ClaudeCodeStatus?
    @State private var continuesWithoutClaude = false
    /// Set by a sheet's Quit button. It closes the sheets so that the app can quit.
    @State private var isQuitting = false

    private var showsClaudeSheet: Bool {
        guard !isQuitting, !apiKey.isEmpty, !continuesWithoutClaude, let claudeStatus else { return false }
        return !claudeStatus.isReady
    }

    var body: some View {
        CourseListView()
            .frame(minWidth: 900, minHeight: 600)
            // The app cannot be used without an OpenGolfAPI key.
            .sheet(isPresented: .constant(apiKey.isEmpty && !isQuitting)) {
                OpenGolfAPIKeySheet { quit() }
            }
            // The second step: Claude Code reads the scorecards.
            .sheet(isPresented: .constant(showsClaudeSheet)) {
                ClaudeCodeSheet(status: $claudeStatus, onContinue: { continuesWithoutClaude = true }, onQuit: { quit() })
            }
            .task(id: apiKey.isEmpty) {
                guard !apiKey.isEmpty else { return }
                claudeStatus = await ClaudeCodeCheck.status()
            }
    }

    /// Quits from a startup sheet. macOS refuses to quit an app while a sheet is open, so the
    /// sheet is closed first and the app quits once it is gone.
    private func quit() {
        isQuitting = true
        Task { @MainActor in
            while NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            NSApp.terminate(nil)
        }
    }
}

/// Says what is wrong with Claude Code and how to fix it. It closes when a new check passes or
/// the user chooses to go on without it.
private struct ClaudeCodeSheet: View {
    @Binding var status: ClaudeCodeStatus?
    let onContinue: () -> Void
    let onQuit: () -> Void
    @State private var isChecking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Claude Code Is Not Ready")
                .font(.headline)
            Text("CourseBuilder uses Claude Code to check OpenGolfAPI data against the course's scorecard. Without it, scorecards cannot be checked.")
                .fixedSize(horizontal: false, vertical: true)
            if let problem = status?.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let fix = status?.fix {
                Text(fix)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if status == .notInstalled {
                Link("Get Claude Code", destination: ClaudeCodeCheck.installURL)
            }
            HStack {
                Button("Quit CourseBuilder") { onQuit() }
                Spacer()
                if isChecking {
                    ProgressView().controlSize(.small)
                }
                Button("Continue Without It") { onContinue() }
                Button("Check Again") { checkAgain() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isChecking)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 480)
        .interactiveDismissDisabled()
    }

    private func checkAgain() {
        isChecking = true
        Task {
            status = await ClaudeCodeCheck.status()
            isChecking = false
        }
    }
}

/// Asks for the OpenGolfAPI key. It cannot be closed until a key is saved.
private struct OpenGolfAPIKeySheet: View {
    let onQuit: () -> Void
    @AppStorage(OpenGolfAPIClient.apiKeyDefaultsKey) private var apiKey: String = ""
    @State private var draft = ""

    private var key: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("OpenGolfAPI Key Required")
                .font(.headline)
            Text("CourseBuilder reads course and scorecard data from OpenGolfAPI. Enter your API key to continue.")
                .fixedSize(horizontal: false, vertical: true)
            SecureField("API Key", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            Link("Sign up for a free API key at opengolfapi.org", destination: OpenGolfAPIClient.signUpURL)
            HStack {
                Button("Quit CourseBuilder") { onQuit() }
                Spacer()
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(key.isEmpty)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled()
    }

    private func save() {
        guard !key.isEmpty else { return }
        apiKey = key
    }
}
