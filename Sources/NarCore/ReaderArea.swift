import CoreGraphics
import NaturalLanguage
import Vision

/// Reads one part of a page that the person marks: a sign in a street photo, a label on a box.
/// Only that part is read, so nothing else on the picture adds stray words. The part is enlarged,
/// and slanted text is also read turned near level at several angles; the read with the most real words wins.
extension TextReaderEngine {
    /// `area` is normalized, with (0,0) at the top left of the page. The result has the page's
    /// image, the lines found in the area in page coordinates, and the findings in the area.
    public static func readArea(_ area: CGRect, of page: TextPage, token: CancellationToken = .init()) throws -> TextPage {
        let image = page.image
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let rect = CGRect(x: area.minX * width, y: area.minY * height, width: area.width * width, height: area.height * height)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
        var lines: [TextLine] = []
        if rect.width >= 8, rect.height >= 8, let crop = image.cropping(to: rect) {
            let flat = onWhite(crop)
            // Vision reads best when the text is a good size; a small part becomes up to four times larger.
            let scale = min(4, max(1, 1800 / CGFloat(max(crop.width, crop.height))))
            try token.check()
            let first = try readTurned(flat, scale: scale, angle: 0)
            var reads = [first.lines]
            if abs(first.slant) >= 3 * .pi / 180 {
                // Vision gives slightly different words at each angle, and curved lettering
                // often reads best a little less turned than its slant: try every 2 degrees.
                for offset in stride(from: -14.0, through: 6, by: 2) {
                    try token.check()
                    reads.append(try readTurned(flat, scale: scale, angle: -first.slant + offset * .pi / 180).lines)
                }
            }
            lines = mostWords(reads).map { line in
                TextLine(text: line.text, box: CGRect(x: (rect.minX + line.box.minX * rect.width) / width,
                                                      y: (rect.minY + line.box.minY * rect.height) / height,
                                                      width: line.box.width * rect.width / width,
                                                      height: line.box.height * rect.height / height),
                         confidence: line.confidence)
            }
        }
        try token.check()
        let marked = CGRect(x: rect.minX / width, y: rect.minY / height, width: rect.width / width, height: rect.height / height)
        var findings = page.codes.filter { $0.box?.intersects(marked) == true }
        var seen = Set<String>()
        findings += detectedItems(in: lines.map(\.text).joined(separator: "\n")).filter {
            seen.insert($0.kind.rawValue + ":" + $0.value.lowercased()).inserted
        }
        return TextPage(sourceName: page.sourceName, page: page.page, image: image, lines: lines, findings: findings)
    }

    /// Reads the image enlarged by `scale` and turned by `angle` (radians, counterclockwise).
    /// Boxes come back normalized to the unturned image, top left (0,0). `slant` is the angle of
    /// the text that Vision saw, weighted by line length.
    static func readTurned(_ image: CGImage, scale: CGFloat, angle: CGFloat) throws -> (lines: [TextLine], slant: CGFloat) {
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        let canvasWidth = (abs(w * cos(angle)) + abs(h * sin(angle))).rounded(.up)
        let canvasHeight = (abs(w * sin(angle)) + abs(h * cos(angle))).rounded(.up)
        guard let context = CGContext(data: nil, width: Int(canvasWidth), height: Int(canvasHeight), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return ([], 0) }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
        context.interpolationQuality = .high
        let turn = CGAffineTransform(translationX: canvasWidth / 2, y: canvasHeight / 2)
            .rotated(by: angle).translatedBy(x: -w / 2, y: -h / 2)
        context.concatenate(turn)
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let canvas = context.makeImage() else { return ([], 0) }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: canvas).perform([request])
        let back = turn.inverted()
        var lines: [TextLine] = []
        var slant: CGFloat = 0, weight: CGFloat = 0
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first,
                  !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let corners = [observation.topLeft, observation.topRight, observation.bottomLeft, observation.bottomRight].map {
                CGPoint(x: $0.x * canvasWidth, y: $0.y * canvasHeight).applying(back)
            }
            let xs = corners.map { min(1, max(0, $0.x / w)) }, ys = corners.map { min(1, max(0, 1 - $0.y / h)) }
            let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            guard box.width > 0, box.height > 0 else { continue }
            lines.append(TextLine(text: candidate.string, box: box, confidence: candidate.confidence))
            let dx = (observation.topRight.x - observation.topLeft.x) * canvasWidth
            let dy = (observation.topRight.y - observation.topLeft.y) * canvasHeight
            let length = (dx * dx + dy * dy).squareRoot()
            slant += atan2(dy, dx) * length
            weight += length
        }
        return (lines, weight > 0 ? slant / weight : 0)
    }

    /// The read with the most letters in real words. Letters that make no known word count less.
    static func mostWords(_ reads: [[TextLine]]) -> [TextLine] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(reads.flatMap { $0.map(\.text) }.joined(separator: "\n").lowercased())
        let language = recognizer.dominantLanguage?.rawValue
        return mostWords(reads) { isWord($0, language: language) }
    }

    static func mostWords(_ reads: [[TextLine]], isWord: (String) -> Bool) -> [TextLine] {
        func score(_ lines: [TextLine]) -> Double {
            lines.reduce(0) { total, line in
                let words = line.text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
                let letters = words.reduce(0.0) { $0 + Double($1.count) * ($1.count >= 3 && isWord($1) ? 1 : 0.35) }
                return total + Double(line.confidence) * letters
            }
        }
        return reads.enumerated().max { a, b in (score(a.element), -a.offset) < (score(b.element), -b.offset) }?.element ?? []
    }
}
