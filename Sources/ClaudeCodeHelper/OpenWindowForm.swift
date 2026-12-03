import Core
import SwiftUI

/// Starts a cloud task at once, through the trigger address and token the user pasted for it.
struct OpenWindowForm: View {
    @EnvironmentObject var model: AppModel
    // Read once when shown; the Keychain is only touched on this page.
    @State private var trigger: OpenWindow.Trigger?
    @State private var url = ""
    @State private var token = ""
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false
    @State private var firedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let trigger {
                if let resets = model.fiveHour.resets, resets > model.now {
                    Text("A window is open\(model.fiveHour.estimated ? " (estimated)" : "") until \(Format.date(resets)); a message now opens nothing new.")
                        .foregroundStyle(Theme.danger)
                }
                HStack(spacing: 10) {
                    Button(busy ? "Starting…" : "Open a window now") {
                        busy = true
                        Task {
                            let error = await OpenWindow.fire(trigger)
                            if error == nil { firedAt = Date() }
                            (busy, failed, message) = (false, error != nil, error ?? "The task was started. A new window shows once its message arrives.")
                        }
                    }
                    .buttonStyle(PillButtonStyle(primary: true))
                    // One start is enough; the button comes back after five minutes.
                    .disabled(busy || firedAt.map { model.now.timeIntervalSince($0) < 300 } == true)
                    Button("Forget the token") {
                        Task {
                            (self.trigger, message) = (await Task.detached { OpenWindow.forget(); return OpenWindow.load() }.value, nil)
                        }
                    }
                    .buttonStyle(PillButtonStyle(danger: true))
                }
            } else {
                Text("Make a cloud task on claude.ai/code/routines with the prompt \"Reply with the single word OK.\", add an API trigger to it, and paste its address and token here.")
                    .font(Theme.callout).foregroundStyle(Theme.secondary)
                field("Trigger address") { TextField("https://api.anthropic.com/v1/claude_code/routines/…/fire", text: $url) }
                field("Token") { SecureField("sk-ant-…", text: $token) }
                Button("Save in the Keychain") {
                    guard let new = OpenWindow.Trigger(url: url, token: token) else {
                        (failed, message) = (true, "That does not look like a trigger address and its token.")
                        return
                    }
                    Task {
                        do {
                            try await Task.detached { try OpenWindow.save(new) }.value
                            (trigger, url, token, message) = (new, "", "", nil)
                        } catch {
                            (failed, message) = (true, "The token could not be saved to the Keychain.")
                        }
                    }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(url.isEmpty || token.isEmpty)
            }
            if let message { Text(message).font(Theme.callout).foregroundStyle(failed ? Theme.danger : Theme.secondary) }
            Text("Starting the task sends one request to api.anthropic.com with that token and uses a little of your limit. The token can only start this task.")
                .font(Theme.callout).foregroundStyle(Theme.secondary)
        }
        .task { trigger = await Task.detached { OpenWindow.load() }.value }
    }

    private func field(_ title: String, @ViewBuilder input: () -> some View) -> some View {
        input()
            .textFieldStyle(.plain).font(Theme.mono(12))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
            .accessibilityLabel(title)
    }
}
