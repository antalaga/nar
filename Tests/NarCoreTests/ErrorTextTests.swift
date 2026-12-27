import XCTest
@testable import NarCore

final class ErrorTextTests: XCTestCase {
    private let photo = URL(fileURLWithPath: "/tmp/Beach.jpg")

    func testABrokenPhotoGivesOneSentence() throws {
        let folder = try OutputFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Beach.jpg")
        try Data((0..<3000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: file)
        XCTAssertThrowsError(try ConversionEngine.run(.init(inputs: [file], operation: .convert("png")))) {
            XCTAssertEqual(ErrorText.plain($0, file: file), "“Beach.jpg” is damaged, or it is not the type its name says.")
        }
    }
    func testKnownReasons() {
        XCTAssertEqual(ErrorText.plain(NarError.failed("[vost#0:0 @ 0x7b05] Unknown encoder 'libwebp'\nError opening output file\nError")), "The FFmpeg on this Mac cannot save WebP. Choose another format.")
        XCTAssertEqual(ErrorText.plain(NarError.failed("av_interleaved_write_frame(): No space left on device")), "The disk is full. Make some space, then try again.")
        XCTAssertEqual(ErrorText.plain(NarError.failed("[a @ 0x1] Task finished with error code: -1 (Operation not permitted)"), file: photo), "Nar could not read or save “Beach.jpg”.")
    }
    func testNarsOwnMessagesStay() {
        for text in ["This PDF needs its password.", "File not found: a.jpg", "Beach.jpg has changed. The original is still in the Trash."] {
            XCTAssertEqual(ErrorText.plain(NarError.failed(text), file: photo), text)
        }
    }
}
