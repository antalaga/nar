import NarCore
import SwiftUI

/// A short guide to the wheel on the General page, until the person dismisses it.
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
