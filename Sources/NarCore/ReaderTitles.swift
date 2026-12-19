import AppKit
import CoreImage
import NaturalLanguage
import Vision

/// Lettering in a decorative headline can lose its last letter. A second look at the line alone
/// often offers the full word among Vision's other guesses.
extension TextReaderEngine {
    static func completeTitles(_ lines: [TextLine], in image: CGImage,
                               token: CancellationToken) throws -> [TextLine] {
        let heights = lines.map(\.box.height).sorted()
        guard !heights.isEmpty else { return lines }
        let typical = heights[heights.count / 2]
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(lines.map(\.text).joined(separator: "\n").lowercased())
        let language = recognizer.dominantLanguage?.rawValue
        var result = lines
        var left = 3
        for (index, line) in lines.enumerated() where left > 0 && line.box.height > typical * 1.4
            && line.text.count >= 4 && line.text.allSatisfy(\.isLetter) {
            left -= 1
            var guesses: [String] = []
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let box = CGRect(x: line.box.minX * w, y: line.box.minY * h,
                             width: line.box.width * w, height: line.box.height * h)
            for padding in [0.1, 0.25, 0.5] {
                for scale in [1.0, 2.0, 3.0] {
                    try token.check()
                    let rect = box.insetBy(dx: -padding * box.height * 2, dy: -padding * box.height)
                        .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
                    guard let crop = image.cropping(to: rect) else { continue }
                    let scaled = CIImage(cgImage: crop)
                        .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
                    guard let large = context.createCGImage(scaled, from: scaled.extent) else { continue }
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.automaticallyDetectsLanguage = true
                    try? VNImageRequestHandler(cgImage: large).perform([request])
                    for observation in request.results ?? [] {
                        guesses += observation.topCandidates(3).map(\.string)
                    }
                }
            }
            if let word = completion(of: line.text, from: guesses, isWord: { isWord($0, language: language) }) {
                result[index] = TextLine(text: word, box: line.box, confidence: line.confidence)
            }
        }
        return result
    }

    /// The guess that adds one letter to `text`, was seen at least twice and is a real word.
    static func completion(of text: String, from guesses: [String], isWord: (String) -> Bool) -> String? {
        var votes: [String: Int] = [:]
        for guess in guesses where guess.count == text.count + 1 && guess.hasPrefix(text)
            && guess.last?.isLetter == true { votes[guess, default: 0] += 1 }
        return votes.filter { $0.value >= 2 && isWord($0.key) }
            .max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Lettering that the edge of the picture cuts, or shows mirrored, reads as no word at all.
    static func withoutEdgeNonsense(_ lines: [TextLine], isWord: (String) -> Bool) -> [TextLine] {
        lines.filter { line in
            let box = line.box
            guard box.minX < 0.008 || box.minY < 0.008 || box.maxX > 0.992 || box.maxY > 0.992 else { return true }
            guard line.confidence >= 0.5 else { return false }
            return line.text.split { !$0.isLetter }.contains { $0.count >= 3 && isWord(String($0)) }
                || !detectedItems(in: line.text).isEmpty
        }
    }

    static func withoutEdgeNonsense(_ lines: [TextLine]) -> [TextLine] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(lines.map(\.text).joined(separator: "\n").lowercased())
        let language = recognizer.dominantLanguage?.rawValue
        return withoutEdgeNonsense(lines) { isWord($0, language: language) }
    }

    private static func isWord(_ word: String, language: String?) -> Bool {
        let checker = NSSpellChecker.shared
        guard let language, checker.availableLanguages.contains(where: { $0.hasPrefix(language) }) else { return false }
        // All capitals are skipped by the checker, so ask about the capitalized word.
        let missed = checker.checkSpelling(of: word.capitalized, startingAt: 0, language: language,
                                           wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return missed.location == NSNotFound
    }
}
