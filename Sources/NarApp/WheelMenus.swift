import AppKit
import NarCore

/// The four groups on the first layer of the file wheel. They always keep the same places.
enum WheelGroup:String,CaseIterable {
    case convert,change,send,info
    var title:String { rawValue.capitalized }
    var symbol:String { switch self { case .convert:return "arrow.triangle.2.circlepath";case .change:return "wand.and.stars";case .send:return "paperplane";case .info:return "info.circle" } }
}

/// One group with the items its second layer shows. A group without items is grey.
struct WheelMenu {
    var group:WheelGroup
    var items:[WheelItem]
}

/// What the file wheel offers. Each item is in one group only.
enum WheelMenus {
    /// Old formats that few people save today stay out of the wheel. The nar command still saves them.
    static let rareFormats:Set<String>=["bmp","wma","opus","avi","wmv"]
    /// Sound that is already compressed gains nothing in these formats; the file only gets bigger.
    /// WAV stays for all sound, because many editors need it.
    static let losslessSound:Set<String>=["flac","aiff"]
    static let compressedSound:Set<String>=["mp3","aac","m4a","ogg","opus","wma"]
    static let plainText:Set<String>=["txt","md","textclipping"]
    /// The tools in Change, in wheel order, with their short names. Compress fits nearly every file, so it is always first.
    /// Tools that belong together are next to each other. The editors hold the rest: crop, trim, redact and more.
    static let one:[(ToolKind,String)]=[(.compress,"Compress"),(.editImage,"Edit"),(.editVideo,"Edit"),(.editAudio,"Edit"),(.organizePDF,"Organize"),(.splitVideo,"Split"),(.splitPDF,"Split"),(.extractArchive,"Extract")]
    static let several:[(ToolKind,String)]=[(.compress,"Compress"),(.createPDF,"Create PDF"),(.createCollage,"Collage"),(.joinVideos,"Join"),(.mergePDF,"Merge"),(.extractArchive,"Extract")]

    @MainActor static func menus(for urls:[URL])->[WheelMenu] {
        WheelGroup.allCases.map { WheelMenu(group:$0,items:items($0,for:urls)) }
    }
    static func formats(for urls:[URL])->[String] {
        let types=Set(urls.map(FeatureCatalog.normalizedExtension))
        var hidden=rareFormats
        if !types.isDisjoint(with:compressedSound) { hidden.formUnion(losslessSound) }
        // From a video: MP3 and M4A to listen to, WAV to edit.
        if urls.contains(where:{ FileCategory.detect($0) == .video }) { hidden.formUnion(losslessSound);hidden.insert("ogg") }
        // A GIF has no sound and is short: the formats for the web and for Apple apps are enough.
        if types.contains("gif") { hidden.insert("mkv") }
        // A picture of plain text has no use. PDF keeps the page.
        if !types.isDisjoint(with:plainText) { hidden.formUnion(["jpg","png"]) }
        return FeatureCatalog.wheelOrder(FeatureCatalog.formats(for:urls).filter { !hidden.contains($0) },pictures:urls.first.map(FileCategory.detect) == .image)
    }
    @MainActor static func items(_ group:WheelGroup,for urls:[URL])->[WheelItem] {
        let tools=FeatureCatalog.tools(for:urls)
        switch group {
        case .convert:
            return formats(for:urls).map { WheelItem(title:$0 == "gz" ? "GZIP":$0.uppercased(),operation:.convert($0)) }
        case .change:
            return (urls.count>1 ? several:one).filter { tools.contains($0.0) }.map { WheelItem(title:$0.1,symbol:FeatureCatalog.toolSymbols[$0.0],operation:.tool($0.0)) }
        case .send:
            // Trash is last, so a quick drop on the first item never deletes.
            return [.airDrop,.move,.float,.trash].map(action)
        case .info:
            // Every file and folder has Metadata. Where Nar cannot edit it, the item shows size, kind and dates.
            var items=[tools.contains(.removeMetadata) ? WheelItem(title:"Metadata",symbol:FeatureCatalog.toolSymbols[.removeMetadata],operation:.tool(.removeMetadata)):action(.info)]
            if tools.contains(.readQRCode) { items.append(WheelItem(title:"Read Text",symbol:FeatureCatalog.toolSymbols[.readQRCode],operation:.tool(.readQRCode))) }
            // Both Metadata windows have Copy Path. Chat shows only when an AI service is connected and in use.
            if AIConnectionStore.shared.hasActiveService { var chat=action(.chat);chat.title="Chat";items.append(chat) }
            return items
        }
    }
    /// The choices for a dragged web link: one ring with short names, like the file wheel.
    static func web(_ urls:[URL])->[WheelItem] {
        let media=WebMediaDragPayload.parse(urls:urls.map(\.absoluteString))
        let video=media?.videoURL != nil,photos=media?.isInstagramPhotoPost == true,image=media?.imageURL != nil
        var items=[WheelItem(title:photos ? "Photos":video ? "Video":image ? "Image":"Download",symbol:photos ? "photo.on.rectangle":video ? "play.rectangle":image ? "photo":"arrow.down.circle",webAction:.download)]
        if video,image { items.append(WheelItem(title:"Cover",symbol:"photo",webAction:.thumbnail)) }
        if !photos,video || !image { items.append(WheelItem(title:"MP3",symbol:"waveform",webAction:.audio)) }
        items.append(WheelItem(title:"PDF",symbol:"doc.richtext",webAction:.pagePDF))
        return items
    }
    private static func action(_ action:FileAction)->WheelItem { WheelItem(title:action.title,symbol:action.symbol,action:action) }
}

/// The wheel's colors, from the app's accent.
enum WheelColor {
    static var highlight:NSColor { NarAccent.color }
    /// White on a dark accent, and a dark tone of the accent on a light one.
    static var ink:NSColor {
        guard let c=highlight.usingColorSpace(.sRGB) else { return .white }
        return 0.299*c.redComponent+0.587*c.greenComponent+0.114*c.blueComponent > 0.62 ? NarAccent.tone(0.86,0.36):.white
    }
}
