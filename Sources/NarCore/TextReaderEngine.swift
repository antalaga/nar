import Foundation
import AppKit
import PDFKit
import Vision
import CoreImage

/// One line of text that Vision read, with its place on the page.
public struct TextLine:Sendable,Identifiable,Equatable {
    public var id=UUID()
    public let text:String
    /// Normalized, with (0,0) at the top left of the page.
    public let box:CGRect
    var confidence: Float = 1
}

/// Lines that belong together on the page, such as a headline, a paragraph or a row of a form.
public struct TextBlock: Sendable, Identifiable {
    public enum Size: Sendable { case title, heading, body }
    public var lines: [TextLine]
    /// How large the text is compared with most of the page.
    public var size = Size.body
    /// A row of a form or table, such as a label and its value. Its lines are cells.
    public var isRow = false
    public var id: UUID { lines[0].id }
    /// The lines as running text; a word broken at the end of a line joins without its hyphen.
    /// The cells of a row are separated by a tab, so that they paste into columns.
    public var text: String {
        if isRow { return cells.joined(separator: "\t") }
        return lines.dropFirst().reduce(lines[0].text) { result, line in
            result.hasSuffix("-") && line.text.first?.isLowercase == true
                ? String(result.dropLast()) + line.text : result + " " + line.text
        }
    }
    /// The parts of a row, left to right. Parts that Vision read apart, close together, are one cell.
    public var cells: [String] {
        var result: [(text: String, end: CGFloat, height: CGFloat)] = []
        for line in lines.sorted(by: { $0.box.minX < $1.box.minX }) {
            if let last = result.last, line.box.minX - last.end < min(last.height, line.box.height) {
                result[result.count - 1] = (last.text + " " + line.text, line.box.maxX, line.box.height)
            } else {
                result.append((line.text, line.box.maxX, line.box.height))
            }
        }
        return result.map(\.text)
    }
}

/// Something in the text or a code that the person can act on.
public struct TextFinding:Sendable,Identifiable,Equatable {
    public enum Kind:String,Sendable { case code,link,email,phone }
    public var id=UUID()
    public let kind:Kind
    public let value:String
    /// The code type for a code ("QR", "EAN-13"); nil for the others.
    public let detail:String?
    public internal(set) var box: CGRect? = nil
    /// An address that opens the finding: a web page, a mail draft, a call.
    public var url:URL? {
        switch kind {
        case .link: return URL(string:value.contains("://") ? value:"https://"+value)
        case .email: return URL(string:"mailto:"+value)
        case .phone: return URL(string:"tel:"+value.filter { $0.isNumber || $0 == "+" })
        case .code: return URL(string:value).flatMap { $0.scheme == nil ? nil:$0 }
        }
    }
}

/// How the text is laid out: as rows on the page, or as running paragraphs for prose.
public enum TextLayout:String,Sendable,CaseIterable { case page,paragraphs }

/// What Nar read from one image or one PDF page.
public struct TextPage:Sendable,Identifiable {
    public var id=UUID()
    public let sourceName:String
    public let page:Int?
    public let image:CGImage
    public var lines:[TextLine]
    public var findings:[TextFinding]
    public var codes: [TextFinding] { findings.filter { $0.kind == .code } }
    public var text:String { text(.page) }
    /// Lines that sit side by side on the page, top to bottom. Each row reads left to right.
    public var rows:[[TextLine]] {
        var rows:[[TextLine]]=[]
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let last=rows.last?.first,abs(last.box.midY-line.box.midY)<min(last.box.height,line.box.height)*0.6 { rows[rows.count-1].append(line) }
            else { rows.append([line]) }
        }
        return rows.map { $0.sorted { $0.box.minX<$1.box.minX } }
    }
    /// Approximate the image's spacing for plain-text copy, save and editing.
    private func positionedText() -> String {
        let rows = self.rows
        let origin = lines.map(\.box.minX).min() ?? 0
        let right = lines.map(\.box.maxX).max() ?? 1
        let width = max(right - origin, 0.01)
        var previous: [TextLine] = []
        var result: [String] = []
        for row in rows {
            if let last = previous.first, let next = row.first,
               separates(last, next) { result.append("") }
            var value = ""
            for line in row {
                let column = Int(((line.box.minX - origin) / width * 68).rounded())
                let padding = max(value.isEmpty ? 0 : 3, column - value.count)
                value += String(repeating: " ", count: padding) + line.text
            }
            result.append(value)
            previous = row
        }
        return result.joined(separator: "\n")
    }

    /// The blocks to read. Words that the picture shows twice are said once.
    public var paragraphs: [TextBlock] { reading.paragraphs }

    /// Related lines in reading order: columns and side panels one after another, a form row by row.
    public var blocks: [TextBlock] {
        ReaderLayout(lines: lines, aspect: CGFloat(image.width) / CGFloat(max(1, image.height))).blocks
    }

    /// The paragraphs to read, and the paragraph that shows each line.
    /// A line of a repeated paragraph points to the one that is shown.
    public var reading: (paragraphs: [TextBlock], paragraphOfLine: [UUID: UUID]) {
        var shown: [String: UUID] = [:]
        var paragraphs: [TextBlock] = []
        var owner: [UUID: UUID] = [:]
        for block in blocks {
            let key = block.text.lowercased()
            let id = shown[key] ?? block.id
            if shown[key] == nil {
                shown[key] = id
                paragraphs.append(block)
            }
            for line in block.lines { owner[line.id] = id }
        }
        return (paragraphs, owner)
    }

    private func separates(_ previous: TextLine, _ current: TextLine) -> Bool {
        let smaller = min(previous.box.height, current.box.height)
        let larger = max(previous.box.height, current.box.height)
        return larger > smaller * 1.65 || current.box.minY - previous.box.maxY > smaller * 0.9
    }

    public func text(_ layout: TextLayout) -> String {
        if layout == .page { return positionedText() }
        var blocks: [String] = []
        var block = ""
        var previous: TextLine?
        for row in rows {
            for (index, line) in row.enumerated() {
                let sameRow = index > 0
                let split = previous.map {
                    sameRow ? line.box.minX - $0.box.maxX > 0.09 && !$0.text.hasSuffix(":")
                        : separates($0, line)
                } ?? false
                if split, !block.isEmpty {
                    blocks.append(block)
                    block = ""
                }
                if block.isEmpty { block = line.text }
                else if !sameRow, block.hasSuffix("-"), line.text.first?.isLowercase == true {
                    block = String(block.dropLast()) + line.text
                } else { block += (sameRow ? "   " : " ") + line.text }
                previous = line
            }
        }
        if !block.isEmpty { blocks.append(block) }
        return blocks.joined(separator: "\n\n")
    }

}

public struct TextReadReport:Sendable {
    public var pages:[TextPage]=[]
    public var errors:[String]=[]
    public var text:String { text(.page) }
    /// One file and one page: just the text. Otherwise each page starts with a short heading.
    public func text(_ layout:TextLayout)->String {
        let shown=pages.filter { !$0.lines.isEmpty }
        if pages.count == 1 { return pages[0].text(layout) }
        let files=Set(pages.map(\.sourceName)).count
        return shown.map { page in
            let heading=files>1 ? "\(page.sourceName)\(page.page.map { " · Page \($0)" } ?? "")":"Page \(page.page ?? 1)"
            return "\(heading)\n\n\(page.text(layout))"
        }.joined(separator:"\n\n\n")
    }
    public var findings:[TextFinding] { pages.flatMap(\.findings) }
    public var codes: [TextFinding] { pages.flatMap(\.codes) }

    /// A slow first run can show the quick scan first. Never drop its codes on refinement.
    public mutating func keepMissingResults(from quick: TextReadReport) {
        guard pages.count == quick.pages.count else { return }
        for index in pages.indices {
            let previous = quick.pages[index]
            guard pages[index].sourceName == previous.sourceName, pages[index].page == previous.page else { continue }
            if pages[index].lines.isEmpty, !previous.lines.isEmpty {
                pages[index].lines = previous.lines
                pages[index].findings += previous.findings.filter { $0.kind != .code }
            }
            for code in previous.codes where !pages[index].codes.contains(where: {
                $0.detail == code.detail && $0.value == code.value
            }) {
                pages[index].findings.append(code)
            }
        }
    }

    /// What Read Text shows, for every page: a paragraph for each block, then the page's codes.
    public var layoutText: String {
        pages.indices.map { index in
            // Rows of a form follow each other line by line; other parts have an empty line between them.
            var words = ""
            var previous: TextBlock?
            for block in pages[index].paragraphs {
                if let previous { words += previous.isRow && block.isRow ? "\n" : "\n\n" }
                words += block.text
                previous = block
            }
            return export(words, page: index)
        }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Keep code payloads intact even when the user edits the recognized words.
    public func export(_ words: String, page: Int? = nil) -> String {
        var sections = words.isEmpty ? [] : [words]
        for (index, item) in pages.enumerated() where page == nil || index == page {
            let values = item.codes.map { ($0.detail ?? "Barcode") + " — " + $0.value }
            guard !values.isEmpty else { continue }
            let heading = pages.count > 1 && page == nil
                ? item.sourceName + (item.page.map { " · Page \($0)" } ?? "") + "\n" : ""
            sections.append(heading + values.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }
    public var foundNothing:Bool { pages.allSatisfy { $0.lines.isEmpty && $0.findings.isEmpty } && errors.isEmpty }
    public init() {}
}

public enum TextReaderEngine {
    /// `accurate` false reads at once. Accurate reading is better, but the first accurate read after
    /// Nar is installed or updated waits while macOS prepares its model, which can take a minute.
    public static func read(_ inputs:[URL],password:String?=nil,accurate:Bool=true,token:CancellationToken = .init(),progress:ProgressHandler={_,_ in}) throws -> TextReadReport {
        var report=TextReadReport()
        for (index,input) in inputs.enumerated() {
            try token.check()
            do {
                guard QRCodeEngine.supports(input) else { throw NarError.unsupported("Choose an image or PDF.") }
                if FileCategory.detect(input) == .pdf {
                    guard let document=PDFDocument(url:input) else { throw NarError.invalidInput("Could not read this PDF.") }
                    if document.isLocked { guard let password,document.unlock(withPassword:password) else { throw NarError.invalidInput("This PDF needs its password.") } }
                    for pageIndex in 0..<document.pageCount {
                        try token.check()
                        guard let page=document.page(at:pageIndex) else { continue }
                        let box=page.bounds(for:.cropBox),size=abs(page.rotation)%180==90 ? CGSize(width:box.height,height:box.width):box.size,scale=min(3,4096/max(size.width,size.height))
                        let thumbnail=page.thumbnail(of:NSSize(width:max(1,size.width*scale),height:max(1,size.height*scale)),for:.cropBox)
                        guard let image=thumbnail.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw NarError.failed("Could not render PDF page \(pageIndex+1).") }
                        report.pages.append(try readImage(image,name:input.lastPathComponent,page:pageIndex+1,accurate:accurate,token:token))
                        progress((Double(index)+Double(pageIndex+1)/Double(max(1,document.pageCount)))/Double(max(1,inputs.count)),"\(input.lastPathComponent), page \(pageIndex+1)")
                    }
                } else {
                    report.pages.append(try readImage(readable(ImageEngine.load(input)),name:input.lastPathComponent,page:nil,accurate:accurate,token:token))
                }
            } catch {
                try token.check()
                report.errors.append("\(input.lastPathComponent): \(error.localizedDescription)")
            }
            progress(Double(index+1)/Double(max(1,inputs.count)),input.lastPathComponent)
        }
        return report
    }

    public static func readImage(_ image:CGImage,name:String,page:Int?,accurate:Bool=true,token:CancellationToken = .init()) throws -> TextPage {
        try token.check()
        let flat = onWhite(image)
        var lines: [TextLine] = []
        var findings: [TextFinding] = []
        var failures: [Error] = []
        do { findings = try scanCodes(image, flattened: flat, accurate: accurate, token: token) }
        catch { failures.append(error) }
        try token.check()
        do { lines = try recognize(flat, accurate: accurate) }
        catch { failures.append(error) }
        try token.check()

        // White lettering, glare and textured backgrounds can break one line into fragments.
        // Keep the unmodified read as well, especially for fine print and identifiers.
        if accurate, let enhanced = inverted(flat) {
            if let other = try? recognize(enhanced, accurate: true) {
                lines = merge(lines, with: other)
            }
            try token.check()
            if let extra = try? scanCodes(enhanced, flattened: enhanced, accurate: false, token: token) {
                for code in extra where !findings.contains(where: { $0.value == code.value && $0.detail == code.detail }) {
                    findings.append(code)
                }
            }
        }
        try token.check()
        if lines.isEmpty, findings.isEmpty, let failure = failures.first { throw failure }
        if accurate { lines = try enlargedSmallImage(flat, known: lines, token: token) }
        if accurate { lines = try smallText(flat, known: lines, token: token) }
        if accurate { lines = withoutEdgeNonsense(lines) }
        // A stray dot or arrow is not text.
        lines = withoutCutScraps(lines).filter { $0.text.contains { $0.isLetter || $0.isNumber } }
        if accurate { lines = try completeTitles(lines, in: flat, token: token) }
        lines = outsideCodes(lines, findings)
        lines.sort { $0.box.midY < $1.box.midY }
        var seen = Set<String>()
        findings += detectedItems(in: lines.map(\.text).joined(separator: "\n")).filter {
            seen.insert($0.kind.rawValue + ":" + $0.value.lowercased()).inserted
        }
        return TextPage(sourceName: name, page: page, image: image, lines: lines, findings: findings)
    }

    static let context = CIContext(options: [.cacheIntermediates: false])

    /// A small picture, such as a screenshot on a normal display, has letters only a few pixels high.
    /// Vision reads them much better twice as large: "Yesterday" for "resterosy".
    static func enlargedSmallImage(_ image: CGImage, known: [TextLine], token: CancellationToken) throws -> [TextLine] {
        guard max(image.width, image.height) < 1500 else { return known }
        try token.check()
        let scaled = CIImage(cgImage: image).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 2.0])
        guard let large = context.createCGImage(scaled, from: scaled.extent),
              let lines = try? recognize(large, accurate: true), !lines.isEmpty else { return known }
        // The enlarged read is the better one; the first read only adds lines that it missed.
        return lines + known.filter { old in
            old.confidence >= 0.5 && !lines.contains { line in
                let shared = line.box.intersection(old.box)
                return !shared.isNull && shared.width * shared.height > min(line.box.width * line.box.height, old.box.width * old.box.height) * 0.3
            }
        }
    }

    /// Vision reads the pattern of a QR code as letters. A line inside a square code is not text.
    static func outsideCodes(_ lines: [TextLine], _ findings: [TextFinding]) -> [TextLine] {
        let squares = findings.compactMap { finding -> CGRect? in
            guard finding.kind == .code, ["QR", "Aztec", "Data Matrix"].contains(finding.detail ?? "") else { return nil }
            return finding.box
        }
        return lines.filter { line in !squares.contains { $0.contains(CGPoint(x: line.box.midX, y: line.box.midY)) } }
    }

    private static func inverted(_ image: CGImage) -> CGImage? {
        let processed = CIImage(cgImage: image)
            .applyingFilter("CIColorControls", parameters: [
                "inputSaturation": 0, "inputContrast": 1.5, "inputBrightness": -0.1
            ])
            .applyingFilter("CIColorInvert")
            .applyingFilter("CIUnsharpMask", parameters: ["inputRadius": 3, "inputIntensity": 1.0])
        return context.createCGImage(processed, from: processed.extent)
    }

    static func recognize(_ image: CGImage, accurate: Bool) throws -> [TextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.minimumTextHeight = 0.005
        if !accurate, let languages = try? request.supportedRecognitionLanguages(), !languages.isEmpty {
            request.recognitionLanguages = languages
        }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first,
                  !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let b = observation.boundingBox
            return TextLine(text: candidate.string,
                            box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height),
                            confidence: candidate.confidence)
        }
    }

    /// A small line on the edge of the picture is mostly cut off and reads as nonsense.
    /// Large text on the edge stays, and so does a page where all text has a similar size.
    static func withoutCutScraps(_ lines: [TextLine]) -> [TextLine] {
        let main = lines.map(\.box.height).max() ?? 0
        return lines.filter { line in
            let onEdge = line.box.minX < 0.008 || line.box.minY < 0.008
                || line.box.maxX > 0.992 || line.box.maxY > 0.992
            return !onEdge || line.box.height >= main * 0.5
        }
    }

    static func merge(_ original: [TextLine], with alternate: [TextLine]) -> [TextLine] {
        var result = original
        for line in alternate {
            let hits = result.filter { old in
                let overlap = old.box.intersection(line.box)
                return !overlap.isNull && overlap.width > min(old.box.width, line.box.width) * 0.55
                    && abs(old.box.midY - line.box.midY) < min(old.box.height, line.box.height) * 0.55
            }
            if hits.isEmpty {
                if line.confidence >= 0.5 { result.append(line) }
                continue
            }
            let previous = hits.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
            guard previous != line.text,
                  line.confidence >= (hits.map(\.confidence).max() ?? 0),
                  line.text.count >= previous.count * 9 / 10 else { continue }
            // Prefer a complete line over fragments, or newly recovered word breaks and punctuation.
            func structure(_ value: String) -> Int {
                value.split(whereSeparator: \.isWhitespace).count * 2
                    + value.filter { ",.?!;:".contains($0) }.count
            }
            guard hits.count > 1 || structure(line.text) > structure(previous)
                || line.confidence > (hits.first?.confidence ?? 0) else { continue }
            let ids = Set(hits.map(\.id))
            result.removeAll { ids.contains($0.id) }
            result.append(line)
        }
        return result
    }

    /// Links, email addresses and phone numbers in plain text.
    public static func detectedItems(in text:String)->[TextFinding] {
        guard !text.isEmpty,let detector=try? NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue|NSTextCheckingResult.CheckingType.phoneNumber.rawValue) else { return [] }
        return detector.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap { match in
            guard let range=Range(match.range,in:text) else { return nil }
            let value=String(text[range])
            if match.resultType == .phoneNumber {
                // A bare run of digits is more often an ID or account number than a phone number.
                guard value.contains(where:{ "+()- ./".contains($0) }) else { return nil }
                return TextFinding(kind:.phone,value:match.phoneNumber ?? value,detail:nil)
            }
            if match.url?.scheme == "mailto" { return TextFinding(kind:.email,value:value.replacingOccurrences(of:"mailto:",with:""),detail:nil) }
            return TextFinding(kind:.link,value:value,detail:nil)
        }
    }

    static func symbologyName(_ symbology:VNBarcodeSymbology)->String {
        switch symbology {
        case .qr: return "QR"
        case .aztec: return "Aztec"
        case .pdf417: return "PDF417"
        case .dataMatrix: return "Data Matrix"
        case .ean13: return "EAN-13"
        case .ean8: return "EAN-8"
        case .upce: return "UPC-E"
        case .code128: return "Code 128"
        case .code39: return "Code 39"
        default: return "Barcode"
        }
    }

    /// Text reading slows down a lot on very large photos and gains nothing past about 4096 pixels.
    static func readable(_ image:CGImage,longest:Int=4096)->CGImage {
        let side=max(image.width,image.height)
        guard side>longest else { return image }
        let scale=Double(longest)/Double(side),w=max(1,Int(Double(image.width)*scale)),h=max(1,Int(Double(image.height)*scale))
        guard let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1));context.fill(CGRect(x:0,y:0,width:w,height:h))
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        return context.makeImage() ?? image
    }

    static func onWhite(_ image:CGImage)->CGImage {
        guard ![.none,.noneSkipFirst,.noneSkipLast].contains(image.alphaInfo),
              let context=CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let rect=CGRect(x:0,y:0,width:image.width,height:image.height)
        context.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1));context.fill(rect);context.draw(image,in:rect)
        return context.makeImage() ?? image
    }
}
