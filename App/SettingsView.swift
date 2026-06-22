import SwiftUI
import ClaudeUsageCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    private var claude: Provider { .claude }

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Account", value: (model.needsLogin[claude] ?? false) ? "Logged out" : "Logged in")
                if let snap = model.snapshots[claude] {
                    LabeledContent("Last update") { Text(snap.fetchedAt, style: .relative) }
                }
                LabeledContent("Org id", value: model.store.orgId ?? "—")
            }
            Section("Codex") {
                LabeledContent("Account", value: (model.needsLogin[.codex] ?? false) ? "Logged out" : "Logged in")
                if let snap = model.snapshots[.codex] {
                    LabeledContent("Last update") { Text(snap.fetchedAt, style: .relative) }
                }
                Button(role: .destructive) { Task { await model.logout(.codex) } } label: {
                    Label("Log out of ChatGPT", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            Section("Appearance") {
                accentRow(for: claude, label: "Claude color")
                accentRow(for: .codex, label: "Codex color")
            }
            Section("Account") {
                Button(role: .destructive) { Task { await model.logout(claude) } } label: {
                    Label("Log out of Claude", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            Section("About") {
                LabeledContent("App Group", value: AppConfig.appGroupID)
            }
        }
        .navigationTitle("Settings")
    }

    @ViewBuilder private func accentRow(for p: Provider, label: String) -> some View {
        let current = model.accents[p] ?? UsageTint.defaultAccentHex
        HStack(spacing: 14) {
            ForEach(UsageTint.presets, id: \.self) { hex in
                Circle().fill(Color(usageHex: hex) ?? .orange).frame(width: 28, height: 28)
                    .overlay(Circle().stroke(Color.primary,
                        lineWidth: current.caseInsensitiveCompare(hex) == .orderedSame ? 2 : 0))
                    .onTapGesture { model.setAccent(hex, for: p) }
            }
        }.padding(.vertical, 4)
        ColorPicker(label, selection: Binding(
            get: { Color(usageHex: current) ?? .orange },
            set: { model.setAccent($0.toHex() ?? UsageTint.defaultAccentHex, for: p) }))
        Text("Bars turn red at 90%+ regardless of this color.")
            .font(.caption2).foregroundStyle(.secondary)
    }
}
