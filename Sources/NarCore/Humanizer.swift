import Foundation

/// Writes a text again as a person would. The AI service first takes notes, then writes from the notes
/// without seeing the original sentences, so it cannot follow them one by one. Then it compares the new
/// text with the original and only names what is missing or wrong. A repair, when one is needed, works
/// from that list and does not see the original either: seeing it brings the old sentences back.
/// A new text that still copies much of the original gets one second try.
public enum Humanizer {
    /// The reply of the check when the draft needs no repair.
    static let complete="COMPLETE"

    /// Gives the text as it grows, each time in full. The last value is the checked text.
    /// `ask` sends one request and streams the parts of the answer.
    public static func write(_ text:String,ask:@escaping @Sendable (String)->AsyncThrowingStream<String,Error>)->AsyncThrowingStream<String,Error> {
        AsyncThrowingStream { continuation in
            let task=Task {
                do {
                    let notes=try await answer(ask(notesRequest(text)))
                    guard !notes.isEmpty else { throw AIError.server("The AI service sent no answer. Try again.") }
                    var draft=""
                    for try await part in ask(draftRequest(notes:notes,text:text)) { try Task.checkCancellation();draft+=part;continuation.yield(draft) }
                    draft=draft.trimmingCharacters(in:.whitespacesAndNewlines)
                    guard !draft.isEmpty else { throw AIError.server("The AI service sent no answer. Try again.") }
                    // Too close to the original: one more try, told which phrases to leave behind. The first
                    // version stays on screen until the new one is ready, and the one that copies less wins.
                    if copied(draft,from:text)>copyLimit {
                        let second=try await answer(ask(secondRequest(notes:notes,phrases:sharedPhrases(draft,with:text),text:text)))
                        if second.count*2>=draft.count,copied(second,from:text)<copied(draft,from:text) { draft=second;continuation.yield(draft) }
                    }
                    let problems=try await answer(ask(checkRequest(draft:draft,text:text)))
                    if needsRepair(problems) { continuation.yield(repaired(try await answer(ask(repairRequest(draft:draft,problems:problems,text:text))),draft:draft)) }
                    else { continuation.yield(draft) }
                    continuation.finish()
                } catch { continuation.finish(throwing:error) }
            }
            continuation.onTermination={ _ in task.cancel() }
        }
    }
    private static func answer(_ parts:AsyncThrowingStream<String,Error>) async throws->String {
        var whole=""
        for try await part in parts { whole+=part }
        try Task.checkCancellation()
        return whole.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func needsRepair(_ problems:String)->Bool { !problems.isEmpty && !problems.drop { !$0.isLetter }.hasPrefix(complete) }
    /// A reply much shorter than the draft is a remark about it, not the text.
    static func repaired(_ reply:String,draft:String)->String { reply.count*2<draft.count ? draft:reply }

    static func notesRequest(_ text:String)->String {
        """
        Do not rewrite the text. Take notes from it for a writer who will write it again and will never see the original.
        \(TextAction.languageRule(for:text))
        First, one line each:
        - Kind of text (email, message, post, article and so on), who writes, to whom, and how formal it is, with the form of address, such as "sen" or "siz".
        - Main point: what the writer is really trying to say, in one plain sentence.
        - Voice: how this person sounds, in a few words of your own, such as "dry humor", "worried but polite". Quote a phrase only if it is personal and unusual. Never quote a slogan, a polite formula or a contrast such as "not just X, but Y".
        Then the content:
        - One short note for each fact, reason, request, condition, opinion and feeling. Leave none out. Use a few bare words, not the sentences of the text.
        - Group the notes by thought, the one that matters most to the reader first, with an empty line between the groups. Do not follow the order of the text, except inside steps. If the text tells what happened to someone, group it in the order of time instead: how it began, what followed, how it ended, and any advice or opinion last.
        - Put big or vague words into plain ones: "a noticeable improvement in my sleep quality" becomes "sleeps better".
        - Keep the point of view of the text. Where the writer says "I", "me" or "we", the note says it too: "send me both versions, I fix the rules", never "send him" or "the writer fixes". The reader stays "you".
        - Say who does what. The text often hides it: "7 kilos were lost" in a personal story means the writer lost 7 kilos. If nobody can tell who, leave the doer out. Never note what the text does not say.
        - Copy exactly: names, numbers, dates, quotations, code, links, placeholders, names of buttons and menus, words to type or say (with their quotation marks), the greeting and the signature.
        - Skip introductions, repetition, summaries, slogans, praise that measures nothing, and anything else that tells the reader nothing.
        - Add nothing that is not in the text.

        <text>
        \(text)
        </text>

        Reply with the notes only.
        """
    }
    static func draftRequest(notes:String,text:String)->String {
        let words=text.split(whereSeparator:\.isWhitespace).count
        return """
        \(TextStyle.humanize.prompt ?? "")
        \(TextStyle.humanize.rules)
        \(TextAction.languageRule(for:text))
        The original had \(words) words. Use fewer if you can, and not more.

        <notes>
        \(notes)
        </notes>

        You are the writer: an "I" or "me" in the notes is you, and "you" is the reader. Never speak about the writer as "he", "she", "they" or by a job title.
        Every "it" and "this" must point to the thing named just before it. If it could mean something else, use the name again.
        Use a new paragraph for each new thought. Reply with the finished text only. Do not mention the notes.
        """
    }
    static func secondRequest(notes:String,phrases:[String],text:String)->String {
        draftRequest(notes:notes,text:text)+"""


        An earlier version was only a light edit of the original. This one must be built differently:
        - Open with another thought than the first line of the original did, for example what the reader gains or what you ask of them, if it still makes sense there.
        - Put the thoughts in another order where the facts allow it. Steps that must follow each other stay in order, but they can come later or inside a sentence.
        - Say each thing the way you would tell it to a friend across the table, not the way it was written.
        - Do not use these phrases again. Only exact names, button names and quoted words in them may stay:
        \(phrases.map { "  - "+$0 }.joined(separator:"\n"))
        """
    }
    static func checkRequest(draft:String,text:String)->String {
        let missing=missing(from:draft,in:text)
        return """
        The draft is a free new version of the text. Its order, build and wording are different on purpose. Compare only the content. List a problem only when a reader of the draft would know something wrong, or would miss something they need:
        - a fact, name, number, date, link, reason, request, condition or real doubt that is missing or wrong
        - something that the text does not say
        - "I", "me" or "you" of the text that became another person
        - a word such as "it" that points to the wrong thing
        - a mistake in grammar or spelling
        These are not problems: other words for the same thing, a slogan, a contrast, praise, a polite phrase, an introduction or a repetition that is gone.\(missing.isEmpty ? "":"\nLook at these with care. They are in the text but not in the draft: "+missing.joined(separator:", "))
        If there is no problem, reply with the one word \(complete) and nothing else.
        If there is, reply with one short line for each, starting with "- add:", "- remove:" or "- change:", that names the fact in a few bare words. Do not quote sentences of the text and do not write the draft again.

        <text>
        \(text)
        </text>

        <draft>
        \(draft)
        </draft>
        """
    }
    static func repairRequest(draft:String,problems:String,text:String)->String {
        """
        Repair the draft. Fix only the problems in the list, where they fit best, in the same plain voice, and leave every other sentence as it is. Do not add anything else.
        The list is for you, not for the reader. Write the sentence as if it had been right from the start: no trace of the mistake, no "not X", no explanation.
        \(TextAction.languageRule(for:text))

        <notes>
        \(problems)
        </notes>

        <draft>
        \(draft)
        </draft>

        Reply with the full repaired text only.
        """
    }
    /// How much wording may come from the original before Humanize tries again. Good rewrites copy 0.02 to 0.3.
    static let copyLimit=0.35
    private static let run=4
    private static func words(_ text:String)->[(word:String,range:Range<String.Index>)] {
        var all:[(String,Range<String.Index>)]=[]
        text.enumerateSubstrings(in:text.startIndex...,options:.byWords) { word,range,_,_ in if let word { all.append((word.lowercased().replacingOccurrences(of:"’",with:"'"),range)) } }
        return all
    }
    /// The share of the draft's runs of four words that are also in the original, 0 to 1. Zero for a
    /// very short text, where every version must look alike.
    static func copied(_ draft:String,from text:String)->Double {
        let old=words(text).map(\.word),new=words(draft).map(\.word)
        guard old.count>=20,new.count>=run*2 else { return 0 }
        let known=Set((0...old.count-run).map { old[$0..<$0+run].joined(separator:" ") }),count=new.count-run+1
        return Double((0..<count).filter { known.contains(new[$0..<$0+run].joined(separator:" ")) }.count)/Double(count)
    }
    /// The longest pieces of the draft that are word for word in the original.
    static func sharedPhrases(_ draft:String,with text:String)->[String] {
        let old=words(text).map(\.word),new=words(draft)
        guard old.count>=run,new.count>=run else { return [] }
        let known=Set((0...old.count-run).map { old[$0..<$0+run].joined(separator:" ") })
        var phrases:[String]=[],start:Int?,end=0
        for index in 0...new.count-run {
            if known.contains(new[index..<index+run].map(\.word).joined(separator:" ")) { if start == nil { start=index };end=index+run-1 }
            else if let first=start,index>end { phrases.append(String(draft[new[first].range.lowerBound..<new[end].range.upperBound]));start=nil }
        }
        if let first=start { phrases.append(String(draft[new[first].range.lowerBound..<new[end].range.upperBound])) }
        return phrases.map { $0.replacingOccurrences(of:"\n",with:" ") }
    }
    /// Links, addresses and numbers of the text that the draft does not have, each once.
    static func missing(from draft:String,in text:String)->[String] {
        guard let pattern=try? NSRegularExpression(pattern:#"https?://[^\s<>"]*[^\s<>".,;:!?)]|[\w.+-]+@[\w-]+(?:\.[\w-]+)+|\d+(?:[.,:/]\d+)*"#) else { return [] }
        func found(_ value:String)->[String] {
            pattern.matches(in:value,range:NSRange(value.startIndex...,in:value)).compactMap { Range($0.range,in:value).map { String(value[$0]) } }
        }
        let kept=Set(found(draft));var seen=Set<String>()
        return found(text).filter { !kept.contains($0) && seen.insert($0).inserted }
    }
}
