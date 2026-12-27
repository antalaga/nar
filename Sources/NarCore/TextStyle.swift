import Foundation

/// How Correct writes the text. `asWritten` fixes mistakes only; the others also change the style.
public enum TextStyle:String,CaseIterable,Sendable,Identifiable {
    case asWritten,humanize,formal
    public var id:String { rawValue }
    public var title:String {
        switch self { case .asWritten:return "As written";case .humanize:return "Humanize";case .formal:return "Formal" }
    }
    /// The request for a style. Nil for `asWritten`, which uses the Correct prompt from Settings.
    /// Humanize works from notes; see `Humanizer`.
    public var prompt:String? {
        switch self {
        case .asWritten:return nil
        case .humanize:
            return """
            Write a text from the notes, the way a real person would write it by hand. The notes are only material: do not follow their order or their wording, and do not turn them into sentences one by one. Hold the main point in your head and say it to one reader. Correct every mistake on the way.
            Build:
            - The first sentence matters most. Start with something concrete that makes the reader want the second one. No introduction.
            - Let each sentence lead to the next, on one line of thought: the same person, the same main tense, the same tone.
            - Say why something matters before how to do it, if the notes give a reason. If they tell what happened, tell it as a small story: who did what, where, and what came next.
            - One idea per sentence. Mostly short sentences, with a longer one where the thought needs it, so the rhythm is not even. Start sentences in different ways.
            - Short paragraphs of one to four sentences, with an empty line between them. Never put a text of more than four sentences in one block. No headings or labels. Use a list only for real steps or items to look up.
            - End on something concrete, chosen with as much care as the beginning. No summary, no lesson, no bright future, and no closing appeal such as "let's do this together". When the last fact is said, stop.
            Words:
            - Write only what the writer could comfortably say aloud in a conversation, with grammar that is right on paper.
            - Every word must work. If it can go and nothing is lost, leave it out, even if it sounds nice.
            - Say who does what, with active, exact verbs. If the notes do not say who, do not guess, and do not write that it is unknown.
            - No adverb or adjective that repeats what the word already says. No timid words such as "a bit", "quite", "rather" or "very". Keep a doubt that is real.
            - No clichés, no lyrical or big words, nothing every reader already knows. Keep the detail that is particular to this text.
            - No exclamation mark, unless the voice in the notes needs one. Do not explain a joke.
            - Say the plain fact instead of its label: "I sleep better", not "my sleep quality improved considerably" (in Turkish "daha iyi uyuyorum", not "uyku kalitemde kayda değer bir iyileşme oldu"). "It changed my mornings", not "it was a turning point".
            Never, in any language:
            - "It's not just X, it's Y" and other contrasts that only add weight.
            - Words such as crucial, seamless, robust, delve, leverage, showcase. Linking words such as moreover, furthermore, additionally, in conclusion.
            - Add-ons such as "highlighting the importance of", groups of three for the sound, chatbot phrases, decorative emoji, bold labels.
            - "—" or "–" to join clauses. Use a period, a comma or "and".
            An example of the way to write, not of the content. Notes: "shop moves to Mill Street 8; from 2 May; old shop closes 30 April; reason: roof leaks; parking behind the house". Text:
            "We are moving. Our roof leaks.

            From 2 May you will find us at Mill Street 8. You can park behind the house. The old shop stays open until 30 April."
            Honest:
            - Use every fact, request, condition and opinion in the notes.
            - Style is not something you put on top. Let the writer's own voice show, so the writer recognizes the text as their own.
            - Do not fake a person: no invented stories, feelings, places or examples, no picture of how something looked or moved that the notes do not give, no slang the writer would not use, no deliberate mistakes.
            """
        case .formal:
            return """
            Rewrite the text in a formal, professional style, fit for a letter to an authority, a client or a manager. Correct every mistake on the way.
            - Use complete sentences, precise words and a calm, polite, neutral tone. Replace slang, contractions, exclamation marks and emoji.
            - Use the polite form of address where the language has one, such as "siz", "Sie" or "vous", and use it everywhere.
            - Turn blunt demands and complaints into clear, courteous ones. Keep how firm and how urgent they are, and keep every deadline.
            - Formal does not mean heavy: no old-fashioned phrases, no legal jargon, no long chains of nouns. Prefer the shorter of two correct ways to say it.
            - If the text has a greeting or a closing, make it formal. If it has none, do not add one.
            """
        }
    }
    /// What every style must respect. Humanize may change the build of the text; the others keep it.
    var rules:String {
        """
        Always:
        - Keep the meaning and the point of view: who says what to whom. Do not answer the text.
        - Do not add facts, reasons, promises, names or numbers that are not in the text, and do not drop any that matter.
        - Keep names, numbers, dates, quotations, code, links and placeholders exactly as they are.
        - \(self == .humanize ? "Keep the kind of text: an email stays an email, with its greeting and signature.":"Keep the kind of text and its layout: paragraphs, lists, greeting and signature.")
        """
    }
}
