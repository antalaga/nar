import Foundation

/// The words that differ between a text and its corrected version, in reading order.
public struct TextChanges:Sendable,Equatable {
    public struct Part:Sendable,Equatable {
        /// `kept` is in both texts. A change has the old words, the new words, or both.
        public var kept="",removed="",added=""
        public var isChange:Bool { !removed.isEmpty || !added.isEmpty }
    }
    public private(set) var parts:[Part]=[]
    public var count:Int { parts.filter(\.isChange).count }
    /// Most of the text is new, so marks would only make it hard to read.
    public private(set) var isRewrite=false

    /// Nil for a very long text, where the comparison takes too long.
    public init?(from old:String,to new:String,limit:Int=8000) {
        let a=Self.tokens(old),b=Self.tokens(new)
        guard a.count<=limit,b.count<=limit else { return nil }
        var removed=Set<Int>(),added=Set<Int>()
        for change in b.difference(from:a) {
            switch change { case .remove(let offset,_,_):removed.insert(offset);case .insert(let offset,_,_):added.insert(offset) }
        }
        var i=0,j=0
        while i<a.count || j<b.count {
            if i<a.count,removed.contains(i) { change { $0.removed+=a[i] };i+=1 }
            else if j<b.count,added.contains(j) { change { $0.added+=b[j] };j+=1 }
            else { keep(b[j]);i+=1;j+=1 }
        }
        joinNeighbours()
        let words=a.filter(Self.isWord).count
        isRewrite=words>0 && Double(removed.filter { Self.isWord(a[$0]) }.count)/Double(words)>0.5
    }
    private mutating func change(_ edit:(inout Part)->Void) {
        if parts.last?.isChange != true { parts.append(Part()) }
        edit(&parts[parts.count-1])
    }
    private mutating func keep(_ text:String) {
        if parts.last.map({ !$0.isChange }) == true { parts[parts.count-1].kept+=text } else { parts.append(Part(kept:text)) }
    }
    /// Two changed words with only a space between them read as one change.
    private mutating func joinNeighbours() {
        var joined:[Part]=[]
        for part in parts {
            if part.isChange,joined.count>1,let gap=joined.last,!gap.isChange,gap.kept.allSatisfy({ $0 == " " }) {
                joined.removeLast()
                joined[joined.count-1].removed+=gap.kept+part.removed
                joined[joined.count-1].added+=gap.kept+part.added
            } else { joined.append(part) }
        }
        parts=joined
    }
    private static func isWord(_ token:String)->Bool { token.first.map { $0.isLetter || $0.isNumber } ?? false }
    /// Words, runs of the same kind of space, and single signs. An apostrophe inside a word stays in the word.
    static func tokens(_ text:String)->[String] {
        var result:[String]=[],word=""
        let characters=Array(text)
        for (index,character) in characters.enumerated() {
            let next=index+1<characters.count ? characters[index+1]:" "
            if character.isLetter || character.isNumber || (!word.isEmpty && "'’".contains(character) && next.isLetter) { word.append(character);continue }
            if !word.isEmpty { result.append(word);word="" }
            if character == " ",result.last?.last == " " { result[result.count-1].append(character) } else { result.append(String(character)) }
        }
        if !word.isEmpty { result.append(word) }
        return result
    }
}
