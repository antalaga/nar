import CoreImage
import Vision

/// Vision misses small words in a large picture, such as signs and cards on a wall.
/// Enlarged, overlapping pieces of the picture show them.
extension TextReaderEngine {
    static func smallText(_ image: CGImage, known: [TextLine],
                          token: CancellationToken) throws -> [TextLine] {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let long = max(w, h)
        guard long >= 1500 else { return known }
        var seen: [TextLine] = []
        for (part, scale) in [(0.4, 2.0), (0.25, 3.0)] {
            let side = (long * part).rounded()
            let width = min(side, w), height = min(side, h)
            // Neighbors share at least 30 percent, so a word cut by one piece is whole in the next.
            let columns = Int(ceil((w - width) / (side * 0.7))) + 1
            let rows = Int(ceil((h - height) / (side * 0.7))) + 1
            for row in 0..<rows {
                for column in 0..<columns {
                    try token.check()
                    let rect = CGRect(x: min(CGFloat(column) * side * 0.7, w - width).rounded(),
                                      y: min(CGFloat(row) * side * 0.7, h - height).rounded(),
                                      width: width, height: height)
                    guard let piece = image.cropping(to: rect) else { continue }
                    let scaled = CIImage(cgImage: piece)
                        .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
                    guard let large = context.createCGImage(scaled, from: scaled.extent),
                          let lines = try? recognize(large, accurate: true) else { continue }
                    for line in lines {
                        let box = line.box
                        // Skip a word that the edge of this piece cuts through.
                        if box.minX < 0.005 && rect.minX > 0 || box.maxX > 0.995 && rect.maxX < w
                            || box.minY < 0.005 && rect.minY > 0 || box.maxY > 0.995 && rect.maxY < h { continue }
                        seen.append(TextLine(text: line.text, box: CGRect(
                            x: (rect.minX + box.minX * width) / w, y: (rect.minY + box.minY * height) / h,
                            width: box.width * width / w, height: box.height * height / h),
                            confidence: line.confidence))
                    }
                }
            }
        }
        return adding(seen, to: known)
    }

    /// Adds only words that are new and reliable: read twice, or long and read with full confidence.
    static func adding(_ found: [TextLine], to known: [TextLine]) -> [TextLine] {
        func samePlace(_ a: CGRect, _ b: CGRect) -> Bool {
            let shared = a.intersection(b)
            return !shared.isNull
                && shared.width * shared.height > min(a.width * a.height, b.width * b.height) * 0.3
        }
        let votes = Dictionary(grouping: found, by: \.text).mapValues(\.count)
        let best = found.sorted {
            (votes[$0.text] ?? 0, $0.confidence, $0.text.count) > (votes[$1.text] ?? 0, $1.confidence, $1.text.count)
        }
        // M.! and the like: a mark that Vision is not sure of is not a word.
        var result = known.filter { $0.confidence >= 1 || $0.text.filter { $0.isLetter || $0.isNumber }.count >= 2 }
        // A line the pieces never confirm gives way to what they read there twice: two stacked
        // words that were glued into one, or the same words with a lost letter.
        let sure = best.filter { (votes[$0.text] ?? 0) >= 2 && $0.confidence >= 1 && $0.text.filter(\.isLetter).count >= 4 }
        for old in result where votes[old.text] == nil {
            var inside: [TextLine] = []
            for line in sure where samePlace(line.box, old.box) && !inside.contains(where: { samePlace($0.box, line.box) }) {
                inside.append(line)
            }
            guard inside.count >= 2 || inside.first.map({ $0.text.count > old.text.count && $0.text.contains(old.text) }) == true
            else { continue }
            result.removeAll { $0.id == old.id }
            result += inside
        }
        // A line cut short by one letter needs only one sure reading with that letter: "HE ROAD".
        for index in result.indices where votes[result[index].text] == nil {
            let old = result[index]
            if let whole = best.first(where: {
                $0.confidence >= 1 && $0.text.count == old.text.count + 1 && samePlace($0.box, old.box)
                    && ($0.text.dropFirst() == old.text && $0.text.first?.isLetter == true
                        || $0.text.dropLast() == old.text && $0.text.last?.isLetter == true)
            }) { result[index] = TextLine(text: whole.text, box: whole.box, confidence: whole.confidence) }
        }
        // The enlarged pieces can correct one wrong letter, such as "rete" for "Pete".
        for index in result.indices {
            let old = result[index]
            if let better = best.first(where: {
                (votes[$0.text] ?? 0) >= 2 && $0.confidence >= 1 && samePlace($0.box, old.box)
                    && oneLetterApart($0.text, old.text)
            }) { result[index] = TextLine(text: better.text, box: old.box, confidence: better.confidence) }
        }
        for line in best where !result.contains(where: { samePlace($0.box, line.box) }) {
            let letters = line.text.filter(\.isLetter).count
            let twice = (votes[line.text] ?? 0) >= 2 && line.confidence >= 0.5 && letters >= 4
            if twice || (line.confidence >= 1 && letters >= 6) { result.append(line) }
        }
        return result
    }

    /// Accents do not count, so the full read keeps its "É".
    private static func oneLetterApart(_ a: String, _ b: String) -> Bool {
        let first = Array(a.folding(options: .diacriticInsensitive, locale: nil))
        let second = Array(b.folding(options: .diacriticInsensitive, locale: nil))
        return first.count == second.count && zip(first, second).filter { $0 != $1 }.count == 1
    }
}
