import NarCore
import SwiftUI

struct ActivityView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    NarPageHeading(title: "Activity")
                    Spacer()
                    if !state.activity.isEmpty {
                        Button("Clear history") { state.activity.removeAll() }
                            .disabled(state.error != nil)
                            .help("Forget recent jobs and their Undo actions. Files stay where they are.")
                    }
                }
                if state.working || state.error != nil {
                    JobProgressView(state: state)
                    if state.error != nil && !state.waiting.isEmpty {
                        Button("Resume queue") { state.error = nil }
                    }
                }
                if !state.waiting.isEmpty {
                    GroupBox("Waiting") {
                        ForEach(state.waiting) { job in
                            HStack {
                                Text(job.request.operation.title)
                                Text(job.request.inputs.map(\.lastPathComponent).joined(separator: ", "))
                                    .lineLimit(1).foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    state.queue.move(job.id, by: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                }
                                .disabled(job.id == state.waiting.first?.id).accessibilityLabel("Move up")
                                Button {
                                    state.queue.move(job.id, by: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                }
                                .disabled(job.id == state.waiting.last?.id).accessibilityLabel("Move down")
                                Button {
                                    state.queue.remove(job.id)
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .accessibilityLabel("Remove from queue")
                            }.padding(6)
                        }
                    }
                }
                Text("The last 30 jobs stay here until you quit Nar.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(state.activity) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if !item.files.isEmpty {
                                if item.files.count == 1, let file = item.files.first {
                                    Button("Open") { NSWorkspace.shared.open(file) }
                                }
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting(item.files)
                                }
                            }
                            if item.retry != nil {
                                Button("Retry") { state.retryJob(item.id) }
                                    .help("Retry unfinished files")
                            }
                            if !item.replacements.isEmpty {
                                Button("Undo") { state.undoJob(item.id) }.disabled(state.working)
                            }
                        }
                        Text(item.detail).foregroundStyle(.secondary)
                        if let problem = item.problem {
                            Text(problem).foregroundStyle(.orange).textSelection(.enabled)
                        }
                    }.padding(14).narCard()
                }
            }.padding(26)
        }.buttonStyle(NarButtonStyle(.quiet, compact: true))
    }
}

struct WheelGuide: View {
    @AppStorage("wheelGuideDismissed") private var dismissed = false
    @State private var choice = WheelShortcut.conversions
    var body: some View {
        if !dismissed {
            GroupBox("Try the wheel") {
                VStack(alignment: .leading, spacing: 12) {
                    Text(
                        "Drag a file in Finder, then hold a key. Click a slice to choose it. Press Esc to cancel.")
                    Picker("Preview a shortcut", selection: $choice) {
                        ForEach(WheelShortcut.allCases) { mode in
                            Text(ModifierPreferences.chord(for: mode).symbols + "  " + mode.title).tag(mode)
                        }
                    }.labelsHidden().pickerStyle(.segmented)
                    HStack {
                        switch choice {
                        case .conversions: Text("Convert a photo to JPG, PNG or another format.")
                        case .tools: Text("Crop a photo, trim a video or split a PDF.")
                        case .actions: Text("Move a file, copy its path or share it with AirDrop.")
                        }
                        Spacer()
                        Button("Got it") { dismissed = true }
                    }
                }.padding(10)
            }
        }
    }
}
