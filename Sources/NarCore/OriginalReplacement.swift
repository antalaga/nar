import Foundation
import ImageIO

/// One original that a result replaced. The original is in the Trash, so the change can be undone.
public struct Replacement:Sendable,Equatable {
    /// Where the original was before the save.
    public let original:URL
    /// Where the original is now, in the Trash.
    public let trashed:URL
    /// Where the result is now. It is the original's path when the format did not change.
    public let output:URL
}

/// The files a job made, and the originals it sent to the Trash.
public struct ConversionResult:Sendable {
    public var outputs:[URL]
    public var replacements:[Replacement]=[]
    /// Originals that were already as good as the result, so Nar kept them and saved nothing.
    public var unchanged:[URL]=[]
}

public enum OriginalReplacement {
    /// The capture date from the original's metadata, as `yyyyMMdd_HHmmss` in the time of the place
    /// where it was taken. Photos use EXIF; videos use their container tags. Nil when there is no date.
    public static func datedStem(for original:URL)->String? {
        if let stem=photoStem(for:original) { return stem }
        guard FileCategory.detect(original) == .video else { return nil }
        return videoStem(for:original)
    }

    static func photoStem(for original:URL)->String? {
        guard let source=CGImageSourceCreateWithURL(original as CFURL,nil),
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any] else { return nil }
        let exif=properties[kCGImagePropertyExifDictionary] as? [CFString:Any]
        let tiff=properties[kCGImagePropertyTIFFDictionary] as? [CFString:Any]
        let raw=(exif?[kCGImagePropertyExifDateTimeOriginal] ?? exif?[kCGImagePropertyExifDateTimeDigitized] ?? tiff?[kCGImagePropertyTIFFDateTime]) as? String
        guard let raw else { return nil }
        return stem(raw.trimmingCharacters(in:.whitespaces),format:"yyyy:MM:dd HH:mm:ss",shownIn:TimeZone(secondsFromGMT:0)!)
    }

    static func videoStem(for original:URL)->String? {
        guard let ffprobe=try? Dependencies.executable("ffprobe"),
              let result=try? ProcessRunner.run(ffprobe,["-v","error","-show_entries","format_tags","-of","json",original.path]),
              let root=try? JSONSerialization.jsonObject(with:result.output) as? [String:Any],
              let format=root["format"] as? [String:Any] else { return nil }
        var tags:[String:String]=[:]
        for (key,value) in format["tags"] as? [String:Any] ?? [:] { if let text=value as? String { tags[key.lowercased()]=text } }
        return videoStem(fromTags:tags)
    }

    /// `tags` are the container tags with lowercase keys.
    /// Apple devices write the local time with its offset, such as `2024-05-12T14:30:05+0300`: its clock time is used as it is.
    /// `creation_time` is in UTC, so it is shown in this Mac's time zone.
    static func videoStem(fromTags tags:[String:String],timeZone:TimeZone = .current)->String? {
        if let local=tags["com.apple.quicktime.creationdate"],
           let stem=stem(String(local.prefix(19)),format:"yyyy-MM-dd'T'HH:mm:ss",shownIn:TimeZone(secondsFromGMT:0)!) { return stem }
        if let utc=tags["creation_time"] ?? tags["date"] {
            return stem(String(utc.prefix(19)).replacingOccurrences(of:" ",with:"T"),format:"yyyy-MM-dd'T'HH:mm:ss",shownIn:timeZone)
        }
        return nil
    }

    /// Reads `raw` as UTC and writes it in `zone`. Dates before 1990 are empty defaults, such as a zero QuickTime date.
    private static func stem(_ raw:String,format:String,shownIn zone:TimeZone)->String? {
        let reader=DateFormatter();reader.locale=Locale(identifier:"en_US_POSIX");reader.timeZone=TimeZone(secondsFromGMT:0);reader.dateFormat=format
        guard let date=reader.date(from:raw),date > Date(timeIntervalSince1970:631_152_000) else { return nil }
        let writer=DateFormatter();writer.locale=Locale(identifier:"en_US_POSIX");writer.timeZone=zone;writer.dateFormat="yyyyMMdd_HHmmss"
        return writer.string(from:date)
    }

    /// Gives a result its original's capture-date name, in the result's folder. Keeps the name when there is no date.
    /// A taken name gets the next free number, as for a burst of photos.
    public static func renameByDate(_ output:URL,original:URL)->URL {
        guard let stem=datedStem(for:original) else { return output }
        let folder=output.deletingLastPathComponent()
        let destination=folder.appendingPathComponent(stem).appendingPathExtension(output.pathExtension.lowercased())
        if destination.standardizedFileURL.path == output.standardizedFileURL.path { return output }
        let target=(try? FileManager.default.attributesOfItem(atPath:destination.path)) == nil ? destination:OutputFiles.unique(for:destination,extension:destination.pathExtension,directory:folder)
        return (try? FileManager.default.moveItem(at:output,to:target)) == nil ? output:target
    }

    static func sameFormat(_ a:URL,_ b:URL)->Bool {
        FeatureCatalog.normalizedExtension(a)==FeatureCatalog.normalizedExtension(b)
    }

    /// Sends `original` to the Trash and moves `output` into its place.
    /// - Same format: the result takes the original's exact name.
    /// - New format: the result keeps the original's name with the new extension. With `datedName`, it is named
    ///   by the capture date when the original has one.
    /// Returns nil when the result is byte-for-byte the original: the result is removed and the original stays.
    /// The original is never lost: if the move fails, it comes back from the Trash.
    public static func replace(_ original:URL,with output:URL,datedName:Bool=false,trash:(URL) throws -> URL = moveToTrash) throws -> Replacement? {
        let manager=FileManager.default
        if sameFormat(original,output),manager.contentsEqual(atPath:original.resolvingSymlinksInPath().path,andPath:output.path) {
            try? manager.removeItem(at:output);return nil
        }
        let folder=original.deletingLastPathComponent()
        let destination:URL
        if sameFormat(original,output) { destination=original }
        else {
            let stem=(datedName ? datedStem(for:original):nil) ?? original.deletingPathExtension().lastPathComponent
            destination=folder.appendingPathComponent(stem).appendingPathExtension(output.pathExtension.lowercased())
        }
        let trashed=try trash(original)
        do {
            // A conversion often writes its result under the right name already.
            if output.standardizedFileURL.path == destination.standardizedFileURL.path { return Replacement(original:original,trashed:trashed,output:output) }
            // Park the result first, so its own name does not count as taken when Nar picks a free one.
            let parked=folder.appendingPathComponent(".nar-\(UUID().uuidString).\(output.pathExtension)")
            try manager.moveItem(at:output,to:parked)
            var target=destination
            // The original's own name is free now. A dated name can belong to another file, such as a burst photo.
            if (try? manager.attributesOfItem(atPath:target.path)) != nil { target=OutputFiles.unique(for:destination,extension:destination.pathExtension,directory:folder) }
            do { try manager.moveItem(at:parked,to:target) } catch { try? manager.moveItem(at:parked,to:output);throw error }
            return Replacement(original:original,trashed:trashed,output:target)
        } catch {
            try? manager.moveItem(at:trashed,to:original)
            throw error
        }
    }

    /// Puts the original back where it was and sends the result to the Trash.
    public static func undo(_ replacement:Replacement,trash:(URL) throws -> URL = moveToTrash) throws {
        let manager=FileManager.default
        if (try? manager.attributesOfItem(atPath:replacement.output.path)) != nil { _=try trash(replacement.output) }
        guard (try? manager.attributesOfItem(atPath:replacement.original.path)) == nil else {
            throw NarError.failed("A file named \(replacement.original.lastPathComponent) is already there. The original is still in the Trash.")
        }
        try manager.moveItem(at:replacement.trashed,to:replacement.original)
    }

    public static func moveToTrash(_ url:URL) throws -> URL {
        var result:NSURL?
        try FileManager.default.trashItem(at:url,resultingItemURL:&result)
        guard let trashed=result as URL? else { throw NarError.failed("Could not move \(url.lastPathComponent) to the Trash.") }
        return trashed
    }
}
