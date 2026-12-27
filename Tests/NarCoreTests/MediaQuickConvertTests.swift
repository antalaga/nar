import XCTest
@testable import NarCore

final class MediaQuickConvertTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("nar-quick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func ffmpeg(_ arguments: [String]) throws { try ProcessRunner.run(Dependencies.executable("ffmpeg"), ["-v", "error", "-nostdin", "-y"] + arguments) }
    private func make(_ name: String, size: String = "320x180", seconds: Int = 2) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try ffmpeg(["-f", "lavfi", "-i", "testsrc2=size=\(size):rate=25:duration=\(seconds)", "-f", "lavfi", "-i", "sine=duration=\(seconds)",
                    "-c:v", "libx264", "-preset", "ultrafast", "-g", "50", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k", "-shortest", url.path])
        return url
    }
    /// The compressed video itself, without the container.
    private func video(_ url: URL) throws -> Data {
        try ProcessRunner.run(Dependencies.executable("ffmpeg"), ["-v", "error", "-nostdin", "-i", url.path, "-map", "0:v:0", "-c", "copy", "-bsf:v", "h264_mp4toannexb,filter_units=remove_types=6", "-f", "h264", "-"]).output
    }
    private func convert(_ url: URL, _ format: String, _ change: (inout OperationOptions) -> Void = { _ in }) throws -> URL {
        var options = OperationOptions(); options.outputDirectory = folder.appendingPathComponent(UUID().uuidString); change(&options)
        return try XCTUnwrap(MediaEngine.convert(url, to: format, options: options, token: .init()).first)
    }

    func testAnUnchangedPictureIsCopied() throws {
        let source = try make("a.mov"), original = try video(source)
        for format in ["mp4", "m4v", "mkv"] {
            let output = try convert(source, format)
            XCTAssertEqual(try video(output), original, format)
            XCTAssertEqual(try MediaEngine.inspect(output).audio?.codec, "aac", format)
            XCTAssertEqual(try MediaEngine.inspect(output).duration, 2, accuracy: 0.1, format)
        }
        XCTAssertEqual(try video(convert(source, "mp4") { $0.preserveMetadata = false }), original)
    }

    func testAChangedPictureIsNotCopied() throws {
        let source = try make("a.mov"), original = try video(source)
        XCTAssertNotEqual(try video(convert(source, "mp4") { $0.quality = 0.45 }), original)
        let small = try convert(source, "mp4") { $0.width = 160 }
        XCTAssertEqual(try MediaEngine.inspect(small).video?.width, 160)
        let low = try convert(source, "mp4") { $0.videoMaxHeight = 90 }
        XCTAssertEqual(try MediaEngine.inspect(low).video?.height, 90)
    }

    func testHiddenStartOfATrimmedVideoIsNotCarriedAlong() throws {
        let source = try make("a.mov", seconds: 4), trimmed = folder.appendingPathComponent("trimmed.mov")
        try ffmpeg(["-ss", "1", "-i", source.path, "-c", "copy", trimmed.path])
        let output = try convert(trimmed, "mp4")
        XCTAssertEqual(try MediaEngine.inspect(output).duration, 3, accuracy: 0.2)
        XCTAssertNotEqual(try video(output), try video(trimmed))
    }

    func testALargeVideoConverts() throws {
        let source = try make("big.mov", size: "3840x2160", seconds: 1), hevc = folder.appendingPathComponent("big-hevc.mov")
        try ffmpeg(["-i", source.path, "-c:v", "hevc_videotoolbox", "-q:v", "60", "-tag:v", "hvc1", "-c:a", "copy", hevc.path])
        let info = try MediaEngine.inspect(convert(hevc, "mp4"))
        XCTAssertEqual(info.video?.codec, "h264"); XCTAssertEqual(info.video?.width, 3840); XCTAssertEqual(info.video?.pixelFormat, "yuv420p")
        XCTAssertEqual(info.audio?.codec, "aac"); XCTAssertEqual(info.duration, 1, accuracy: 0.1)
    }

    /// 8K is more than the chip's H.264 encoder takes, so Nar must fall back to the normal way.
    func testAVideoTheChipRefusesStillConverts() throws {
        let source = folder.appendingPathComponent("huge.mov")
        try ffmpeg(["-f", "lavfi", "-i", "color=c=blue:size=8192x4320:rate=5:duration=0.4", "-c:v", "mjpeg", "-pix_fmt", "yuvj420p", source.path])
        XCTAssertEqual(try MediaEngine.inspect(convert(source, "mp4")).video?.width, 8192)
    }
}
