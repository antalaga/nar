import XCTest
import AppKit
@testable import NarCore

final class ReaderAreaTests: XCTestCase {
    func testTheReadWithMoreRealWordsWins() {
        let words: Set<String> = ["mozarts", "geburtshaus"]
        let line = { (text: String) in TextLine(text: text, box: CGRect(x: 0, y: 0, width: 1, height: 0.2)) }
        let best = TextReaderEngine.mostWords([[line("Mozarts geburtsfau:")], [line("Mozarts geburtshaus")], [line("Mozarts")]]) {
            words.contains($0.lowercased())
        }
        XCTAssertEqual(best.map(\.text), ["Mozarts geburtshaus"])
    }

    func testAreaReadsOnlyItsPartAndTurnsSlantedText() throws {
        let image = NSImage(size: NSSize(width: 1400, height: 1000), flipped: true) { rect in
            NSColor.white.setFill(); rect.fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: NSColor.black]
            ("Open every day" as NSString).draw(at: NSPoint(x: 60, y: 60), withAttributes: attributes)
            let context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.translateBy(x: 700, y: 600)
            context.rotate(by: 0.5)
            ("Fresh bread and coffee" as NSString).draw(at: NSPoint(x: -260, y: -25), withAttributes: attributes)
            context.restoreGState()
            return true
        }
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let page = TextPage(sourceName: "shop.png", page: nil, image: cg, lines: [], findings: [])
        let area = CGRect(x: 0.25, y: 0.3, width: 0.5, height: 0.6)
        let read = try TextReaderEngine.readArea(area, of: page)
        let text = read.lines.map(\.text).joined(separator: " ")
        XCTAssertTrue(text.localizedCaseInsensitiveContains("bread"), text)
        XCTAssertFalse(text.localizedCaseInsensitiveContains("every day"), text)
        for line in read.lines { XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(line.box), "\(line.box)") }
        // The box of the slanted line covers where it is on the page, around the middle.
        let box = try XCTUnwrap(read.lines.first { $0.text.localizedCaseInsensitiveContains("bread") }?.box)
        XCTAssertEqual(box.midX, 0.5, accuracy: 0.06)
        XCTAssertEqual(box.midY, 0.6, accuracy: 0.06)
    }

    func testAnEmptyOrTinyAreaHasNoLines() throws {
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let page = TextPage(sourceName: "blank.png", page: nil, image: context.makeImage()!, lines: [], findings: [])
        XCTAssertTrue(try TextReaderEngine.readArea(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5), of: page).lines.isEmpty)
        XCTAssertTrue(try TextReaderEngine.readArea(CGRect(x: 0.1, y: 0.1, width: 0.005, height: 0.005), of: page).lines.isEmpty)
    }
}
