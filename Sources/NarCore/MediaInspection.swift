import Foundation

public struct MediaStream: Sendable, Equatable {
    public let index: Int
    public let kind: String
    public let codec: String
    public let duration: Double?
    public let width: Int?
    public let height: Int?
    public let channels: Int?
    public let sampleRate: Int?
    public let bitsPerSample: Int?
    public let bitsPerRawSample: Int?
    public let sampleFormat: String?
    public let pixelFormat: String?
    public let bitRate: Int?
    public let frameRate: Double?
    public let isAttachedPicture: Bool
    public let rotation: Int
    /// Width of one frame pixel relative to its height, in the displayed (rotated) frame; 1 for square pixels.
    public let sampleAspectRatio: Double
    public let metadata: [String: String]
}

public struct MediaChapter: Sendable, Equatable {
    public let index: Int
    public let start: Double
    public let end: Double
    public let metadata: [String: String]
}

public struct MediaInfo: Sendable, Equatable {
    public let duration: Double
    public let size: Int64
    public let format: String
    public let streams: [MediaStream]
    public let chapters: [MediaChapter]
    public let metadata: [String: String]
    public var video: MediaStream? {
        streams.first { $0.kind == "video" && !$0.isAttachedPicture && ($0.width ?? 0) > 0 }
    }
    public var audio: MediaStream? { streams.first { $0.kind == "audio" } }
    public var hasVideo: Bool { video != nil }
    public var hasAudio: Bool { audio != nil }
}

public struct AudioLoudness: Sendable, Equatable {
    public let integrated: Double
    public let truePeak: Double
    public let range: Double
    public let threshold: Double
    public let targetOffset: Double
}

extension MediaEngine {
    public static func inspect(_ input: URL, token: CancellationToken = .init()) throws -> MediaInfo {
        try validateInput(input, token: token)
        // Warnings are read only to learn whether the duration below is a guess.
        let result = try ProcessRunner.run(
            Dependencies.executable("ffprobe"),
            ["-v", "warning", "-show_format", "-show_streams", "-show_chapters", "-of", "json", input.path],
            token: token)
        guard let root = try JSONSerialization.jsonObject(with: result.output) as? [String: Any] else {
            throw NarError.failed("Could not inspect media information.")
        }
        let format = root["format"] as? [String: Any] ?? [:]
        let streams = (root["streams"] as? [[String: Any]] ?? []).map { item in
            let metadata = tags(item["tags"])
            let sideData = item["side_data_list"] as? [[String: Any]] ?? []
            let disposition = item["disposition"] as? [String: Any] ?? [:]
            let rotation =
                sideData.compactMap { integer($0["rotation"]) }.first ?? Int(metadata["rotate"] ?? "0") ?? 0
            let swap = abs(rotation % 180) == 90
            // FFmpeg and AVPlayer apply the display matrix; editing coordinates use that canvas.
            let width = integer(item[swap ? "height" : "width"])
            let height = integer(item[swap ? "width" : "height"])
            // Players stretch non-square pixels; the editor needs this to match its canvas to the picture.
            let sar = (item["sample_aspect_ratio"] as? String)?.split(separator: ":").compactMap { Double($0) }
            let aspect =
                sar.flatMap {
                    $0.count == 2 && $0[0] > 0 && $0[1] > 0 && ($0[0] / $0[1]).isFinite ? $0[0] / $0[1] : nil
                } ?? 1
            return MediaStream(
                index: integer(item["index"]) ?? 0, kind: item["codec_type"] as? String ?? "unknown",
                codec: item["codec_name"] as? String ?? "unknown", duration: number(item["duration"]),
                width: width, height: height, channels: count(item["channels"], upTo: 512),
                sampleRate: count(item["sample_rate"], upTo: Int(Int32.max)),
                bitsPerSample: integer(item["bits_per_sample"]),
                bitsPerRawSample: integer(item["bits_per_raw_sample"]),
                sampleFormat: item["sample_fmt"] as? String, pixelFormat: item["pix_fmt"] as? String, bitRate: integer(item["bit_rate"]),
                frameRate: fraction(item["avg_frame_rate"] as? String)
                    ?? fraction(item["r_frame_rate"] as? String),
                isAttachedPicture: integer(disposition["attached_pic"]) == 1, rotation: rotation,
                sampleAspectRatio: swap ? 1 / aspect : aspect, metadata: metadata)
        }
        let chapters = (root["chapters"] as? [[String: Any]] ?? []).enumerated().map { index, item in
            MediaChapter(
                index: index, start: number(item["start_time"]) ?? 0, end: number(item["end_time"]) ?? 0,
                metadata: tags(item["tags"]))
        }
        var duration = number(format["duration"]) ?? streams.compactMap(\.duration).max() ?? 0
        // Raw ADTS AAC and MP3 without a length header store no duration, so ffprobe guesses one from the bitrate.
        // A recording that goes quiet shortens the guess, and trims, bleeps and visualizations then stopped there.
        if String(decoding: result.errorOutput, as: UTF8.self).contains("Estimating duration from bitrate"),
            let measured = try measuredDuration(input, token: token)
        {
            duration = measured
        }
        // A symlink's own size is a few bytes; compression targets come from the media it points to.
        let size =
            (try input.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            ?? 0
        return MediaInfo(
            duration: duration, size: size, format: format["format_name"] as? String ?? input.pathExtension,
            streams: streams, chapters: chapters, metadata: tags(format["tags"]))
    }

    /// The end of the last packet, read by copying every stream to the null muxer without decoding.
    /// Nil when that fails, so the file stays usable with ffprobe's guess; cancellation still throws.
    private static func measuredDuration(_ input: URL, token: CancellationToken) throws -> Double? {
        let result: ProcessResult
        do {
            result = try ffmpeg(["-i", input.path, "-map", "0", "-c", "copy", "-f", "null", "-"], token: token)
        } catch {
            try token.check()
            return nil
        }
        let ends = result.text.split(separator: "\n").compactMap {
            $0.hasPrefix("out_time_us=") ? Double($0.dropFirst("out_time_us=".count)) : nil
        }
        return ends.last.flatMap { $0.isFinite && $0 > 0 ? $0 / 1_000_000 : nil }
    }

    static func number(_ value: Any?) -> Double? {
        let result = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        return result.flatMap { $0.isFinite ? $0 : nil }
    }
    private static func integer(_ value: Any?) -> Int? {
        number(value).flatMap { $0.isFinite && $0 >= Double(Int.min) && $0 < Double(Int.max) ? Int($0) : nil }
    }
    // A damaged header can claim any layout; FFmpeg decodes at most 512 channels and stores rates as Int32.
    private static func count(_ value: Any?, upTo limit: Int) -> Int? {
        integer(value).flatMap { (1...limit).contains($0) ? $0 : nil }
    }
    private static func fraction(_ value: String?) -> Double? {
        guard let value else { return nil }
        let parts = value.split(separator: "/").compactMap { Double($0) }
        let result = parts.count == 2 && parts[1] != 0 ? parts[0] / parts[1] : Double(value)
        return result.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
    private static func tags(_ value: Any?) -> [String: String] {
        guard let raw = value as? [String: Any] else { return [:] }
        return raw.mapValues { String(describing: $0) }
    }
}
