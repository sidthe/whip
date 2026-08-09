import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var draft = MonitorSettings.load()

    var body: some View {
        Form {
            Section("Local data") {
                PathPicker(title: "Claude projects", path: $draft.claudeProjectsPath)
                PathPicker(title: "Automation project root", path: $draft.projectPath)
                Text("This is the folder containing your queue’s work_manager.sh and .git directory.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Install Whip harness") {
                        store.installHarness(at: draft.projectPath)
                    }
                    .disabled(draft.projectPath.isEmpty)
                    if let message = store.harnessMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Claude Code quota") {
                if let percentage = store.snapshot.officialUsagePercentage {
                    LabeledContent("5-hour usage") {
                        Text("\(Int(percentage))% used")
                            .monospacedDigit()
                    }
                    LabeledContent("5-hour reset") {
                        Text(store.snapshot.resetAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let percentage = store.snapshot.officialWeeklyUsagePercentage {
                        LabeledContent("Weekly usage") {
                            Text("\(Int(percentage))% used")
                                .monospacedDigit()
                        }
                    }
                    if let reset = store.snapshot.officialWeeklyResetAt {
                        LabeledContent("Weekly reset") {
                            Text(reset.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    Text("Live data captured locally from Claude Code’s status line.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Waiting for Claude Code’s next status-line update. Send one Claude message if this persists.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Local estimates") {
                Text("Quota percentage and reset time come from Claude Code directly. Cost and local token traffic are estimates calculated from transcripts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Autonomous queue") {
                LabeledContent("Last queue state", value: store.snapshot.queueStatus.displayName)
                Text("Install the Whip work-manager template in your automation project. It polls GitHub before Claude starts work, then writes .whip_queue_state.json for Whip to display locally.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Save") { store.saveSettings(draft) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { draft = store.settings }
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
