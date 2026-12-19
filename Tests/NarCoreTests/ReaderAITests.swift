import XCTest
import ImageIO
@testable import NarCore

final class ReaderAITests: XCTestCase {
    func page(width: Int, height: Int) -> TextPage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return TextPage(sourceName: "sign.png", page: nil, image: context.makeImage()!, lines: [], findings: [])
    }
    func size(_ picture: AIImage?) throws -> CGSize {
        let data = try XCTUnwrap(picture?.data)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: image.width, height: image.height)
    }

    func testThePictureIsSmallEnoughAndShowsOnlyTheMarkedPart() throws {
        let large = page(width: 4000, height: 3000)
        XCTAssertEqual(try size(TextReaderAI.picture(of: large, area: nil)), CGSize(width: 1568, height: 1176))
        XCTAssertEqual(try size(TextReaderAI.picture(of: large, area: CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.1))),
                       CGSize(width: 1000, height: 300))
        XCTAssertEqual(TextReaderAI.picture(of: large, area: nil)?.mediaType, "image/jpeg")
        XCTAssertEqual(TextReaderAI.messages(try XCTUnwrap(TextReaderAI.picture(of: large, area: nil))).first?.images.count, 1)
    }

    func testTheAnswerBecomesPlainText() {
        XCTAssertEqual(TextReaderAI.cleaned("```text\nMozarts Geburtshaus\n```"), "Mozarts Geburtshaus")
        XCTAssertEqual(TextReaderAI.cleaned("  No text. "), "")
        XCTAssertEqual(TextReaderAI.cleaned("Total\t15.50\n"), "Total\t15.50")
    }
}
