import XCTest
@testable import NarCore

/// A fake ffmpeg (NAR_FFMPEG) records each command line and writes outputs whose sizes come from a list.
final class MediaCompressAttemptTests: XCTestCase {
    private func compress(_ name: String, sizes: [Int], target: Int64?, level: CompressionLevel? = nil, estimate: Bool = false) throws -> (commands: [String], error: Error?, bytes: Int64?) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nar-compress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let probe = root.appendingPathComponent("probe.json"), list = root.appendingPathComponent("sizes"), count = root.appendingPathComponent("count"), log = root.appendingPathComponent("argv.log")
        try Data(#"{"format":{"duration":"600"},"streams":[{"index":0,"codec_type":"video","codec_name":"h264","width":1920,"height":1080},{"index":1,"codec_type":"audio","codec_name":"aac","channels":2,"sample_rate":"48000"}]}"#.utf8).write(to: probe)
        try Data(sizes.map { "\($0)\n" }.joined().utf8).write(to: list)
        let ffprobe = root.appendingPathComponent("ffprobe"), ffmpeg = root.appendingPathComponent("ffmpeg")
        try Data("#!/bin/sh\ncat '\(probe.path)'\n".utf8).write(to: ffprobe)
        try Data("""
        #!/bin/sh
        for last; do :; done
        line=""; for a in "$@"; do [ "$a" = "$last" ] || line="$line $a"; done
        printf '%s\\n' "$line" >> '\(log.path)'
        [ "$last" = /dev/null ] && exit 0
        n=$(cat '\(count.path)' 2>/dev/null || echo 0); n=$((n+1)); echo $n > '\(count.path)'
        size=$(sed -n "${n}p" '\(list.path)'); head -c "${size:-40000000}" /dev/zero > "$last"
        """.utf8).write(to: ffmpeg)
        for (variable, tool) in [("NAR_FFPROBE", ffprobe), ("NAR_FFMPEG", ffmpeg)] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
            let previous = ProcessInfo.processInfo.environment[variable]
            setenv(variable, tool.path, 1)
            addTeardownBlock { if let previous { setenv(variable, previous, 1) } else { unsetenv(variable) } }
        }
        let input = root.appendingPathComponent(name); try Data(count: 50_000_000).write(to: input)
        var options = OperationOptions(); options.targetBytes = target; options.compressionLevel = level
        options.outputDirectory = root.appendingPathComponent("out")
        var error: Error?, bytes: Int64?
        do {
            if estimate { bytes = try MediaEngine.compressionEstimate(input, options: options, token: .init()) }
            else { _ = try MediaEngine.tool(.compress, inputs: [input], options: options, token: .init()) }
        } catch let failure { error = failure }
        return (((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init), error, bytes)
    }

    func testUnreachableTargetDoesNotRepeatAnIdenticalAttempt() throws {
        // Every bitrate is already at its floor, so a second attempt would encode the same file again.
        let floored = try compress("Clip.mp4", sizes: [], target: 100_000)
        XCTAssertEqual(floored.commands.count, 2, floored.commands.joined(separator: "\n"))
        guard case NarError.failed(let message)? = floored.error else { return XCTFail("\(String(describing: floored.error))") }
        XCTAssertTrue(message.contains("cannot be reached"))

        let reachable = try compress("Clip.mp4", sizes: [9_000_000, 1_000], target: 6_000_000)
        XCTAssertNil(reachable.error)
        XCTAssertEqual(reachable.commands.map { $0.contains(" -pass 1 ") }, [true, false, true, false])
    }

    func testRepeatedRoundedRateIsSkippedAndTheNextLowerRateStillRuns() throws {
        // MP3 rates round down to 8,000 b/s steps: the first budget (20,694 b/s) and the one after it (17,890 b/s)
        // both ask for 16000. That encode must run once, and the search must go on to 8000, which fits.
        let stepped = try compress("Song.mp3", sizes: [1_700_000, 900_000], target: 1_670_000)
        XCTAssertNil(stepped.error)
        XCTAssertEqual(stepped.commands.count, 2, stepped.commands.joined(separator: "\n"))
        XCTAssertEqual(stepped.commands.map { $0.contains(" -b:a 16000 ") }, [true, false])
        XCTAssertTrue(stepped.commands.last?.contains(" -b:a 8000 ") == true)
    }

    func testLevelUsesOneConstantQualityEncode() throws {
        let result = try compress("Clip.mp4", sizes: [], target: nil, level: .smaller)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.commands.count, 1, result.commands.joined(separator: "\n"))
        XCTAssertTrue(result.commands[0].contains(" -crf 25 "))
        XCTAssertFalse(result.commands[0].contains(" -pass "))
        // The rate cap is the source's own rate: 50 MB over 600 s.
        XCTAssertTrue(result.commands[0].contains(" -maxrate 666666 "))
    }

    func testEstimateScalesASampleFromTheMiddle() throws {
        let result = try compress("Clip.mp4", sizes: [100_000], target: nil, level: .high, estimate: true)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.commands.count, 1)
        XCTAssertTrue(result.commands[0].contains(" -ss 297.000 -t 6.000 -i "))
        XCTAssertEqual(result.bytes, 10_000_000)
    }
}
