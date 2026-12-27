import Foundation
import NarCore

/// The text action choices in Settings: the prompts and the languages to translate into.
@MainActor final class TextActionSettings:ObservableObject {
    static let shared=TextActionSettings()
    private let defaults=UserDefaults.standard
    @Published var revision=0
    private func promptKey(_ action:TextAction)->String { "textActionPrompt."+action.rawValue }
    func prompt(_ action:TextAction)->String { defaults.string(forKey:promptKey(action)) ?? action.defaultPrompt }
    func setPrompt(_ value:String,for action:TextAction) {
        if value == action.defaultPrompt || value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { defaults.removeObject(forKey:promptKey(action)) }
        else { defaults.set(value,forKey:promptKey(action)) }
        revision += 1
    }
    func isDefault(_ action:TextAction)->Bool { defaults.string(forKey:promptKey(action)) == nil }
    func restoreDefaults() { for action in TextAction.allCases { defaults.removeObject(forKey:promptKey(action)) };revision += 1 }

    /// The level Explain Simpler starts at, from 1 (simple) to 3 (simplest), as set in Settings › AI.
    /// The scale in the result window does not change it. (Earlier builds saved the scale here under
    /// other keys; the new key drops that.)
    var simplicity:Int {
        get { let value=defaults.integer(forKey:"textActionExplainStart");return TextAction.simplicityLevels.contains(value) ? value:TextAction.defaultSimplicity }
        set { defaults.set(newValue,forKey:"textActionExplainStart");revision += 1 }
    }
    /// What Explain Simpler adds. The window remembers the last choice.
    var extras:Set<ExplainExtra> {
        get { Set((defaults.stringArray(forKey:"textActionExplainExtras") ?? []).compactMap(ExplainExtra.init)) }
        set { defaults.set(newValue.map(\.rawValue).sorted(),forKey:"textActionExplainExtras") }
    }
    /// The language used last. Translate starts with it.
    var preferredLanguage:String { defaults.string(forKey:"textActionLanguage") ?? TextAction.systemLanguage }
    /// The languages used before that one, newest first.
    var recentLanguages:[String] { (defaults.stringArray(forKey:"textActionRecentLanguages") ?? []).filter { $0 != preferredLanguage } }
    /// The user chose a language, in the window or in Settings.
    func use(_ language:String) {
        let last=preferredLanguage
        guard language != last else { return }
        defaults.set(Array(([last]+recentLanguages.filter { $0 != language }).prefix(3)),forKey:"textActionRecentLanguages")
        defaults.set(language,forKey:"textActionLanguage");revision += 1
    }
}
