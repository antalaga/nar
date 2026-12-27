import XCTest
@testable import NarCore

final class FeatureCatalogTests: XCTestCase {
    private static let videoInputs = ["mp4", "mov", "mkv", "webm", "avi", "wmv"]
    private static let audioTargets = ["m4a", "wav", "flac", "ogg"]

    func testVideoInputsAdvertiseEveryAudioTarget() {
        for input in Self.videoInputs {
            let targets = FeatureCatalog.conversionMatrix[input] ?? []
            for target in Self.audioTargets {
                XCTAssertTrue(targets.contains(target), "\(input) should offer \(target), got \(targets)")
            }
            XCTAssertTrue(targets.contains("mp3"), "\(input) should still offer mp3, got \(targets)")
        }
    }

    func testVideoFormatsResolveToAudioTargetsForTheWheel() {
        for input in Self.videoInputs {
            let url = URL(fileURLWithPath: "/tmp/nar-catalog-sample.\(input)")
            let formats = FeatureCatalog.formats(for: [url])
            for target in Self.audioTargets {
                XCTAssertTrue(formats.contains(target), "\(input) formats should include \(target), got \(formats)")
            }
        }
    }

    func testMediaEngineConvertsVideoToAdvertisedAudioTargets() throws {
        try skipUnlessEncoder("libvorbis")
        let directory = try OutputFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("Catalog.mp4")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"), [
            "-v", "error",
            "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=24:duration=0.6",
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=0.6",
            "-map", "0:v", "-map", "1:a",
            "-c:v", "libx264", "-c:a", "aac",
            video.path,
        ])

        let catalog = FeatureCatalog.conversionMatrix["mp4"] ?? []
        for target in Self.audioTargets where catalog.contains(target) {
            let outputs = try MediaEngine.convert(video, to: target, options: .init(), token: .init())
            let output = try XCTUnwrap(outputs.first)
            XCTAssertEqual(output.pathExtension, target)
            let info = try MediaEngine.inspect(output)
            XCTAssertNotNil(info.audio, "\(target) output must contain an audio stream")
            XCTAssertNil(info.video, "\(target) output must be audio only")
            XCTAssertEqual(info.duration, 0.6, accuracy: 0.15)
        }
    }

    func testMoreFormatsAreOffered() {
        func files(_ ext: String) -> [URL] { [URL(fileURLWithPath: "/tmp/nar-sample.\(ext)")] }
        for ext in ["doc", "odt"] { XCTAssertTrue(FeatureCatalog.formats(for: files(ext)).contains("docx"), ext) }
        for ext in ["cr2", "NEF", "dng", "psd"] {
            XCTAssertEqual(FileCategory.detect(files(ext)[0]), .image, ext)
            XCTAssertTrue(FeatureCatalog.formats(for: files(ext)).contains("jpg"), ext)
            XCTAssertFalse(FeatureCatalog.tools(for: files(ext)).contains(.editImage), ext)
        }
        XCTAssertTrue(FeatureCatalog.formats(for: files("m4v")).contains("mp4"))
        XCTAssertTrue(FeatureCatalog.formats(for: files("aac")).contains("mp3"))
        for ext in ["m4v", "webm"] { XCTAssertTrue(FeatureCatalog.tools(for: files(ext)).contains(.trimVideo), ext) }
        for ext in ["aac", "ogg"] { XCTAssertTrue(FeatureCatalog.tools(for: files(ext)).contains(.trimAudio), ext) }
    }

    func testOGGIsSavedWithoutAVorbisEncoder() throws {
        let directory = try OutputFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let sound = directory.appendingPathComponent("a.wav")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"), ["-v", "error", "-f", "lavfi", "-i", "sine=sample_rate=44100:duration=1", sound.path])
        let output = try XCTUnwrap(MediaEngine.convert(sound, to: "ogg", options: .init(), token: .init()).first)
        XCTAssertTrue(["vorbis", "opus"].contains(try MediaEngine.inspect(output).audio?.codec ?? ""))
    }

    func testWheelOrderKeepsRelatedFormatsTogether() {
        func order(_ type: String, pictures: Bool = false) -> [String] {
            FeatureCatalog.wheelOrder(FeatureCatalog.formats(forExtensions: [type]), pictures: pictures)
        }
        XCTAssertEqual(order("pdf"), ["docx", "pages", "pptx", "xlsx", "txt", "md", "epub", "jpg", "png"])
        XCTAssertEqual(order("docx"), ["pdf", "pages", "txt", "md", "html", "epub", "jpg", "png"])
        XCTAssertEqual(order("png", pictures: true), ["jpg", "heic", "webp", "avif", "tiff", "pdf", "bmp"])
        // Every format stays, whatever the order.
        for (type, formats) in FeatureCatalog.conversionMatrix {
            XCTAssertEqual(order(type).sorted(), formats.sorted(), type)
        }
    }
}
