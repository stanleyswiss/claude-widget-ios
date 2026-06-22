import SwiftUI
import ClaudeUsageCore

enum RootSheet: Identifiable {
    case webLogin(Provider)
    case codexToken
    var id: String {
        switch self {
        case .webLogin(let p): return "login-\(p.rawValue)"
        case .codexToken: return "codex-token"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var sheet: RootSheet?

    private var claude: Provider { .claude }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let snap = model.snapshots[claude] {
                    WindowRow(title: "5H", window: snap.fiveHour, provider: claude)
                    WindowRow(title: "1W", window: snap.sevenDay, provider: claude)
                    Text("Updated \(snap.fetchedAt, style: .relative) ago")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "gauge.medium").font(.largeTitle)
                        Text("No data yet").font(.headline)
                        Text("Log in and refresh.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }

                if let cx = model.snapshots[.codex] {
                    Divider()
                    Text("Codex").font(.caption).bold().foregroundStyle(.secondary)
                    WindowRow(title: "5H", window: cx.fiveHour, provider: .codex)
                    WindowRow(title: "1W", window: cx.sevenDay, provider: .codex)
                }

                if let err = model.lastError[claude] {
                    Text("Claude: \(err)").font(.caption2).foregroundStyle(.orange)
                }
                if let err = model.lastError[.codex] {
                    Text("Codex: \(err)").font(.caption2).foregroundStyle(.orange).textSelection(.enabled)
                }

                Button { Task { await model.refreshAll() } } label: {
                    Label(model.isRefreshing ? "Refreshing…" : "Refresh now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isRefreshing)

                Button { sheet = .webLogin(claude) } label: {
                    Label((model.needsLogin[claude] ?? false) ? "Log in to Claude" : "Re-login to Claude",
                          systemImage: "person.crop.circle")
                }
                .font(.callout)

                Button { sheet = .codexToken } label: {
                    Label((model.needsLogin[.codex] ?? false) ? "Set Codex token" : "Update Codex token",
                          systemImage: "key")
                }
                .font(.callout)
            }
            .padding()
            .navigationTitle("Claude Usage")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gear") }
                }
            }
            .onChange(of: model.needsLogin[claude] ?? false) { needs in if needs { sheet = .webLogin(claude) } }
            .sheet(item: $sheet) { which in
                switch which {
                case .webLogin(let p):
                    let service = model.service(p)
                    LoginSheet(service: service, title: "Log in to \(service.config.loginName)") {
                        sheet = nil
                        Task { await model.refresh(p) }
                    }
                case .codexToken:
                    CodexTokenSheet(
                        save: { text in await model.setCodexToken(fromPastedJSON: text) },
                        onDone: { sheet = nil })
                }
            }
            .task {
                await model.refresh(claude)
                await model.refresh(.codex)
                if model.snapshots[claude] == nil { sheet = .webLogin(claude) }
            }
        }
    }
}

struct WindowRow: View {
    @EnvironmentObject var model: AppModel
    let title: String
    let window: UsageWindow
    let provider: Provider

    private var color: Color {
        UsageTint.resolve(utilization: window.utilization, hex: model.accents[provider])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(UsageFormat.percent(window.utilization)).font(.headline).foregroundStyle(color)
            }
            ProgressView(value: min(window.utilization, 100), total: 100).tint(color)
            Text("resets \(window.resetsAt, style: .relative)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Paste ~/.codex/auth.json to authenticate Codex (the only working Codex path).
struct CodexTokenSheet: View {
    let save: (String) async -> Bool
    let onDone: () -> Void
    @State private var text = ""
    @State private var status: String?
    @State private var working = false

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("On your Mac run `cat ~/.codex/auth.json` and paste the whole output here (or just your access_token value). Stored only in this device's Keychain and refreshed automatically.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .font(.system(.caption, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                if let status {
                    Text(status).font(.caption).foregroundStyle(.orange)
                }
            }
            .padding()
            .navigationTitle("Codex token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onDone) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            working = true; status = nil
                            let ok = await save(text)
                            working = false
                            if ok { onDone() }
                            else { status = "Couldn't read a token from that. Paste the whole ~/.codex/auth.json (or the access_token value)." }
                        }
                    }
                    .disabled(empty || working)
                }
            }
        }
    }
}
