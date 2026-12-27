import Foundation

public enum FileCategory: String, Codable, CaseIterable, Sendable {
    case image, video, audio, pdf, document, presentation, spreadsheet, ebook, subtitle, archive, other
    public var title: String {
        switch self {
        case .image: return "Images"
        case .video: return "Video"
        case .audio: return "Audio"
        case .pdf: return "PDF"
        case .document: return "Documents"
        case .presentation: return "Slides"
        case .spreadsheet: return "Spreadsheets"
        case .ebook: return "EPUB"
        case .subtitle: return "Subtitles"
        case .archive: return "Archives"
        case .other: return "Files"
        }
    }
    public static func detect(_ url: URL) -> FileCategory {
        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp", "heic", "heif", "tif", "tiff", "avif", "bmp", "svg", "psd"].contains(ext) || FeatureCatalog.rawPhotos.contains(ext) { return .image }
        if ["mp4", "mov", "mkv", "webm", "avi", "wmv", "m4v", "gif"].contains(ext) { return .video }
        if ["mp3", "m4a", "wav", "flac", "ogg", "opus", "aiff", "aif", "wma", "aac"].contains(ext) { return .audio }
        if ext == "pdf" { return .pdf }
        if ["doc", "docx", "pages", "md", "markdown", "txt", "rtf", "rtfd", "textclipping", "html", "htm", "odt"].contains(ext) { return .document }
        if ["ppt", "pptx", "key"].contains(ext) { return .presentation }
        if ["xlsx", "xls", "ods", "csv", "tsv", "numbers"].contains(ext) { return .spreadsheet }
        if ext == "epub" { return .ebook }
        if ["srt", "vtt"].contains(ext) { return .subtitle }
        if ["zip", "tar", "gz", "gzip", "tgz", "rar"].contains(ext) { return .archive }
        return .other
    }
}

public enum ToolKind: String, Codable, CaseIterable, Sendable {
    case compress, removeMetadata, editImage, annotateImage, frameImage, cropImage
    case normalizeAudio, muteVideo, trimVideo, splitPDF, organizePDF, extractArchive
    case createPDF, mergePDF, cropVideo, changeVideoSpeed, joinVideos, videoSnapshots
    case splitVideo, audioToVideo, trimAudio, audioChannels, createCollage
    case redactImage, redactVideo, redactAudio, readQRCode, editVideo, editAudio
    public var title: String {
        switch self {
        case .compress: return "Compress"
        case .removeMetadata: return "Remove Metadata"
        case .editImage: return "Edit Image"
        case .annotateImage: return "Annotate"
        case .frameImage: return "Frame Image"
        case .cropImage: return "Crop Image"
        case .normalizeAudio: return "Normalize Audio"
        case .muteVideo: return "Mute Video"
        case .trimVideo: return "Trim Video"
        case .splitPDF: return "Split PDF"
        case .organizePDF: return "Organize PDF"
        case .extractArchive: return "Extract Archive"
        case .createPDF: return "Create PDF"
        case .mergePDF: return "Merge PDFs"
        case .cropVideo: return "Crop Video"
        case .changeVideoSpeed: return "Change Speed"
        case .joinVideos: return "Join Videos"
        case .videoSnapshots: return "Video Snapshots"
        case .splitVideo: return "Split Video"
        case .audioToVideo: return "Audio to Video"
        case .trimAudio: return "Trim Audio"
        case .audioChannels: return "Audio Channels"
        case .createCollage: return "Create Collage"
        case .redactImage: return "Redact Image"
        case .redactVideo: return "Redact Video"
        case .editVideo: return "Edit Video"
        case .editAudio: return "Edit Audio"
        case .redactAudio: return "Redact Audio"
        case .readQRCode: return "Read Text"
        }
    }
}

public struct EditRect: Codable, Sendable, Equatable {
    public var x: Double; public var y: Double; public var width: Double; public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x=x; self.y=y; self.width=width; self.height=height }
}
public struct Annotation: Codable, Sendable {
    public var rect: EditRect
    public var text: String
    public var color: String
    public var kind: String
    public init(rect: EditRect, text: String = "", color: String = "#FF830A", kind: String = "text") { self.rect=rect; self.text=text; self.color=color; self.kind=kind }
}
public struct TimeRange: Codable, Sendable, Equatable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start=start; self.end=end }
}
/// The light and color of a video. Zero (and one for contrast and saturation) leaves the picture as it is.
public struct VideoLook: Codable, Sendable, Equatable {
    public var exposure: Double = 0
    public var contrast: Double = 1
    public var saturation: Double = 1
    /// Positive is warmer, negative cooler, from -1 to 1.
    public var warmth: Double = 0
    public var sharpen: Double = 0
    public var vignette: Double = 0
    public init() {}
    public var isNeutral: Bool { self == VideoLook() }
}

/// A drawn mark (arrow, box, circle, pen line…) shown over a video for a time. Its points are in video pixels.
public struct VideoMark: Codable, Sendable, Equatable {
    public var mark: ImageAnnotation
    public var start: Double = 0
    public var end: Double? = nil
    public init(mark: ImageAnnotation, start: Double = 0, end: Double? = nil) { self.mark = mark; self.start = start; self.end = end }
}

/// Text shown over a video for a time. The position is the text's center, from 0 to 1 across and down the picture.
public struct VideoText: Codable, Sendable, Equatable {
    public var text: String
    public var x: Double = 0.5
    public var y: Double = 0.85
    /// Letter height as a share of the picture's height.
    public var size: Double = 0.06
    public var color: String = "#FFFFFF"
    /// One of VideoTextRenderer.fonts.
    public var font: String = "rounded"
    /// A soft dark box behind the text, so it reads on any picture.
    public var box: Bool = true
    public var start: Double = 0
    public var end: Double? = nil
    public init(text: String, start: Double = 0, end: Double? = nil) { self.text = text; self.start = start; self.end = end }
}

public struct VideoRedaction: Codable, Sendable {
    public var rect: EditRect
    public var start: Double
    public var end: Double?
    public init(rect: EditRect, start: Double = 0, end: Double? = nil) { self.rect=rect;self.start=start;self.end=end }
}

/// Compress strength. Each file type turns the level into its own settings, so one level gives
/// a similar trade-off for images, video, audio and PDF.
public enum CompressionLevel: String, Codable, Sendable, CaseIterable {
    case high, smaller, smallest
    /// Reads a stored preference. Older builds stored "balanced" (the default) and "strong".
    public init(stored value: String?) {
        switch value { case "high": self = .high; case "smallest", "strong": self = .smallest; default: self = .smaller }
    }
    public var title: String { switch self { case .high: return "High quality"; case .smaller: return "Smaller"; case .smallest: return "Smallest" } }
    public var summary: String {
        switch self {
        case .high: return "Hard to see any change. Saves less space."
        case .smaller: return "Good quality for sharing. Saves a lot of space."
        case .smallest: return "Visible quality loss. Saves the most space."
        }
    }
    /// JPEG, HEIC, WebP and AVIF encoder quality.
    public var imageQuality: Double { switch self { case .high: return 0.85; case .smaller: return 0.7; case .smallest: return 0.55 } }
    /// x264 constant rate factor: lower is better quality.
    public var x264CRF: Int { switch self { case .high: return 21; case .smaller: return 25; case .smallest: return 29 } }
    /// libvpx-vp9 constant quality.
    public var vp9CRF: Int { switch self { case .high: return 31; case .smaller: return 36; case .smallest: return 41 } }
    /// MPEG-4 Part 2 and WMV quantizer: lower is better quality.
    public var mpeg4Quantizer: Int { switch self { case .high: return 3; case .smaller: return 5; case .smallest: return 8 } }
    /// Stereo audio bitrate in bits per second.
    public var audioBitrate: Int { switch self { case .high: return 160_000; case .smaller: return 128_000; case .smallest: return 96_000 } }
    /// Resolution and JPEG quality for PDF pages that Compress turns into images.
    public var pdfRasterDPI: Double { switch self { case .high: return 200; case .smaller: return 150; case .smallest: return 110 } }
    public var pdfRasterQuality: Double { switch self { case .high: return 0.8; case .smaller: return 0.65; case .smallest: return 0.5 } }
}

public struct OperationOptions: Codable, Sendable {
    /// Optional source encoding for subtitle and TXT imports; nil preserves automatic detection.
    public var textEncoding: String? = nil
    public var quality: Double = 0.8
    public var audioBitrate: Int = 256
    public var audioSampleDepth: String = "matchSource"
    public var videoMaxHeight: Int = 0
    public var gifFrameRate: Int = 15
    public var gifMaxWidth: Int = 960
    public var preserveMetadata: Bool = true
    public var compressionPreset: String = "balanced"
    /// Compress: the strength level. Nil keeps the older behaviour that `quality` controls.
    public var compressionLevel: CompressionLevel? = nil
    /// Compress: keep every pixel and sample. Nar only re-packs data and removes metadata;
    /// size and level settings do not apply.
    public var losslessCompression: Bool = false
    public var targetBytes: Int64? = nil
    /// Percentage reduction: 20 means at most 80% of the original bytes.
    public var percentage: Double? = nil
    /// Compress: resize each image to this fraction of its own size (0.5 = half).
    public var imageScale: Double? = nil
    /// Compress: shrink each image so its longest edge is at most this many pixels.
    public var imageMaxEdge: Int? = nil
    public var width: Int? = nil
    public var height: Int? = nil
    public var crop: EditRect? = nil
    public var rotation: Int = 0
    public var brightness: Double = 0
    public var contrast: Double = 1
    public var saturation: Double = 1
    public var flipHorizontal: Bool = false
    public var start: Double = 0
    public var end: Double? = nil
    public var speed: Double = 1
    public var channels: Int = 2
    public var targetLoudness: Double = -16
    public var loudnessRange: Double = 11
    public var truePeak: Double = -1.5
    public var leftVolume: Double = 1
    public var rightVolume: Double = 1
    public var splitPoints: [Double] = []
    public var equalClips: Int? = nil
    /// Zero-based segment indices after sorting the split points, before any removals.
    public var discardedClips: [Int] = []
    public var joinSplitClips: Bool = false
    public var audioRedactions: [TimeRange] = []
    public var trimSilence: Bool = false
    public var silenceThresholdDb: Double = -50
    public var visualizationStyle: String = "waveform"
    public var visualizationImage: URL? = nil
    public var videoRedactions: [VideoRedaction] = []
    public var splitInterval: Double = 30
    public var snapshotTimes: [Double] = [0]
    public var pageRanges: String = ""
    public var pagesPerFile: Int = 1
    public var pdfPageOrder: [Int] = []
    public var pdfPageRotations: [Int: Int] = [:]
    public var pdfUniformWidth: Bool = false
    public var epubLayout: String = "reflowable"
    public var pdfOfficeLayout: String = "editable"
    public var dpi: Int = 300
    public var password: String = ""
    public var metadata: [String: String] = [:]
    public var metadataRemoveAll: Bool = false
    public var annotations: [Annotation] = []
    public var imageAdjustments: ImageAdjustments = .init()
    public var imageFrame: ImageFrameOptions? = nil
    public var collage: CollageOptions? = nil
    public var imageAnnotations: [ImageAnnotation] = []
    public var imageRedaction: ImageRedactionOptions? = nil
    public var imageMetadata: ImageMetadataOptions? = nil
    public var redactions: [EditRect] = []
    public var redactionMode: String = "blur"
    /// 0 is the lightest redaction and 100 the harshest. Nil keeps the former fixed strength.
    public var redactionStrength: Double? = nil
    /// Trim Video: seconds of fade from and to black (with the sound) at the start and end.
    public var fadeIn: Double? = nil
    public var fadeOut: Double? = nil
    /// Edit Video: leave the sound out.
    public var removeAudio: Bool? = nil
    /// Edit Audio: make quiet and loud parts even (the usual -16 LUFS loudness).
    public var normalizeLoudness: Bool? = nil
    /// Edit Audio: 1 for mono, 2 for stereo; nil keeps the recording's channels.
    public var outputChannels: Int? = nil
    /// Edit Video: sound level, where 1 is as recorded and 2 sounds clearly louder (four times the signal, +12 dB).
    public var volume: Double? = nil
    /// Edit Video: text shown over the picture.
    public var videoTexts: [VideoText] = []
    /// Edit Video: drawn marks shown over the picture.
    public var videoMarks: [VideoMark] = []
    /// Edit Video: light and color.
    public var videoLook: VideoLook? = nil
    /// Video frames: "png" (default) or "jpg".
    public var snapshotFormat: String? = nil
    public var backgroundColor: String = "#FFFFFF"
    public var padding: Int = 32
    public var cornerRadius: Int = 16
    public var collageColumns: Int = 2
    public var audioMode: String = "bleep"
    public var outputDirectory: URL? = nil
    public var revealInFinder: Bool = true
    /// Save over each original: the original goes to the Trash and the result takes its place.
    public var replaceOriginals: Bool = false
    /// Convert: name each one-file result by this pattern (see `NamePattern`). Nil keeps the original's name.
    public var renamePattern: String? = nil
    public init() {}
}

public enum Operation: Sendable {
    case convert(String)
    case tool(ToolKind)
    /// Moves the files to `OperationOptions.outputDirectory`.
    case move
    public var title: String { switch self { case .convert(let f): return "Convert to \(f.uppercased())"; case .tool(let t): return t.title; case .move: return "Move" } }
}

public struct ConversionRequest: Sendable {
    public var inputs: [URL]
    public var operation: Operation
    public var options: OperationOptions
    public init(inputs: [URL], operation: Operation, options: OperationOptions = .init()) { self.inputs=inputs; self.operation=operation; self.options=options }
}

public enum NarError: LocalizedError {
    case invalidInput(String), unsupported(String), failed(String), cancelled, missingDependency(String)
    public var errorDescription: String? {
        switch self {
        case .invalidInput(let s), .unsupported(let s), .failed(let s): return s
        case .cancelled: return "The operation was cancelled."
        case .missingDependency(let s): return "Required local component is missing: \(s)"
        }
    }
}

/// A fraction in 0...1, or OperationProgress.indeterminate when the current
/// stage has no measurable total. Labels describe real work, not a timer estimate.
public typealias ProgressHandler = @Sendable (Double, String) -> Void

public final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.lock(); cancelled=true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    public func check() throws { if isCancelled { throw NarError.cancelled } }
}
