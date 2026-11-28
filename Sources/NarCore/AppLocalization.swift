import Foundation

/// UI copy only. File names, document contents, identifiers and export parameters stay verbatim.
public enum AppLocalization {
    public static let supportedLanguages = ["en"]
    public static func normalizedLanguage(_ value: String?) -> String { supportedLanguages.contains(value ?? "") ? value! : "en" }
    public static func matches(_ source:String,query:String,language:String)->Bool {
        let locale=Locale(identifier:normalizedLanguage(language))
        // Pasted queries keep stray spaces; a blank query filters nothing, like an empty one.
        let needle=query.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !needle.isEmpty else { return true }
        // File URLs return decomposed names (é = e + U+0301), so compare composed text,
        // with and without the locale's own lowercasing.
        return [source,text(source,language:language)].contains { value in
            let haystack=value.precomposedStringWithCanonicalMapping
            return haystack.range(of:needle,options:[.caseInsensitive,.diacriticInsensitive],locale:locale) != nil
                || haystack.lowercased(with:locale).range(of:needle.lowercased(with:locale),options:[.diacriticInsensitive],locale:locale) != nil
        }
    }
    /// Source-to-translation table; Nar is English only, so every table is empty.
    public static func catalog(for language: String) -> [String: String] { [:] }
    /// Upper case for UI copy, following the language's own rules.
    public static func uppercased(_ value:String, language:String) -> String { value.uppercased(with:Locale(identifier:"en_US_POSIX")) }
    // A placeholder at the very start or end of a key that touches a word ("{0} files", "Convert to {0}")
    // stands for one token such as a count, format or version, so it may not capture text with spaces.
    private static func wordBound(_ key: String, token: String) -> Bool {
        if key.hasPrefix(token), key.dropFirst(token.count).range(of:#"^ \p{L}"#, options:.regularExpression) != nil { return true }
        if key.hasSuffix(token), key.dropLast(token.count).range(of:#"\p{L} $"#, options:.regularExpression) != nil { return true }
        return false
    }
    private struct Template {
        let expression: NSRegularExpression
        let replacement: String
    }
    private struct Table {
        let entries: [String: String]
        let uppercase: [String: String]
        let templates: [Template]
        init(language: String) {
            entries = AppLocalization.catalog(for: language)
            uppercase = Dictionary(entries.filter { !$0.key.contains("{0}") }.map {
                ($0.key.uppercased(with: Locale(identifier:"en_US_POSIX")), AppLocalization.uppercased($0.value, language:language))
            }, uniquingKeysWith: { first, _ in first })
            templates = entries.filter { $0.key.contains("{0}") }.sorted { $0.key.count > $1.key.count }.compactMap { source, target in
                var pattern = NSRegularExpression.escapedPattern(for: source)
                for index in 0..<10 { pattern = pattern.replacingOccurrences(of: NSRegularExpression.escapedPattern(for:"{\(index)}"), with: AppLocalization.wordBound(source, token:"{\(index)}") ? #"(\S+?)"# : "(.*?)") }
                guard let expression = try? NSRegularExpression(pattern:"^"+pattern+"$",options:[.dotMatchesLineSeparators]) else { return nil }
                return Template(expression:expression,replacement:target)
            }
        }
    }
    private static let tables: [String: Table] = Dictionary(uniqueKeysWithValues: supportedLanguages.filter { $0 != "en" }.map { ($0, Table(language: $0)) })
    public static func text(_ source: String, language: String) -> String {
        guard let table = tables[normalizedLanguage(language)] else { return source }
        if let value = table.entries[source] ?? table.uppercase[source] { return value }
        guard source.count<16_384 else { return source }
        // Window titles: translate the title, keep the app suffix ("Convert to JPG · Nar").
        let suffix = " · Nar"
        if source.count > suffix.count, source.hasSuffix(suffix) { return text(String(source.dropLast(suffix.count)), language: language) + suffix }
        // Batch status lines: "File 2 of 5 · <status>" (ConversionEngine.run). A template capture is never translated,
        // so translate the prefix and the status separately.
        if let prefix = source.range(of: #"^File [0-9]+ of [0-9]+ · "#, options: .regularExpression) {
            return text(String(source[..<prefix.upperBound].dropLast(3)), language: language) + " · " + text(String(source[prefix.upperBound...]), language: language)
        }
        return templateText(source, table: table) ?? fileMessage(source, language: language, table: table) ?? source
    }
    /// Batch errors name the failed input first: "<file name>: <message>" (ImageEngine.tool). Translate the message and
    /// keep the name verbatim. The name ends in its extension but may itself contain ": ", so only the last ": " that
    /// follows an extension is the boundary, and the whole rest must be a catalog message. Nothing left of that boundary
    /// is ever translated, and copy without an extension before ": " ("Original size: …") is unaffected.
    private static func fileMessage(_ source: String, language: String, table: Table) -> String? {
        var end = source.endIndex
        while let separator = source.range(of: ": ", options: .backwards, range: source.startIndex..<end) {
            let name = String(source[..<separator.lowerBound])
            guard name.range(of: #"\.[\p{L}\p{N}]{0,9}\p{L}[\p{L}\p{N}]{0,9}$"#, options: .regularExpression) != nil else { end = separator.lowerBound; continue }
            let message = String(source[separator.upperBound...])
            guard let value = table.entries[message] ?? templateText(message, table: table) else { return nil }
            return name + (normalizedLanguage(language) == "fr" ? "\u{00A0}: " : ": ") + value
        }
        return nil
    }
    private static func templateText(_ source: String, table: Table) -> String? {
        for template in table.templates {
            guard let match = template.expression.firstMatch(in:source,range:NSRange(source.startIndex...,in:source)) else { continue }
            let marker = try! NSRegularExpression(pattern:#"\{([0-9])\}"#)
            var result=template.replacement
            for token in marker.matches(in:template.replacement,range:NSRange(template.replacement.startIndex...,in:template.replacement)).reversed() {
                guard let indexRange=Range(token.range(at:1),in:template.replacement),let index=Int(template.replacement[indexRange]),
                      index+1<match.numberOfRanges,let valueRange=Range(match.range(at:index+1),in:source),
                      let replacementRange=Range(token.range,in:result) else { continue }
                result.replaceSubrange(replacementRange,with:source[valueRange])
            }
            return result
        }
        return nil
    }
}
