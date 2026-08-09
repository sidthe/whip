import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var draft = MonitorSettings.load()

    var body: some View {
        Form {
            Section("Automation projects") {
                Text("Whip guards every project listed here: it maintains each one’s `.claude/loop.md` and writes the pause lock into all of them together. The 5-hour quota is one shared budget, so there is no per-project “current” selection.")
                    .font(.caption).foregroundStyle(.secondary)

                if store.snapshot.projects.isEmpty {
                    Text("No projects yet. Add the folder containing your repository.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(store.snapshot.projects) { project in
                        ProjectRow(project: project)
                    }
                }

                HStack {
                    Button("Add project…") { chooseProject() }
                    if let message = store.harnessMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Claude Code quota") {
                if let percentage = store.snapshot.officialUsagePercentage {
                    LabeledContent("5-hour usage") {
                        Text("\(Int(percentage))% used").monospacedDigit()
                    }
                    LabeledContent("5-hour reset") {
                        Text(store.snapshot.resetAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let percentage = store.snapshot.officialWeeklyUsagePercentage {
                        LabeledContent("Weekly usage") {
                            Text("\(Int(percentage))% used").monospacedDigit()
                        }
                    }
                    if let reset = store.snapshot.officialWeeklyResetAt {
                        LabeledContent("Weekly reset") {
                            Text(reset.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    Text("Captured locally from Claude Code’s status line. Cost and token traffic below are estimates read from transcripts.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Waiting for Claude Code’s next status-line update. Send one Claude message if this persists.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Local data") {
                PathPicker(title: "Claude projects", path: $draft.claudeProjectsPath)
                Text("Where Claude Code keeps its `*.jsonl` transcripts — normally `~/.claude/projects`. Whip reads them to estimate cost; nothing leaves this machine.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Save") { store.saveSettings(draft) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { draft = store.settings }
    }

    private func chooseProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { store.addProject(url.path) }
        draft = store.settings
    }
}

private struct ProjectRow: View {
    @EnvironmentObject private var store: UsageStore
    let project: ProjectQueueState

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: project.status.iconName)
                .foregroundStyle(project.failure == nil ? .secondary : Color.red)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                // The folder name, not the path: a column of long absolute
                // paths is unreadable. The full path is the tooltip.
                Text(project.name).font(.body)
                Text(detail).font(.caption).foregroundStyle(project.failure == nil ? .secondary : Color.red)
            }
            .help(project.path)

            Spacer()

            if !project.harnessInstalled {
                Button("Install harness") { store.installHarness(at: project.path) }
                    .controlSize(.small)
            } else {
                Menu {
                    Button("Update harness") { store.installHarness(at: project.path) }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            [URL(fileURLWithPath: project.path)]
                        )
                    }
                    Divider()
                    Button("Remove from Whip", role: .destructive) {
                        store.removeProject(project.path)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28)
            }
        }
        .padding(.vertical, 3)
    }

    private var detail: String {
        if let failure = project.failure { return failure }
        if !project.harnessInstalled { return "No work_manager.sh — harness not installed" }
        if project.isLocked {
            guard let resumeAt = project.resumeAt else { return "Paused by Whip" }
            return "Paused until \(resumeAt.formatted(date: .omitted, time: .shortened))"
        }
        guard let updatedAt = project.updatedAt else {
            return "\(project.status.displayName) — no queue state yet"
        }
        return "\(project.status.displayName) · checked \(updatedAt.formatted(date: .omitted, time: .shortened))"
    }
}

private struct PathPicker: View {
    let title: String
    @Binding var path: String
    var body: some View {
        HStack {
            Text(title)
            TextField("Choose folder", text: $path)
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK { path = panel.url?.path ?? path }
            }
        }
    }
}
