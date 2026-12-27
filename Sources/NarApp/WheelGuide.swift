import NarCore
import SwiftUI

/// A short guide to the wheel on the General page, until the person dismisses it.
struct WheelGuide: View {
    @AppStorage("wheelGuideDismissed") private var dismissed = false
    var body: some View {
        if !dismissed {
            GroupBox("Try the wheel") {
                HStack(spacing: 12) {
                    Text("Drag a file in Finder. Hold ⌘ or scroll to open the wheel. Point at a group, then drop the file on an item.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Got it") { dismissed = true }
                }.padding(10)
            }
        }
    }
}
