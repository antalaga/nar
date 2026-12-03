import Foundation

/// A Nar action the AI suggests. Nar shows it as a button; nothing runs until the user clicks it.
public struct AIActionSuggestion:Sendable,Equatable,Identifiable {
    public enum Kind:String,Sendable,CaseIterable { case convert,tool,rename,reveal,copyPath,float,move,airDrop,terminal }
    public var kind:Kind
    /// Names as Nar listed them to the AI. Empty means every selected item.
    public var files:[String]
    public var format:String?
    public var tool:ToolKind?
    public var name:String?
    public var id:String { [kind.rawValue,format ?? "",tool?.rawValue ?? "",name ?? "",files.joined(separator:"|")].joined(separator:"·") }
    public init(kind:Kind,files:[String]=[],format:String?=nil,tool:ToolKind?=nil,name:String?=nil) {
        self.kind=kind;self.files=files;self.format=format;self.tool=tool;self.name=name
    }
}

public enum AIActionParser {
    static let open="<nar-action>",close="</nar-action>"

    /// Splits an answer into the text to show and the actions it suggests.
    /// While an answer streams, an unfinished tag at the end is hidden too.
    public static func split(_ text:String) -> (text:String,actions:[AIActionSuggestion]) {
        var shown="",actions:[AIActionSuggestion]=[]
        var rest=Substring(text)
        while let start=rest.range(of:open) {
            shown+=rest[..<start.lowerBound]
            let after=rest[start.upperBound...]
            guard let end=after.range(of:close) else { rest="";break }
            if let action=parse(String(after[..<end.lowerBound])),!actions.contains(action) { actions.append(action) }
            rest=after[end.upperBound...]
            // A tag on its own line takes its line break with it.
            if rest.hasPrefix("\n"),shown.isEmpty || shown.hasSuffix("\n") { rest=rest.dropFirst() }
        }
        shown+=rest
        // Hide a tag that has only started to arrive ("<nar-ac").
        if let last=shown.lastIndex(of:"<") {
            let tail=shown[last...]
            if tail.count<open.count,open.hasPrefix(tail) { shown=String(shown[..<last]) }
        }
        // Drop empty fences and blank lines a removed tag leaves behind.
        let lines=shown.components(separatedBy:"\n")
        var cleaned:[String]=[]
        for line in lines {
            if line.trimmingCharacters(in:.whitespaces).isEmpty,cleaned.last?.trimmingCharacters(in:.whitespaces).isEmpty ?? true { continue }
            cleaned.append(line)
        }
        let result=cleaned.joined(separator:"\n").replacingOccurrences(of:"```\n```",with:"").trimmingCharacters(in:.whitespacesAndNewlines)
        return (result,actions)
    }

    static func parse(_ json:String) -> AIActionSuggestion? {
        guard let data=json.trimmingCharacters(in:.whitespacesAndNewlines).data(using:.utf8),
              let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let raw=object["action"] as? String,let kind=AIActionSuggestion.Kind(rawValue:raw) else { return nil }
        var files=(object["files"] as? [String]) ?? []
        if let file=object["file"] as? String { files.append(file) }
        files=files.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var action=AIActionSuggestion(kind:kind,files:files)
        switch kind {
        case .convert:
            guard let format=(object["format"] as? String)?.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:". ")),!format.isEmpty else { return nil }
            action.format=format
        case .tool:
            guard let tool=(object["tool"] as? String).flatMap(ToolKind.init(rawValue:)) else { return nil }
            action.tool=tool
        case .rename:
            guard files.count == 1,let name=(object["name"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),!name.isEmpty else { return nil }
            action.name=name
        default:break
        }
        return action
    }

    /// A safe new file name: no folders, keeps the old extension when the AI left it out.
    public static func renamedName(_ proposed:String,original:URL) -> String? {
        let name=proposed.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,!name.contains("/"),!name.contains(":"),!name.hasPrefix("."),name != "..",name.count<=255 else { return nil }
        let ext=original.pathExtension
        if ext.isEmpty || (name as NSString).pathExtension.lowercased() == ext.lowercased() { return name }
        let isFolder=(try? original.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) ?? false
        return isFolder ? name : name+"."+ext
    }
}
