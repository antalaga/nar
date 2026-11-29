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
        XCTAssertEqual(form.text(.page),"Vorname:   EMIR\nFamilienname:   OZDEL\n\nEnde")
    }

    func testParagraphsJoinRowsAndBrokenWords() {
        let prose=page([line("The quick brown fox jum-",0.1,0.10,0.6),line("ps over the dog.",0.1,0.14,0.6)])
        XCTAssertEqual(prose.text(.paragraphs),"The quick brown fox jumps over the dog.")
    }

    func testBareDigitsAreNotPhoneNumbers() {
        XCTAssertFalse(TextReaderEngine.detectedItems(in:"Ident-Nummer: 20080014780").contains { $0.kind == .phone })
        XCTAssertTrue(TextReaderEngine.detectedItems(in:"Call +49 30 1234567").contains { $0.kind == .phone })
    }
}
