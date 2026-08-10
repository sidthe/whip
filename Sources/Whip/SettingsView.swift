import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var draft = MonitorSettings.defaults

    var body: some View {
        Form {
            Section("Loop control") {
                Toggle("Manage ~/.claude/loop.md", isOn: $draft.managesLoopFile)
                Text("Whip keeps one global loop file in one of two states: work the backlog while there is quota, rest when there is none. Claude Code reads it for any repository that does not have its own `.claude/loop.md`, so you choose which repository is being worked on simply by starting `/loop` there.")
                    .font(.caption).foregroundStyle(.secondary)

                LabeledContent("Current state") {
                    Label(store.snapshot.loopState.displayName, systemImage: store.snapshot.loopState.iconName)
                        .foregroundStyle(store.snapshot.loopState == .resting ? Color.orange : Color.primary)
                }
                if !store.snapshot.loopStateReason.isEmpty {
                    Text(store.snapshot.loopStateReason)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let loopFileError = store.loopFileError {
                    Label(loopFileError, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Brand.paused)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Button("Write now") { store.writeLoopFileNow() }
                        .disabled(!draft.managesLoopFile)
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([LoopFileController.fileURL])
                    }
                    if let message = store.loopFileMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }

                Text("Resting from \(Int(LoopFileController.fiveHourPauseThreshold))% of the 5-hour quota, or \(Int(LoopFileController.weeklyPauseThreshold))% of the weekly one, until that window resets. Turning the menu-bar switch off forces resting whatever the quota says.")
                    .font(.caption).foregroundStyle(.secondary)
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
                    Text("Captured locally from Claude Code’s status line. Cost and token figures are estimates read from transcripts.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    // The bridge only runs while a session is alive, so a
                    // frozen file is the normal state between sessions — say so
                    // rather than presenting its last number as current.
                    Text(store.snapshot.quotaAge.caption()
                        ?? "Waiting for Claude Code’s next status-line update.")
                        .font(.caption).foregroundStyle(.orange)
                    Text("Whip treats unknown quota as available, because refusing to work while nothing is running would deadlock the loop: nothing running is exactly what makes the data go stale.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Local estimate") {
                PathPicker(title: "Claude projects", path: $draft.claudeProjectsPath)
                Text("Where Claude Code keeps its `*.jsonl` transcripts — normally `~/.claude/projects`. Read locally to estimate cost; nothing leaves this machine and nothing here affects the loop.")
                    .font(.caption).foregroundStyle(.secondary)

                LabeledContent("Token limit") {
                    TextField("", value: $draft.tokenLimit, format: .number)
                        .multilineTextAlignment(.trailing).frame(width: 110)
                }
                LabeledContent("Window resets at") {
                    Picker("", selection: $draft.resetHour) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(String(format: "%02d:00", hour)).tag(hour)
                        }
                    }
                    .labelsHidden().frame(width: 110)
                }
                Text("Reference values for the estimate only, used when no official quota reading is available.")
                    .font(.caption).foregroundStyle(.secondary)

                if store.snapshot.unpricedTokens > 0 {
                    Label(
                        "\(store.snapshot.unpricedTokens.formatted()) tokens came from models with no price set, so the cost is an undercount.",
                        systemImage: "info.circle"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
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
