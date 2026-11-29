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
}
