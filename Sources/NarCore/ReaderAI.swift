import CoreGraphics

/// AI Read: the AI model reads the page, or the marked part of it, instead of Vision on this Mac.
/// It can read lettering that Vision cannot, such as curved script, handwriting or worn signs.
public enum TextReaderAI {
    public static let system = """
    You read the text in pictures. Write out all the text that you can see, exactly as it is written, \
    in reading order. Keep the language and the spelling of the picture; do not translate or correct it. \
    Put each paragraph, heading or sign on its own line, with an empty line between separate parts. \
    Write each row of a table or form on one line, with a tab between its cells. \
    Write only the text: no comments, descriptions, notes or Markdown. \
    If you cannot see any text, write only: No text.
    """
    public static let request = "Write out all the text in this picture."

    /// The page, or the marked part of it, as a JPEG of at most 1568 pixels on the long side.
    /// `area` is normalized, with (0,0) at the top left.
    public static func picture(of page: TextPage, area: CGRect?) -> AIImage? {
        var image = page.image
        if let area {
            let width = CGFloat(image.width), height = CGFloat(image.height)
            let rect = CGRect(x: area.minX * width, y: area.minY * height, width: area.width * width, height: area.height * height)
                .intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
            guard rect.width >= 4, rect.height >= 4, let crop = image.cropping(to: rect) else { return nil }
            image = crop
        }
        let scale = min(1, 1568 / CGFloat(max(image.width, image.height)))
        let w = max(1, Int((CGFloat(image.width) * scale).rounded())), h = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let flat = context.makeImage(), let data = AIFileText.jpeg(flat) else { return nil }
        return AIImage(name: page.sourceName, data: data)
    }

    public static func messages(_ picture: AIImage) -> [AIChatMessage] {
        [AIChatMessage(role: .user, text: request, images: [picture])]
    }

    /// The model's answer as plain text: no code fence around it, no "No text." when there is none.
    public static func cleaned(_ answer: String) -> String {
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```"), text.hasSuffix("```"), text.count >= 6 {
            text = String(text.dropFirst(3).dropLast(3))
            if let newline = text.firstIndex(of: "\n"), !text[..<newline].contains(" ") { text = String(text[text.index(after: newline)...]) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.lowercased().trimmingCharacters(in: .punctuationCharacters) == "no text" ? "" : text
    }
}
