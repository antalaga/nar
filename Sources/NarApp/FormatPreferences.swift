import Foundation
import Combine
import AppKit
import NarCore

enum OutputQuality: String, Codable, CaseIterable, Identifiable {
    case smaller, balanced, higher
    var id:String { rawValue }
    var title:String { switch self { case .smaller:return "Smaller File";case .balanced:return "Balanced";case .higher:return "Higher Quality" } }
    var value:Double { switch self { case .smaller:return 0.45;case .balanced:return 0.8;case .higher:return 0.95 } }
}

/// The settings one format uses. A nil value follows the General page; a value is that format's own choice.
struct OutputFormatProfile: Codable, Equatable {
    var quality:OutputQuality? = nil
    var preserveMetadata:Bool? = nil
    /// Nil follows General, false keeps the name, true renames by `renamePattern` (or General's pattern when that is nil).
    var rename:Bool? = nil
    var renamePattern:String? = nil
    var audioBitrate:Int? = nil
    var videoMaxHeight:Int? = nil
    var audioSampleDepth="matchSource"
    var gifFrameRate=15
    var gifMaxWidth=960
    var compressionPreset="balanced"
    var epubLayout="reflowable"
    var pdfOfficeLayout="editable"
    /// MOV is often kept for editing, so it saves at higher quality unless the owner picks another.
    init(format:String="") { if format.lowercased()=="mov" { quality = .higher } }
    private enum CodingKeys:String,CodingKey { case quality,preserveMetadata,rename,renamePattern,audioBitrate,audioSampleDepth,videoMaxHeight,gifFrameRate,gifMaxWidth,compressionPreset,epubLayout,pdfOfficeLayout }
    init(from decoder:Decoder) throws {
        self.init();let c=try decoder.container(keyedBy:CodingKeys.self)
        quality=try c.decodeIfPresent(OutputQuality.self,forKey:.quality)
        preserveMetadata=try c.decodeIfPresent(Bool.self,forKey:.preserveMetadata)
        rename=try c.decodeIfPresent(Bool.self,forKey:.rename)
        renamePattern=try c.decodeIfPresent(String.self,forKey:.renamePattern)
        audioBitrate=try c.decodeIfPresent(Int.self,forKey:.audioBitrate)
        videoMaxHeight=try c.decodeIfPresent(Int.self,forKey:.videoMaxHeight)
        audioSampleDepth=try c.decodeIfPresent(String.self,forKey:.audioSampleDepth) ?? "matchSource"
        gifFrameRate=try c.decodeIfPresent(Int.self,forKey:.gifFrameRate) ?? 15
        gifMaxWidth=try c.decodeIfPresent(Int.self,forKey:.gifMaxWidth) ?? 960
        compressionPreset=try c.decodeIfPresent(String.self,forKey:.compressionPreset) ?? "balanced"
        epubLayout=try c.decodeIfPresent(String.self,forKey:.epubLayout) ?? "reflowable"
        pdfOfficeLayout=try c.decodeIfPresent(String.self,forKey:.pdfOfficeLayout) ?? "editable"
    }
}

/// The General page: what every format uses unless its own page picks another value.
struct GeneralFormatSettings:Equatable, Codable {
    var quality:OutputQuality = .balanced
    var preserveMetadata=true
    var rename=false
    var renamePattern=NamePattern.standard
    var audioBitrate=256
    var videoMaxHeight=0
    /// How Word and Pages files are made from a PDF: editable text, or the pages as they look.
    var documentLayout="editable"
    /// How an EPUB is made from a PDF: text that flows, or the pages as they look.
    var epubLayout="reflowable"
}

@MainActor final class FormatPreferences:ObservableObject {
    static let shared=FormatPreferences()
    private let defaults:UserDefaults
    @Published private(set) var revision=0
    init(defaults:UserDefaults = .standard) { self.defaults=defaults }
    static func normalize(_ format:String)->String {
        let f=format.lowercased()
        return ["jpeg":"jpg","tif":"tiff","heif":"heic","aif":"aiff","gzip":"gz","markdown":"md"][f] ?? f
    }
    private func key(_ format:String)->String { "conversionProfile."+Self.normalize(format) }
    func profile(for format:String)->OutputFormatProfile {
        guard let data=defaults.data(forKey:key(format)),let value=try? JSONDecoder().decode(OutputFormatProfile.self,from:data) else { return .init(format:Self.normalize(format)) }
        return value
    }
    func save(_ profile:OutputFormatProfile,for format:String) {
        guard let data=try? JSONEncoder().encode(profile) else { return }
        defaults.set(data,forKey:key(format));revision += 1
    }
    func restoreDefaults(for format:String) { defaults.removeObject(forKey:key(format));revision += 1 }

    struct Preset: Codable {
        let settings: GeneralFormatSettings
        let photoStrength: String
        let videoStrength: String
        let photoSize: String
    }

    var presets: [String: Preset] {
        get {
            guard let data = defaults.data(forKey: "formatPresets") else { return [:] }
            return (try? JSONDecoder().decode([String: Preset].self, from: data)) ?? [:]
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: "formatPresets")
            revision += 1
        }
    }

    var formatPresets: [String: String] {
        get { defaults.dictionary(forKey: "presetByOutput") as? [String: String] ?? [:] }
        set {
            defaults.set(newValue, forKey: "presetByOutput")
            revision += 1
        }
    }

    func removePreset(_ name: String) {
        formatPresets = formatPresets.filter { $0.value != name }
        presets.removeValue(forKey: name)
    }

    func savePreset(_ name: String) {
        presets[name] = Preset(settings: general, photoStrength: imageCompressionStrength,
                               videoStrength: videoCompressionStrength, photoSize: imageCompressionSize)
    }

    func applyPreset(_ name: String) {
        guard let preset = presets[name] else { return }
        defaults.set(preset.photoStrength, forKey: "defaultImageCompressionStrength")
        defaults.set(preset.videoStrength, forKey: "defaultVideoCompressionStrength")
        defaults.set(preset.photoSize, forKey: "defaultImageCompressionSize")
        saveGeneral(preset.settings)
    }

    private enum GeneralKey { static let quality="generalQuality",metadata="generalPreserveMetadata",rename="renameConverted",pattern="renamePattern",bitrate="generalAudioBitrate",height="generalVideoMaxHeight",document="generalDocumentLayout",epub="generalEPUBLayout" }
    var general:GeneralFormatSettings {
        var value=GeneralFormatSettings()
        if let raw=defaults.string(forKey:GeneralKey.quality),let quality=OutputQuality(rawValue:raw) { value.quality=quality }
        if defaults.object(forKey:GeneralKey.metadata) != nil { value.preserveMetadata=defaults.bool(forKey:GeneralKey.metadata) }
        value.rename=defaults.bool(forKey:GeneralKey.rename)
        if let pattern=defaults.string(forKey:GeneralKey.pattern) { value.renamePattern=pattern }
        if defaults.object(forKey:GeneralKey.bitrate) != nil { value.audioBitrate=defaults.integer(forKey:GeneralKey.bitrate) }
        if defaults.object(forKey:GeneralKey.height) != nil { value.videoMaxHeight=defaults.integer(forKey:GeneralKey.height) }
        if let layout=defaults.string(forKey:GeneralKey.document) { value.documentLayout=layout }
        if let layout=defaults.string(forKey:GeneralKey.epub) { value.epubLayout=layout }
        return value
    }
    func saveGeneral(_ value:GeneralFormatSettings) {
        defaults.set(value.quality.rawValue,forKey:GeneralKey.quality)
        defaults.set(value.preserveMetadata,forKey:GeneralKey.metadata)
        defaults.set(value.rename,forKey:GeneralKey.rename)
        defaults.set(value.renamePattern,forKey:GeneralKey.pattern)
        defaults.set(value.audioBitrate,forKey:GeneralKey.bitrate)
        defaults.set(value.videoMaxHeight,forKey:GeneralKey.height)
        defaults.set(value.documentLayout,forKey:GeneralKey.document)
        defaults.set(value.epubLayout,forKey:GeneralKey.epub)
        revision += 1
    }
    func restoreGeneralDefaults() {
        formatPresets = [:]
        for key in [GeneralKey.quality,GeneralKey.metadata,GeneralKey.rename,GeneralKey.pattern,GeneralKey.bitrate,GeneralKey.height,GeneralKey.document,GeneralKey.epub,"defaultImageCompressionStrength","defaultImageCompressionSize","defaultVideoCompressionStrength","conversionOriginal"] { defaults.removeObject(forKey:key) }
        // Older versions kept choices per format. Those are gone, so clear what is left of them.
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("conversionProfile.") { defaults.removeObject(forKey:key) }
        revision += 1
    }

    /// The options a conversion to `format` uses. One set of choices serves every format; the
    /// rarely changed details (GIF size, archive compression) keep their good defaults.
    func options(for format:String)->OperationOptions {
        let profile = OutputFormatProfile()
        let id = Self.normalize(format)
        let general = formatPresets[id].flatMap { presets[$0]?.settings } ?? self.general
        var options=OperationOptions()
        options.quality=(profile.quality ?? general.quality).value
        options.preserveMetadata=profile.preserveMetadata ?? general.preserveMetadata
        options.renamePattern=FormatPreferenceItem.takesCaptureDateName(id) ? Self.renamePattern(profile:profile,general:general):nil
        options.audioBitrate=profile.audioBitrate ?? general.audioBitrate
        options.audioSampleDepth=profile.audioSampleDepth
        options.videoMaxHeight=profile.videoMaxHeight ?? general.videoMaxHeight
        options.gifFrameRate=profile.gifFrameRate
        options.gifMaxWidth=profile.gifMaxWidth
        options.compressionPreset=profile.compressionPreset
        options.epubLayout=general.epubLayout
        options.pdfOfficeLayout=general.documentLayout
        return options
    }
    /// The pattern a format renames by, or nil when it keeps the original's name. Only photos and videos are renamed.
    static func renamePattern(profile:OutputFormatProfile,general:GeneralFormatSettings)->String? {
        switch profile.rename {
        case .some(false): return nil
        case .some(true): return profile.renamePattern ?? general.renamePattern
        case .none: return general.rename ? general.renamePattern:nil
        }
    }
    var imageCompressionStrength:String { defaults.string(forKey:"defaultImageCompressionStrength") ?? "balanced" }
    var imageCompressionSize:String { defaults.string(forKey:"defaultImageCompressionSize") ?? "original" }
    var videoCompressionStrength:String { defaults.string(forKey:"defaultVideoCompressionStrength") ?? "balanced" }
    func setCompression(_ value:String,key:String) { defaults.set(value,forKey:key);revision += 1 }
}

struct FormatPreferenceItem:Identifiable,Hashable {
    /// The Formats page entry for the shared settings.
    static let generalID="general"
    let id:String
    let group:String
    var title:String { switch id { case "gz":return "GZIP";case "md":return "Markdown";case "textclipping":return "Text Clipping";case "raw":return "Camera RAW";default:return id.uppercased() } }
    var isInputOnly:Bool { ["svg","psd","raw","ppt","xls","doc","odt","rtf","rtfd","textclipping","rar","aac","m4v"].contains(id) }
    var isOutputOnly:Bool { FeatureCatalog.conversionMatrix[id] == nil }
    /// Shown only for formats Nar can open but not save, or save but not open.
    var compatibilityLabel:String? { isInputOnly ? "Nar can open this format, but cannot save to it.":isOutputOnly ? "Nar can save to this format, but cannot open it.":nil }
    var symbol:String { switch group { case "Images":return "photo";case "Audio":return "waveform";case "Video":return "film";case "Archives":return "archivebox";case "Spreadsheets":return "tablecells";case "Subtitles":return "captions.bubble";default:return "doc.text" } }
    static let groups:[(String,[String])]=[
        ("Images",["jpg","png","webp","heic","tiff","svg","avif","bmp","psd","raw"]),
        ("Documents",["pdf","docx","doc","odt","pages","ppt","pptx","txt","md","rtf","rtfd","textclipping","html","epub"]),
        ("Spreadsheets",["xlsx","xls","ods","csv","tsv"]),
        ("Audio",["mp3","m4a","aac","wav","flac","ogg","opus","aiff","wma"]),
        ("Video",["mp4","mov","m4v","mkv","webm","avi","wmv","gif"]),
        ("Archives",["zip","tar","gz","rar"]),
        ("Subtitles",["srt","vtt"])
    ]
    static func takesCaptureDateName(_ id:String)->Bool {
        groups.contains { ($0.0=="Images" || $0.0=="Video") && $0.1.contains(id) }
    }
    static let all:[FormatPreferenceItem]=groups.flatMap { group,formats in formats.map{.init(id:$0,group:group)} }
}
