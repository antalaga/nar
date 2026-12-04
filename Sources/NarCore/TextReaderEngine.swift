import Foundation
import AppKit
import PDFKit
import Vision

/// One line of text that Vision read, with its place on the page.
public struct TextLine:Sendable,Identifiable,Equatable {
    public var id=UUID()
    public let text:String
    /// Normalized, with (0,0) at the top left of the page.
    public let box:CGRect
}

/// Something in the text or a code that the person can act on.
public struct TextFinding:Sendable,Identifiable,Equatable {
    public enum Kind:String,Sendable { case code,link,email,phone }
    public var id=UUID()
    public let kind:Kind
    public let value:String
    /// The code type for a code ("QR", "EAN-13"); nil for the others.
    public let detail:String?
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
    public var text:String { text(.page) }
    /// Lines that sit side by side on the page, top to bottom. Each row reads left to right.
    public var rows:[[TextLine]] {
        var rows:[[TextLine]]=[]
        for line in lines {
            if let last=rows.last?.first,abs(last.box.midY-line.box.midY)<min(last.box.height,line.box.height)*0.6 { rows[rows.count-1].append(line) }
            else { rows.append([line]) }
        }
        return rows.map { $0.sorted { $0.box.minX<$1.box.minX } }
    }
    /// Rows keep the words of one row together and leave a blank line where the page has a gap.
    /// Paragraphs join the rows of one block into running text.
    public func text(_ layout:TextLayout)->String {
        let rows=self.rows
        guard !rows.isEmpty else { return "" }
        let heights=lines.map(\.box.height).sorted(),typical=heights[heights.count/2]
        var blocks:[[String]]=[[]]
        var previousBottom:CGFloat?
        for row in rows {
            let top=row.map(\.box.minY).min() ?? 0,bottom=row.map(\.box.maxY).max() ?? 0
            if let previousBottom,top-previousBottom>typical*0.9,!(blocks.last?.isEmpty ?? true) { blocks.append([]) }
            blocks[blocks.count-1].append(row.map(\.text).joined(separator:"   "))
            previousBottom=bottom
        }
        switch layout {
        case .page: return blocks.map { $0.joined(separator:"\n") }.joined(separator:"\n\n")
        case .paragraphs:
            return blocks.map { block in
                block.reduce("") { text,row in
                    guard !text.isEmpty else { return row }
                    // A word broken at the end of a row joins without its hyphen.
                    if text.hasSuffix("-"),let first=row.first,first.isLowercase { return String(text.dropLast())+row }
                    return text+" "+row
                }
            }.joined(separator:"\n\n")
        }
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
        let text=VNRecognizeTextRequest()
        text.recognitionLevel=accurate ? .accurate:.fast;text.usesLanguageCorrection=true
        if #available(macOS 13.0,*) { text.automaticallyDetectsLanguage=true }
        // The quick read knows only a few languages. Allow all of them, so letters such as ü, ö and é stay.
        if !accurate,let languages=try? text.supportedRecognitionLanguages(),!languages.isEmpty { text.recognitionLanguages=languages }
        let codes=VNDetectBarcodesRequest()
        // Vision reads transparent pixels as black, so read on white.
        try VNImageRequestHandler(cgImage:onWhite(image)).perform([text,codes]);try token.check()
        let observations=(text.results ?? []).sorted { a,b in
            // Reading order: top to bottom, then left to right on one row.
            abs(a.boundingBox.midY-b.boundingBox.midY)<min(a.boundingBox.height,b.boundingBox.height)/2 ? a.boundingBox.minX<b.boundingBox.minX:a.boundingBox.midY>b.boundingBox.midY
        }
        let lines=observations.compactMap { observation -> TextLine? in
            guard let string=observation.topCandidates(1).first?.string,!string.trimmingCharacters(in:.whitespaces).isEmpty else { return nil }
            let b=observation.boundingBox
            return TextLine(text:string,box:CGRect(x:b.minX,y:1-b.maxY,width:b.width,height:b.height))
        }
        var findings:[TextFinding]=[]
        var seen=Set<String>()
        for code in codes.results ?? [] {
            guard let value=code.payloadStringValue,seen.insert("code:"+value).inserted else { continue }
            findings.append(TextFinding(kind:.code,value:value,detail:symbologyName(code.symbology)))
        }
        findings += detectedItems(in:lines.map(\.text).joined(separator:"\n")).filter { seen.insert("\($0.kind):"+$0.value.lowercased()).inserted }
        return TextPage(sourceName:name,page:page,image:image,lines:lines,findings:findings)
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
