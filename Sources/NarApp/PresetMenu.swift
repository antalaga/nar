import SwiftUI

struct PresetMenu: View {
    @ObservedObject var preferences: FormatPreferences
    let applied: () -> Void
    @State private var naming = false
    @State private var name = ""
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack {
            Text("Conversion presets").fontWeight(.medium)
            Spacer()
            if !preferences.formatPresets.isEmpty {
                Text(preferences.formatPresets.keys.sorted().joined(separator: ", ").uppercased())
                    .lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    .help("These formats use their own presets.")
            }
            Menu("Presets") {
                let names = preferences.presets.keys.sorted()
                ForEach(names, id: \.self) { key in
                    Button(key) {
                        preferences.applyPreset(key)
                        applied()
                    }
                }
                Divider()
                Button("Save current settings…") {
                    name = ""
                    naming = true
                }
                if !names.isEmpty {
                    Menu("Use for a format") {
                        ForEach(names, id: \.self) { key in
                            Menu(key) {
                                ForEach(FormatPreferenceItem.all.filter { !$0.isInputOnly }) { item in
                                    let selected = preferences.formatPresets[item.id] == key
                                    Button {
                                        preferences.formatPresets[item.id] = selected ? nil : key
                                    } label: {
                                        if selected { Label(item.title, systemImage: "checkmark") }
                                        else { Text(item.title) }
                                    }
                                }
                            }
                        }
                    }
                    Menu("Remove") {
                        ForEach(names, id: \.self) { key in
                            Button(key) { preferences.removePreset(key) }
                        }
                    }
                }
            }.fixedSize()
        }.alert("Save preset", isPresented: $naming) {
            TextField("Preset name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { preferences.savePreset(trimmed) }
                .disabled(trimmed.isEmpty || preferences.presets[trimmed] != nil)
        } message: {
            Text(
                "Choose a unique name. Presets keep quality, size, naming and layout settings. Your choice about keeping originals stays separate."
            )
        }
    }
}
