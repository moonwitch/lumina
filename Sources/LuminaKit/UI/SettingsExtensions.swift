import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FeatureSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            ForEach(Feature.Group.allCases, id: \.self) { group in
                Section {
                    ForEach(Feature.allCases.filter { $0.group == group }) { feature in
                        Toggle(isOn: Binding(
                            get: { settings.data.isOn(feature) },
                            set: { settings.data.features[feature.rawValue] = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title)
                                Text(feature.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text(group.rawValue)
                } footer: {
                    if group == .extras {
                        Text("Extras are off by default.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A password field backed by the keychain.
private struct SecretField: View {
    let title: String
    let secret: Secret
    @State private var value = ""
    @State private var loaded = false

    var body: some View {
        SecureField(title, text: $value)
            .onAppear {
                guard !loaded else { return }
                value = Keychain.get(secret) ?? ""
                loaded = true
            }
            .onChange(of: value) { _, newValue in
                guard loaded else { return }
                Keychain.set(newValue, for: secret)
            }
    }
}

/// Runs a connection check and shows its result inline.
private struct TestButton: View {
    let check: @MainActor () async throws -> String
    @State private var result: (ok: Bool, text: String)?
    @State private var running = false

    var body: some View {
        HStack {
            Button(running ? "Testing…" : "Test Connection") {
                running = true
                Task {
                    do { result = (true, try await check()) } catch { result = (false, error.localizedDescription) }
                    running = false
                }
            }
            .disabled(running)
            if let result {
                Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(result.ok ? .green : .red)
                    .lineLimit(2)
                    .font(.caption)
            }
        }
    }
}

private struct HelpLink: View {
    let title: String
    let url: String

    var body: some View {
        Link(title, destination: URL(string: url)!).font(.caption)
    }
}

struct ExtensionSettings: View {
    @ObservedObject var settings: Settings
    @State private var googleSignedIn = GoogleAuth.shared.isSignedIn
    @State private var googleMessage: String?

    var body: some View {
        Form {
            Section("Homebrew") {
                LabeledContent("Status", value: Brew.path.map { "Found at \($0)" } ?? "Not installed")
            }

            Section("GitHub") {
                Text("Uses the GitHub CLI and its existing sign-in.").font(.caption).foregroundStyle(.secondary)
                TestButton {
                    guard let gh = GitHub.ghPath else { throw APIError("gh not found — brew install gh") }
                    let login = try await Shell.tool(gh, ["api", "user", "--jq", ".login"])
                    return "Signed in as \(login.trimmingCharacters(in: .whitespacesAndNewlines))"
                }
                Button("Sign In with gh auth login…") { Terminal.openInTerminalApp("gh auth login") }
            }

            Section("Linear") {
                SecretField(title: "API key", secret: .linearAPIKey)
                HelpLink(title: "Create a personal API key", url: "https://linear.app/settings/account/security")
                TestButton {
                    struct Payload: Decodable { struct Viewer: Decodable { let name: String }; let viewer: Viewer }
                    return "Signed in as " + (try await Linear.query("query { viewer { name } }", as: Payload.self)).viewer.name
                }
            }

            Section("Jira") {
                TextField("Site", text: $settings.data.jiraSite, prompt: Text("yourcompany.atlassian.net"))
                TextField("Email", text: $settings.data.jiraEmail)
                SecretField(title: "API token", secret: .jiraToken)
                HelpLink(title: "Create an Atlassian API token", url: "https://id.atlassian.com/manage-profile/security/api-tokens")
                TestButton {
                    struct Me: Decodable { let displayName: String }
                    return "Signed in as " + (try HTTP.decode(Me.self, from: try await Jira.get("/rest/api/3/myself"))).displayName
                }
            }

            Section("Slack") {
                SecretField(title: "User token (xoxp-…)", secret: .slackToken)
                Text("Create a Slack app, add user token scopes channels:read, groups:read, im:read, mpim:read, users:read and users.profile:write, install it to your workspace, then paste the User OAuth Token.")
                    .font(.caption).foregroundStyle(.secondary)
                HelpLink(title: "Open Slack apps", url: "https://api.slack.com/apps")
                TestButton {
                    struct Auth: Decodable { let user: String; let team: String }
                    let auth = try await Slack.call("auth.test", as: Auth.self)
                    return "\(auth.user) @ \(auth.team)"
                }
            }

            Section("Gmail") {
                TextField("OAuth client ID", text: $settings.data.googleClientID)
                SecretField(title: "OAuth client secret", secret: .googleClientSecret)
                Text("In Google Cloud, enable the Gmail API and create an OAuth client of type Desktop app. Lumina only asks for read-only access.")
                    .font(.caption).foregroundStyle(.secondary)
                HelpLink(title: "Open Google Cloud credentials", url: "https://console.cloud.google.com/apis/credentials")
                HStack {
                    if googleSignedIn {
                        Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Button("Sign Out") {
                            GoogleAuth.shared.signOut()
                            googleSignedIn = false
                        }
                    } else {
                        Button("Sign In with Google…") {
                            googleMessage = "Waiting for the browser…"
                            Task {
                                do {
                                    try await GoogleAuth.shared.signIn()
                                    googleSignedIn = true
                                    googleMessage = nil
                                } catch {
                                    googleMessage = error.localizedDescription
                                }
                            }
                        }
                    }
                    if let googleMessage { Text(googleMessage).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct FocusSettings: View {
    @ObservedObject var settings: Settings
    @State private var shortcuts = DoNotDisturb.shortcutNames()

    var body: some View {
        Form {
            Section("Do Not Disturb") {
                Text("macOS doesn't let apps switch Focus directly, so Lumina runs two Shortcuts. In the Shortcuts app, create one with the action “Set Focus → Do Not Disturb → On” and one with “Turn Off”, and name them as below.")
                    .font(.caption).foregroundStyle(.secondary)
                shortcutRow("Turn on", name: $settings.data.dndOnShortcut)
                shortcutRow("Turn off", name: $settings.data.dndOffShortcut)
                HStack {
                    Button("Open Shortcuts") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")) }
                    Button("Check Again") { shortcuts = DoNotDisturb.shortcutNames(refresh: true) }
                }
            }

            Section("Blocked apps during focus") {
                if settings.data.focusBlockedApps.isEmpty {
                    Text("None — add apps like Slack or Mail to hide them while you focus.").foregroundStyle(.secondary)
                }
                ForEach(settings.data.focusBlockedApps, id: \.self) { path in
                    HStack {
                        Image(nsImage: IconCache.icon(forFile: path)).resizable().frame(width: 20, height: 20)
                        Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        Spacer()
                        Button {
                            settings.data.focusBlockedApps.removeAll { $0 == path }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add App…", action: addApps)
            }

            Section("Slack") {
                Toggle("Set Slack status to “Focusing” during sessions", isOn: $settings.data.focusSetsSlackStatus)
                    .disabled(!Feature.slack.isOn)
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ label: String, name: Binding<String>) -> some View {
        HStack {
            TextField(label, text: name)
            Image(systemName: shortcuts.contains(name.wrappedValue) ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(shortcuts.contains(name.wrappedValue) ? .green : .orange)
                .help(shortcuts.contains(name.wrappedValue) ? "Shortcut found" : "No shortcut with this name yet")
        }
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.map { $0.resolvingSymlinksInPath().path }
        settings.data.focusBlockedApps += paths.filter { !settings.data.focusBlockedApps.contains($0) }
    }
}
