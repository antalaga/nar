import Foundation

public enum FeatureCatalog {
    public static let conversionMatrix: [String: [String]] = [
        "jpg": ["png", "webp", "heic", "tiff", "avif", "bmp", "pdf"],
        "png": ["jpg", "webp", "heic", "tiff", "avif", "bmp", "pdf"],
        "webp": ["jpg", "png", "heic", "tiff", "avif", "bmp", "pdf"],
        "heic": ["jpg", "png", "webp", "tiff", "avif", "bmp", "pdf"],
        "tiff": ["jpg", "png", "webp", "heic", "avif", "bmp", "pdf"],
        "svg": ["jpg", "png", "webp", "heic", "tiff", "avif", "bmp", "pdf"],
        "avif": ["jpg", "png", "webp", "heic", "tiff", "bmp", "pdf"],
        "bmp": ["jpg", "png", "webp", "heic", "tiff", "avif", "pdf"],
        "psd": ["jpg", "png", "webp", "heic", "tiff", "avif", "bmp", "pdf"],
        "raw": ["jpg", "png", "webp", "heic", "tiff", "avif", "bmp", "pdf"],
        "mp3": ["m4a", "wav", "flac", "ogg", "opus", "aiff", "wma"],
        "aac": ["mp3", "m4a", "wav", "flac", "ogg", "opus", "aiff", "wma"],
        "m4a": ["mp3", "wav", "flac", "ogg", "opus", "aiff", "wma"],
        "wav": ["mp3", "m4a", "flac", "ogg", "opus", "aiff", "wma"],
        "flac": ["mp3", "m4a", "wav", "ogg", "opus", "aiff", "wma"],
        "ogg": ["mp3", "m4a", "wav", "flac", "opus", "aiff", "wma"],
        "opus": ["mp3", "m4a", "wav", "flac", "ogg", "aiff", "wma"],
        "aiff": ["mp3", "m4a", "wav", "flac", "ogg", "opus", "wma"],
        "wma": ["mp3", "m4a", "wav", "flac", "ogg", "opus", "aiff"],
        "mp4": ["mov", "mkv", "webm", "avi", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "m4v": ["mp4", "mov", "mkv", "webm", "avi", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "mov": ["mp4", "mkv", "webm", "avi", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "mkv": ["mp4", "mov", "webm", "avi", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "webm": ["mp4", "mov", "mkv", "avi", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "avi": ["mp4", "mov", "mkv", "webm", "wmv", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "wmv": ["mp4", "mov", "mkv", "webm", "avi", "gif", "mp3", "m4a", "wav", "flac", "ogg"],
        "gif": ["mp4", "mov", "mkv", "webm", "avi", "wmv"],
        "pdf": ["docx", "pages", "pptx", "xlsx", "jpg", "png", "epub", "txt", "md"],
        "ppt": ["pdf", "jpg", "png"],
        "pptx": ["pdf", "jpg", "png"],
        "docx": ["pages", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "doc": ["docx", "pages", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "odt": ["docx", "pages", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "pages": ["docx", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "md": ["docx", "pages", "pdf", "txt", "html", "epub", "png", "jpg"],
        "rtf": ["docx", "pages", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "rtfd": ["docx", "pages", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "textclipping": ["docx", "pages", "pdf", "txt", "md", "html", "epub", "png", "jpg"],
        "html": ["pdf"],
        "epub": ["pdf", "docx", "pages", "txt", "md", "html"],
        "txt": ["docx", "pages", "pdf", "md", "html", "epub", "jpg", "png"],
        "xlsx": ["ods", "csv", "tsv", "pdf"],
        "xls": ["xlsx", "ods", "csv", "tsv", "pdf"],
        "ods": ["xlsx", "csv", "tsv", "pdf"],
        "csv": ["xlsx", "ods", "tsv", "pdf"],
        "tsv": ["xlsx", "ods", "csv", "pdf"],
        "srt": ["vtt", "txt"],
        "vtt": ["srt", "txt"],
        "zip": ["tar", "gz"],
        "tar": ["zip", "gz"],
        "gz": ["zip", "tar"],
        "rar": ["zip", "tar", "gz"],
    ]
    public static let toolSymbols: [ToolKind: String] = [
        .compress: "arrow.down.right.and.arrow.up.left",
        .removeMetadata: "tag",
        .editImage: "slider.horizontal.3",
        .annotateImage: "pencil.and.outline",
        .frameImage: "photo.artframe",
        .cropImage: "crop",
        .normalizeAudio: "waveform",
        .muteVideo: "speaker.slash.fill",
        .trimVideo: "scissors",
        .splitPDF: "rectangle.split.2x1",
        .organizePDF: "square.grid.2x2",
        .extractArchive: "archivebox",
        .createPDF: "doc.badge.plus",
        .mergePDF: "doc.on.doc",
        .cropVideo: "crop",
        .changeVideoSpeed: "speedometer",
        .joinVideos: "film.stack",
        .videoSnapshots: "camera",
        .splitVideo: "film",
        .audioToVideo: "waveform",
        .trimAudio: "scissors",
        .audioChannels: "hifispeaker.2",
        .createCollage: "rectangle.3.group",
        .redactImage: "eye.slash",
        .redactVideo: "eye.slash",
        .editVideo: "film",
        .editAudio: "waveform",
        .redactAudio: "waveform.badge.minus",
        .readQRCode: "text.viewfinder",
    ]
    public static let toolNames: [ToolKind: String] = [
        .compress: "Compress",
        .removeMetadata: "Metadata",
        .editImage: "Edit Photo",
        .annotateImage: "Annotate Photo",
        .frameImage: "Add BG",
        .cropImage: "Crop Image",
        .normalizeAudio: "Normalize Volume",
        .muteVideo: "Remove Audio",
        .trimVideo: "Trim Video",
        .splitPDF: "Split PDF",
        .organizePDF: "Organize PDF",
        .extractArchive: "Extract Archive",
        .createPDF: "Create PDF",
        .mergePDF: "Merge PDFs",
        .cropVideo: "Crop Video",
        .changeVideoSpeed: "Change Video Speed",
        .joinVideos: "Join Videos",
        .videoSnapshots: "Video Snapshots",
        .splitVideo: "Split Video",
        .audioToVideo: "Audio Visualizer",
        .trimAudio: "Trim Audio",
        .audioChannels: "Convert Audio Channels",
        .createCollage: "Create Collage",
        .redactImage: "Redact Photo",
        .redactVideo: "Redact Video",
        .editVideo: "Edit Video",
        .editAudio: "Edit Audio",
        .redactAudio: "Bleep Audio",
        .readQRCode: "Read Text",
    ]
    public static let singleTools: [String: [ToolKind]] = [
        "jpg": [.compress, .removeMetadata, .editImage, .annotateImage, .frameImage, .cropImage, .redactImage],
        "png": [.compress, .removeMetadata, .editImage, .annotateImage, .frameImage, .cropImage, .redactImage],
        "webp": [.compress, .removeMetadata, .editImage, .annotateImage, .frameImage, .cropImage, .redactImage],
        "heic": [.compress, .removeMetadata, .editImage, .annotateImage, .frameImage, .cropImage, .redactImage],
        "tiff": [.compress, .removeMetadata, .editImage, .annotateImage, .frameImage, .cropImage, .redactImage],
        "svg": [],
        "avif": [],
        "raw": [],
        "psd": [],
        "bmp": [],
        "mp3": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "m4a": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "wav": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "flac": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "aac": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "ogg": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "opus": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "aiff": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "wma": [.compress, .removeMetadata, .editAudio, .normalizeAudio, .audioToVideo, .trimAudio, .audioChannels, .redactAudio],
        "mp4": [.compress, .removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .splitVideo, .redactVideo],
        "m4v": [.compress, .removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .splitVideo, .redactVideo],
        "mov": [.compress, .removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .splitVideo, .redactVideo],
        "mkv": [.compress, .removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .splitVideo, .redactVideo],
        "webm": [.compress, .removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .splitVideo, .redactVideo],
        "avi": [.compress, .removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .redactVideo],
        "wmv": [.removeMetadata, .editVideo, .muteVideo, .trimVideo, .cropVideo, .changeVideoSpeed, .videoSnapshots, .splitVideo, .redactVideo],
        "gif": [.removeMetadata],
        "pdf": [.compress, .removeMetadata, .splitPDF, .organizePDF],
        "ppt": [],
        "pptx": [],
        "doc": [],
        "odt": [],
        "docx": [],
        "pages": [],
        "md": [],
        "rtf": [],
        "rtfd": [],
        "textclipping": [],
        "html": [],
        "epub": [],
        "txt": [],
        "xlsx": [],
        "xls": [],
        "ods": [],
        "csv": [],
        "tsv": [],
        "srt": [],
        "vtt": [],
        "zip": [.extractArchive],
        "tar": [.extractArchive],
        "gz": [.extractArchive],
        "rar": [.extractArchive],
    ]
    public static let multipleTools: [String: [ToolKind]] = [
        "jpg": [.compress, .removeMetadata, .cropImage, .createPDF, .createCollage],
        "png": [.compress, .removeMetadata, .cropImage, .createPDF, .createCollage],
        "webp": [.compress, .removeMetadata, .cropImage, .createPDF, .createCollage],
        "heic": [.compress, .removeMetadata, .cropImage, .createPDF, .createCollage],
        "tiff": [.compress, .removeMetadata, .cropImage, .createPDF, .createCollage],
        "svg": [.createPDF, .createCollage],
        "avif": [],
        "raw": [],
        "psd": [],
        "bmp": [],
        "mp3": [.compress, .removeMetadata, .normalizeAudio],
        "m4a": [.compress, .removeMetadata, .normalizeAudio],
        "wav": [.compress, .removeMetadata, .normalizeAudio],
        "flac": [.compress, .removeMetadata, .normalizeAudio],
        "aac": [.compress, .removeMetadata, .normalizeAudio],
        "ogg": [.compress, .removeMetadata, .normalizeAudio],
        "opus": [.compress, .removeMetadata, .normalizeAudio],
        "aiff": [.compress, .removeMetadata, .normalizeAudio],
        "wma": [.compress, .removeMetadata, .normalizeAudio],
        "mp4": [.compress, .removeMetadata, .muteVideo, .joinVideos],
        "m4v": [.compress, .removeMetadata, .muteVideo, .joinVideos],
        "mov": [.compress, .removeMetadata, .muteVideo, .joinVideos],
        "mkv": [.compress, .removeMetadata, .muteVideo, .joinVideos],
        "webm": [.compress, .removeMetadata, .muteVideo, .joinVideos],
        "avi": [.compress, .removeMetadata, .muteVideo, .joinVideos],
        "wmv": [.removeMetadata, .muteVideo, .joinVideos],
        "gif": [.removeMetadata],
        "pdf": [.compress, .removeMetadata, .splitPDF, .mergePDF],
        "ppt": [],
        "pptx": [],
        "doc": [],
        "odt": [],
        "docx": [],
        "pages": [],
        "md": [],
        "rtf": [],
        "rtfd": [],
        "textclipping": [],
        "html": [],
        "epub": [],
        "txt": [],
        "xlsx": [],
        "xls": [],
        "ods": [],
        "csv": [],
        "tsv": [],
        "srt": [],
        "vtt": [],
        "zip": [.extractArchive],
        "tar": [.extractArchive],
        "gz": [.extractArchive],
        "rar": [.extractArchive],
    ]
    /// Camera RAW photos. macOS opens them; Nar never saves over them.
    public static let rawPhotos: Set<String> = ["raw", "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "rwl", "3fr", "erf"]
    public static func normalizedExtension(_ url: URL) -> String { normalizedExtension(url.pathExtension) }
    public static func normalizedExtension(_ pathExtension: String) -> String {
        let ext = pathExtension.lowercased()
        return ["jpeg":"jpg", "tif":"tiff", "heif":"heic", "aif":"aiff", "markdown":"md", "htm":"html", "gzip":"gz", "tgz":"gz"][ext] ?? (rawPhotos.contains(ext) ? "raw":ext)
    }
    /// What a selection with a folder in it can become: one archive with everything in it.
    public static let folderFormats = ["zip", "tar", "gz"]
    public static func hasFolder(_ inputs: [URL]) -> Bool { inputs.contains(where: isOrdinaryFolder) }
    public static func formats(for inputs: [URL]) -> [String] {
        guard !hasFolder(inputs) else { return folderFormats }
        return formats(forExtensions:inputs.map(normalizedExtension))
    }
    /// The order of formats in the wheel, the same for every file: documents, pictures, videos, sound, archives.
    /// In each kind the everyday formats come first.
    private static let wheelFormats = ["docx", "pages", "pptx", "xlsx", "ods", "csv", "tsv", "srt", "vtt", "txt", "md", "html", "epub",
                                       "jpg", "png", "heic", "webp", "avif", "tiff",
                                       "mp4", "mov", "mkv", "webm", "gif",
                                       "mp3", "m4a", "wav", "flac", "aiff", "ogg",
                                       "zip", "tar", "gz"]
    /// PDF is first for a document. For pictures it is last, after the other pictures.
    public static func wheelOrder(_ formats: [String], pictures: Bool) -> [String] {
        let order = pictures ? wheelFormats + ["pdf"] : ["pdf"] + wheelFormats
        return order.filter(formats.contains) + formats.filter { !order.contains($0) }
    }
    public static func tools(for inputs: [URL]) -> [ToolKind] {
        guard inputs.allSatisfy({ !isOrdinaryFolder($0) }) else { return [] }
        return tools(forExtensions:inputs.map(normalizedExtension))
    }
    /// The same choices from normalized extensions alone, one per selected file. Nothing is read
    /// from disk, so the answer cannot depend on what a path happens to name.
    public static func formats(forExtensions extensions:[String]) -> [String] {
        guard let first=extensions.first else { return [] }
        return (conversionMatrix[first] ?? []).filter { format in extensions.allSatisfy { (conversionMatrix[$0] ?? []).contains(format) } }
    }
    public static func tools(forExtensions extensions:[String]) -> [ToolKind] {
        guard let first=extensions.first else { return [] }
        let dictionary = extensions.count>1 ? multipleTools : singleTools
        var tools=(dictionary[first] ?? []).filter { tool in extensions.allSatisfy { (dictionary[$0] ?? []).contains(tool) } }
        // The native 2.0.2 bundle declares this additional tool beyond the site's 26.
        if extensions.allSatisfy(QRCodeEngine.supports(pathExtension:)) { tools.append(.readQRCode) }
        return tools
    }
    private static func isOrdinaryFolder(_ url:URL)->Bool { ((try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) ?? false) && !["rtfd","pages"].contains(normalizedExtension(url)) }
}
