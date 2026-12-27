import AppKit
import PDFKit
import XCTest
@testable import NarCore

final class ReaderPDFTests: XCTestCase {
    private func pdf(_ draw: (CGContext) -> Void) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nar-reader-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(context)
        context.endPDFPage(); context.closePDF()
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func write(_ text: String, _ x: CGFloat, _ y: CGFloat, color: NSColor = .black) {
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: color])
    }

    func testWordsComeFromThePDFWithTheirPlace() throws {
        let url = try pdf { _ in
            write("Order Il1O0 for the garden", 50, 780); write("Total price", 50, 740); write("125.40 euro", 400, 740)
        }
        let page = try XCTUnwrap(TextReaderEngine.read([url]).pages.first)
        XCTAssertEqual(page.lines.map(\.text).sorted(), ["125.40 euro", "Order Il1O0 for the garden", "Total price"])
        let first = try XCTUnwrap(page.lines.first { $0.text.hasPrefix("Order") })
        XCTAssertEqual(first.box.minX, 50 / 595, accuracy: 0.01)
        XCTAssertEqual(first.box.midY, 1 - 788 / 842, accuracy: 0.01)
    }

    func testARotatedPageKeepsItsPlaces() throws {
        let url = try pdf { _ in for row in 0..<3 { write("Rotated sheet with row \(row)", 50, 780 - CGFloat(row) * 30) } }
        let document = try XCTUnwrap(PDFDocument(url: url)); let page = try XCTUnwrap(document.page(at: 0)); page.rotation = 90
        let lines = try TextReaderEngine.embeddedLines(page, size: CGSize(width: 842, height: 595), token: .init())
        XCTAssertEqual(lines.first?.text.isEmpty, false)
        XCTAssertTrue(lines.allSatisfy { CGRect(x: 0, y: 0, width: 1, height: 1).contains($0.box) })
    }

    func testInvisibleTextIsNotReported() throws {
        let url = try pdf { _ in
            write("Visible words on this page", 50, 780)
            for row in 0..<6 { write("secret hidden sentence number \(row)", 50, 600 - CGFloat(row) * 30, color: .white) }
        }
        let text = try TextReaderEngine.read([url]).pages.first?.lines.map(\.text).joined(separator: " ") ?? ""
        XCTAssertTrue(text.contains("Visible words")); XCTAssertFalse(text.contains("secret"))
    }

    func testAPagePictureKeepsItsSize() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let small = TextReaderEngine.compact(image)
        XCTAssertEqual(small.width, 300); XCTAssertEqual(small.height, 200)
        XCTAssertNotNil(small.cropping(to: CGRect(x: 10, y: 10, width: 50, height: 50)))
    }
}
