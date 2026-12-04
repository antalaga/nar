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

    /// The level Explain Simpler starts at, from 1 (simple) to 3 (simplest), as set in Settings › Text.
    /// The scale in the result window does not change it. (Earlier builds saved the scale here under
    /// other keys; the new key drops that.)
    var simplicity:Int {
        get { let value=defaults.integer(forKey:"textActionExplainStart");return TextAction.simplicityLevels.contains(value) ? value:TextAction.defaultSimplicity }
        set { defaults.set(newValue,forKey:"textActionExplainStart");revision += 1 }
    }
    /// The language Translate uses first.
    var preferredLanguage:String {
        get { defaults.string(forKey:"textActionLanguage") ?? TextAction.systemLanguage }
        set { defaults.set(newValue,forKey:"textActionLanguage");revision += 1 }
    }
    /// Other languages used lately, newest first, shown at the top of the language list.
    var recentLanguages:[String] { defaults.stringArray(forKey:"textActionRecentLanguages") ?? [] }
    func used(_ language:String) {
        guard language != preferredLanguage else { return }
        defaults.set(Array(([language]+recentLanguages.filter { $0 != language }).prefix(4)),forKey:"textActionRecentLanguages")
    }
}
