import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Most PDFs already hold their words. Nar takes them from the file, which is exact and quick. A quick look at the page
/// picture confirms them first, because a hidden text layer can be wrong. What is left on the page without them, such
/// as a logo or a screenshot, is read with care. A scan is read from its picture as before.
extension TextReaderEngine {
    static func readPage(_ page: PDFPage, name: String, number: Int, accurate: Bool, token: CancellationToken) throws -> TextPage {
        try token.check()
        let box = page.bounds(for: .cropBox)
        let size = abs(page.rotation) % 180 == 90 ? CGSize(width: box.height, height: box.width) : box.size
        let scale = min(3, 4096 / max(size.width, size.height))
        let thumbnail = page.thumbnail(of: NSSize(width: max(1, size.width * scale), height: max(1, size.height * scale)), for: .cropBox)
        guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw NarError.failed("Could not render PDF page \(number).") }
        var result: TextPage
        if let own = try ownLines(page, size: size, image: image, token: token) {
            let codes = (try? scanCodes(image, flattened: onWhite(image), accurate: accurate, token: token)) ?? []
            let pictured = accurate ? try picturedLines(image, own: own, token: token) : []
            result = textPage(image, name: name, page: number, lines: own + pictured, codes: codes)
        } else {
            result = try readImage(image, name: name, page: number, accurate: accurate, token: token)
        }
        try token.check()
        result.image = compact(image)
        return result
    }

    /// The words of the PDF itself, or nil when the picture shows something else.
    private static func ownLines(_ page: PDFPage, size: CGSize, image: CGImage, token: CancellationToken) throws -> [TextLine]? {
        guard try !isScan(page, token: token) else { return nil }
        guard let text = page.string, text.filter({ $0.isLetter || $0.isNumber }).count >= 20 else { return nil }
        let lines = try embeddedLines(page, size: size, token: token)
        guard !lines.isEmpty, let seen = try? recognize(onWhite(image), accurate: false) else { return nil }
        return confirms(seen, lines) ? lines : nil
    }

    /// One picture fills the page. Its hidden text, if any, comes from another reader and is often poorer than Nar's own read.
    private static func isScan(_ page: PDFPage, token: CancellationToken) throws -> Bool {
        let box = page.bounds(for: .cropBox)
        return try PDFPlacedImages.regions(page, token: token).contains { $0.width * $0.height > box.width * box.height * 0.8 }
    }

    /// Words with their place, joined to lines. A wide gap starts a new line, so columns and table cells stay apart.
    static func embeddedLines(_ page: PDFPage, size: CGSize, token: CancellationToken) throws -> [TextLine] {
        guard let text = page.string as NSString?, size.width > 0, size.height > 0 else { return [] }
        let transform = page.transform(for: .cropBox)
        var lines: [TextLine] = [], words: [String] = [], area = CGRect.null, last = CGRect.null
        func finish() {
            if !words.isEmpty {
                lines.append(TextLine(text: words.joined(separator: " "),
                                      box: CGRect(x: area.minX / size.width, y: 1 - area.maxY / size.height,
                                                  width: area.width / size.width, height: area.height / size.height)))
            }
            words = []; area = .null; last = .null
        }
        let pattern = try NSRegularExpression(pattern: #"\S+"#)
        var end = 0
        let visible = CGRect(origin: .zero, size: size)
        for (index, match) in pattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)).enumerated() {
            if index % 128 == 0 { try token.check() }
            let gap = text.substring(with: NSRange(location: end, length: match.range.location - end))
            end = NSMaxRange(match.range)
            guard let selection = page.selection(for: match.range) else { continue }
            let rect = selection.bounds(for: page).applying(transform).standardized
            guard !rect.isNull, !rect.isInfinite, rect.width > 0, rect.height > 0,
                  visible.contains(CGPoint(x: rect.midX, y: rect.midY)) else { continue }
            if !last.isNull {
                let height = min(last.height, rect.height), space = rect.minX - last.maxX
                if gap.contains(where: \.isNewline) || abs(rect.midY - last.midY) > height * 0.5 || space > height * 1.2 || space < -height { finish() }
            }
            words.append(text.substring(with: match.range)); area = area.union(rect); last = rect
        }
        finish()
        return lines
    }

    /// `seen` is a quick, rough read of the picture. Where the file has text, it must find the same words.
    static func confirms(_ seen: [TextLine], _ own: [TextLine]) -> Bool {
        func words(_ lines: [TextLine]) -> [String] {
            lines.flatMap { $0.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber } }
                .filter { $0.count >= 4 }.map(String.init)
        }
        let known = Set(words(own)), found = words(seen.filter { line in own.contains { shares($0.box, line.box) } })
        guard !found.isEmpty, Double(found.filter(known.contains).count) >= Double(found.count) * 0.6 else { return false }
        // Text in the file that nobody can see, such as white on white, is not on the page.
        let shown = own.filter { line in seen.contains { shares($0.box, line.box) } }.count
        return Double(shown) >= Double(own.count) * 0.6
    }

    private static func shares(_ a: CGRect, _ b: CGRect) -> Bool {
        let both = a.intersection(b)
        return !both.isNull && both.width * both.height > min(a.width * a.height, b.width * b.height) * 0.3
    }

    /// Words that are part of a picture on the page: the page without its own text, read from the picture.
    private static func picturedLines(_ image: CGImage, own: [TextLine], token: CancellationToken) throws -> [TextLine] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard let rest = without(own, onWhite(image)), hasInk(rest) else { return [] }
        try token.check()
        let first = try recognize(rest, accurate: true).filter { $0.text.contains { $0.isLetter || $0.isNumber } }
        guard !first.isEmpty else { return [] }
        let area = first.reduce(CGRect.null) { $0.union($1.box.insetBy(dx: -$1.box.height, dy: -$1.box.height)) }
        let rect = CGRect(x: area.minX * width, y: area.minY * height, width: area.width * width, height: area.height * height)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard let part = rest.cropping(to: rect) else { return first }
        return try readImage(part, name: "", page: nil, accurate: true, token: token).lines.map { line in
            TextLine(text: line.text, box: CGRect(x: (rect.minX + line.box.minX * rect.width) / width,
                                                  y: (rect.minY + line.box.minY * rect.height) / height,
                                                  width: line.box.width * rect.width / width,
                                                  height: line.box.height * rect.height / height),
                     confidence: line.confidence)
        }
    }

    /// The page with its own text painted over.
    private static func without(_ lines: [TextLine], _ image: CGImage) -> CGImage? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        for line in lines {
            let edge = line.box.height * height * 0.15
            canvas.fill(CGRect(x: line.box.minX * width, y: (1 - line.box.maxY) * height, width: line.box.width * width,
                               height: line.box.height * height).insetBy(dx: -edge, dy: -edge))
        }
        return canvas.makeImage()
    }

    /// False for an empty page, so a page of plain text needs no careful read at all.
    static func hasInk(_ image: CGImage) -> Bool {
        let width = max(1, image.width / 4), height = max(1, image.height / 4)
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let canvas = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            canvas.interpolationQuality = .medium
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return !drawn || pixels.reduce(0) { $0 + ($1 < 235 ? 1 : 0) } > 12
    }

    /// Keeps a page picture small in memory: it is opened again only when it is drawn.
    static func compact(_ image: CGImage) -> CGImage {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return image }
        CGImageDestinationAddImage(destination, onWhite(image), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(data, [kCGImageSourceShouldCache: false] as CFDictionary),
              let small = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              small.width == image.width, small.height == image.height else { return image }
        return small
    }
}
