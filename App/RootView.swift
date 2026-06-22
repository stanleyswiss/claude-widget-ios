import SwiftUI
import ClaudeUsageCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var loginProvider: Provider?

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
                    Text("Codex: \(err)").font(.caption2).foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                Button { Task { await model.refreshAll() } } label: {
                    Label(model.isRefreshing ? "Refreshing…" : "Refresh now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isRefreshing)

                Button { loginProvider = .claude } label: {
                    Label((model.needsLogin[claude] ?? false) ? "Log in to Claude" : "Re-login to Claude",
                          systemImage: "person.crop.circle")
                }
                .font(.callout)

                Button { loginProvider = .codex } label: {
                    Label((model.needsLogin[.codex] ?? false) ? "Log in to ChatGPT" : "Re-login to ChatGPT",
                          systemImage: "person.crop.circle.badge.plus")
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
            .onChange(of: model.needsLogin[claude] ?? false) { needs in if needs { loginProvider = .claude } }
            .sheet(item: $loginProvider) { provider in
                let service = model.service(provider)
                LoginSheet(service: service,
                           title: "Log in to \(service.config.loginName)") {
                    loginProvider = nil
                    Task { await model.refresh(provider) }
                }
            }
            .task {
                await model.refresh(claude)
                await model.refresh(.codex)
                if model.snapshots[claude] == nil { loginProvider = .claude }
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
