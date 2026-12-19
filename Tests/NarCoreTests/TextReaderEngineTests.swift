import XCTest
import AppKit
@testable import NarCore

final class TextReaderEngineTests:XCTestCase {
    func testReadsPrintedLinesAndFindsTheEmail() throws {
        let image=NSImage(size:NSSize(width:720,height:300),flipped:true) { rect in
            NSColor.white.setFill();rect.fill()
            for (index,line) in ["Nar Coffee Roasters","Total 15.50","Questions? hello@example.com"].enumerated() {
                (line as NSString).draw(at:NSPoint(x:40,y:40+Double(index)*70),withAttributes:[.font:NSFont.systemFont(ofSize:32,weight:.semibold),.foregroundColor:NSColor.black])
            }
            return true
        }
        let cg=try XCTUnwrap(image.cgImage(forProposedRect:nil,context:nil,hints:nil))
        let start=Date()
        let page=try TextReaderEngine.readImage(cg,name:"receipt.png",page:nil)
        XCTAssertLessThan(Date().timeIntervalSince(start),20)
        XCTAssertTrue(page.text.contains("Total"),page.text)
        XCTAssertEqual(page.lines.first?.text,"Nar Coffee Roasters","Lines come in reading order.")
        XCTAssertTrue(page.findings.contains { $0.kind == .email && $0.value == "hello@example.com" },"\(page.findings)")
    }

    func line(_ text:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat=0.2)->TextLine { TextLine(text:text,box:CGRect(x:x,y:y,width:w,height:0.03)) }
    func page(_ lines:[TextLine])->TextPage {
        let context=CGContext(data:nil,width:2,height:2,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        return TextPage(sourceName:"form.png",page:nil,image:context.makeImage()!,lines:lines,findings:[])
    }

    func testRowsKeepALabelAndItsValueTogether() {
        let form=page([line("Vorname:",0.1,0.10),line("EMIR",0.5,0.101),line("Familienname:",0.1,0.14),line("OZDEL",0.5,0.14),line("Ende",0.1,0.40)])
        let rows = form.text(.page).components(separatedBy: "\n")
        XCTAssertEqual(rows.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) },
                       [["Vorname:", "EMIR"], ["Familienname:", "OZDEL"], [], ["Ende"]])
        XCTAssertEqual(rows[0].range(of: "EMIR")?.lowerBound.utf16Offset(in: rows[0]),
                       rows[1].range(of: "OZDEL")?.lowerBound.utf16Offset(in: rows[1]))
    }

    func testParagraphsJoinRowsAndBrokenWords() {
        let prose=page([line("The quick brown fox jum-",0.1,0.10,0.6),line("ps over the dog.",0.1,0.14,0.6)])
        XCTAssertEqual(prose.text(.paragraphs),"The quick brown fox jumps over the dog.")
    }

    func testPosterKeepsQuoteAndNoticeDistinct() throws {
        let quote = ["Ich bin immer", "traurig, wenn ich", "glücklich bin! Ist das", "nicht merkwürdig!"]
        let headline = quote.enumerated().map { index, text in
            TextLine(text: text, box: .init(x: 0.1, y: 0.1 + Double(index) * 0.15, width: 0.65, height: 0.14))
        }
        let poster = page(headline + [
            line("GEORG TRAKL", 0.08, 0.72, 0.18),
            line("Liebe Gäste!", 0.40, 0.72, 0.12),
            line("Aufgrund von Renovierungsarbeiten", 0.25, 0.76, 0.45),
            line("ist das Restaurant derzeit geschlossen.", 0.21, 0.80, 0.53)
        ])
        let rows = poster.text(.page)
        XCTAssertTrue(rows.contains("nicht merkwürdig!\n\nGEORG TRAKL"))
        let attribution = try XCTUnwrap(rows.components(separatedBy: "\n").first { $0.hasPrefix("GEORG TRAKL") })
        XCTAssertTrue(attribution.hasSuffix("Liebe Gäste!"), rows)
        XCTAssertGreaterThan(attribution.count, "GEORG TRAKL   Liebe Gäste!".count)
        XCTAssertEqual(poster.text(.paragraphs).components(separatedBy: "\n\n"), [
            quote.joined(separator: " "), "GEORG TRAKL",
            "Liebe Gäste! Aufgrund von Renovierungsarbeiten ist das Restaurant derzeit geschlossen."
        ])
    }

    func testRelatedLinesBecomeOneItem() {
        let blocks = page([
            line("JUST SCIENCE,", 0.4, 0.30), line("NO FICTION.", 0.4, 0.33),
            line("universität", 0.4, 0.70), line("wien", 0.4, 0.73)
        ]).blocks
        XCTAssertEqual(blocks.map(\.text), ["JUST SCIENCE, NO FICTION.", "universität wien"])
    }

    func testRepeatedWordsAreSaidOnce() {
        let twice = page([line("universität", 0.6, 0.2), line("universität", 0.1, 0.7)])
        XCTAssertEqual(twice.paragraphs.map(\.text), ["universität"])
    }

    func testCopyAllTakesEveryPageWithItsCodes() {
        var first = page([line("One", 0.1, 0.1)])
        first.findings = [TextFinding(kind: .code, value: "001", detail: "QR")]
        var report = TextReadReport()
        report.pages = [first, page([line("Two", 0.1, 0.1)])]
        XCTAssertEqual(report.layoutText, "One\n\nQR — 001\n\nTwo")
    }

    func testPiecesReplaceALineTheyNeverConfirm() {
        let glued = TextLine(text: "• wien sitat", box: .init(x: 0.6, y: 0.24, width: 0.05, height: 0.03))
        let top = TextLine(text: "universität", box: .init(x: 0.61, y: 0.245, width: 0.04, height: 0.013))
        let bottom = TextLine(text: "wien", box: .init(x: 0.61, y: 0.26, width: 0.02, height: 0.012))
        let result = TextReaderEngine.adding([top, bottom, top, bottom], to: [glued])
        XCTAssertEqual(Set(result.map(\.text)), ["universität", "wien"])
    }

    func testOneReadingRestoresALostFirstLetter() {
        let result = TextReaderEngine.adding([line("THE ROAD", 0.1, 0.1)], to: [line("HE ROAD", 0.1, 0.1)])
        XCTAssertEqual(result.map(\.text), ["THE ROAD"])
    }

    func testNonsenseOnTheEdgeIsDropped() {
        let lines = [line("19IW", 0.0, 0.1), line("Vienna", 0.0, 0.3), line("19IW", 0.4, 0.5)]
        let kept = TextReaderEngine.withoutEdgeNonsense(lines) { $0 == "Vienna" }
        XCTAssertEqual(kept.map(\.text), ["Vienna", "19IW"])
    }

    func testSmallCutOffTextAtTheEdgeIsSkipped() {
        let title = TextLine(text: "Title", box: .init(x: 0.1, y: 0.1, width: 0.6, height: 0.15))
        let cut = line("RIC DE", 0.79, 0.969)
        let inside = line("Small print", 0.3, 0.8)
        XCTAssertEqual(TextReaderEngine.withoutCutScraps([title, inside, cut]).map(\.text), ["Title", "Small print"])
        // Without much larger text there is no sign that the edge line is unimportant.
        XCTAssertEqual(TextReaderEngine.withoutCutScraps([inside, cut]).map(\.text), ["Small print", "RIC DE"])
    }

    func testTitleGainsItsLostLetterOnlyForARealRepeatedWord() {
        let guesses = ["TÜRKE", "TÜRKEI", "TÜRKEJ", "TÜRKEJ", "TÜRKEI", "TÜRKE/", "TÜRKET"]
        XCTAssertEqual(TextReaderEngine.completion(of: "TÜRKE", from: guesses) { $0 == "TÜRKEI" }, "TÜRKEI")
        XCTAssertNil(TextReaderEngine.completion(of: "TÜRKE", from: ["TÜRKEI"]) { _ in true })
        XCTAssertNil(TextReaderEngine.completion(of: "TÜRKE", from: guesses) { _ in false })
    }

    func testBareDigitsAreNotPhoneNumbers() {
        XCTAssertFalse(TextReaderEngine.detectedItems(in:"Ident-Nummer: 20080014780").contains { $0.kind == .phone })
        XCTAssertTrue(TextReaderEngine.detectedItems(in:"Call +49 30 1234567").contains { $0.kind == .phone })
    }
}

extension TextReaderEngineTests {
    func testWordsQRAndLinearBarcodeOnSamePage() throws {
        func code(_ filter: String, _ value: String, x: CGFloat, y: CGFloat) throws -> NSImage {
            let generator = try XCTUnwrap(CIFilter(name: filter))
            generator.setValue(Data(value.utf8), forKey: "inputMessage")
            let output = try XCTUnwrap(generator.outputImage).transformed(by: .init(scaleX: x, y: y))
            let cg = try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
            return NSImage(cgImage: cg, size: output.extent.size)
        }
        let qr = try code("CIQRCodeGenerator", "https://example.com/nar", x: 8, y: 8)
        let bars = try code("CICode128BarcodeGenerator", "NAR12345", x: 3, y: 4)
        let image = NSImage(size: .init(width: 1100, height: 500), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Coffee Roasters" as NSString).draw(at: .init(x: 60, y: 370), withAttributes: [
                .font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black
            ])
            qr.draw(at: .init(x: 60, y: 60), from: .zero, operation: .copy, fraction: 1)
            bars.draw(at: .init(x: 420, y: 100), from: .zero, operation: .copy, fraction: 1)
            return true
        }
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let page = try TextReaderEngine.readImage(cg, name: "label.png", page: nil)
        XCTAssertTrue(page.text.contains("Coffee Roasters"), page.text)
        XCTAssertEqual(page.codes.count, 2, "\(page.codes)")
        XCTAssertTrue(page.codes.contains { $0.detail == "QR" && $0.value == "https://example.com/nar" })
        XCTAssertTrue(page.codes.contains { $0.detail == "Code 128" && $0.value == "NAR12345" })
        XCTAssertTrue(page.codes.allSatisfy { $0.box != nil })
        var report = TextReadReport()
        report.pages = [page]
        let copied = report.export("Edited words")
        XCTAssertTrue(copied.contains("Edited words"))
        XCTAssertTrue(copied.contains("QR — https://example.com/nar"))
        XCTAssertTrue(copied.contains("Code 128 — NAR12345"))
    }

    func testCombinedReadReplacesFragmentsAndRetainsOtherRows() {
        let first = line("A fragment", 0.1, 0.1)
        let last = line("of text", 0.36, 0.1)
        let small = line("Small print", 0.1, 0.3)
        let full = line("A fragment of text!", 0.1, 0.1, 0.46)
        let result = TextReaderEngine.merge([first, last, small], with: [full, small])
        XCTAssertEqual(Set(result.map(\.text)), ["A fragment of text!", "Small print"])
    }

    func testCodesOnlyCanBeCopiedByPage() {
        var report = TextReadReport()
        var label = page([])
        label.findings = [TextFinding(kind: .code, value: "001234", detail: "Code 128")]
        report.pages = [label, page([])]
        XCTAssertEqual(report.export("", page: 0), "Code 128 — 001234")
        XCTAssertEqual(report.export("", page: 1), "")
        XCTAssertFalse(report.foundNothing)
    }
}

extension TextReaderEngineTests {
    func testRefiningKeepsCodesWithoutDuplicatingOrLosingText() {
        var quick = TextReadReport()
        var label = page([line("Quick", 0.1, 0.1)])
        label.findings = [TextFinding(kind: .code, value: "001234", detail: "Code 128")]
        quick.pages = [label]
        var careful = TextReadReport()
        careful.pages = [page([line("Careful", 0.1, 0.1)])]
        careful.keepMissingResults(from: quick)
        careful.keepMissingResults(from: quick)
        XCTAssertEqual(careful.codes.map(\.value), ["001234"])
        XCTAssertEqual(careful.text, "Careful")
    }
}
