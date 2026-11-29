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
    /// The name a result gets when its format differs from the original's: the capture date
    /// from the original's metadata, as `yyyyMMdd_HHmmss`. Nil when the original has no date.
    public static func datedStem(for original:URL)->String? {
        guard let source=CGImageSourceCreateWithURL(original as CFURL,nil),
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any] else { return nil }
        let exif=properties[kCGImagePropertyExifDictionary] as? [CFString:Any]
        let tiff=properties[kCGImagePropertyTIFFDictionary] as? [CFString:Any]
        let raw=(exif?[kCGImagePropertyExifDateTimeOriginal] ?? exif?[kCGImagePropertyExifDateTimeDigitized] ?? tiff?[kCGImagePropertyTIFFDateTime]) as? String
        guard let raw else { return nil }
        let reader=DateFormatter();reader.locale=Locale(identifier:"en_US_POSIX");reader.timeZone=TimeZone(secondsFromGMT:0);reader.dateFormat="yyyy:MM:dd HH:mm:ss"
        guard let date=reader.date(from:raw.trimmingCharacters(in:.whitespaces)) else { return nil }
        let writer=DateFormatter();writer.locale=Locale(identifier:"en_US_POSIX");writer.timeZone=TimeZone(secondsFromGMT:0);writer.dateFormat="yyyyMMdd_HHmmss"
        return writer.string(from:date)
    }

    static func sameFormat(_ a:URL,_ b:URL)->Bool {
        FeatureCatalog.normalizedExtension(a)==FeatureCatalog.normalizedExtension(b)
    }

    /// Sends `original` to the Trash and moves `output` into its place.
    /// - Same format: the result takes the original's exact name.
    /// - New format: the result is named by the capture date, or keeps the original's name with the new extension.
    /// Returns nil when the result is byte-for-byte the original: the result is removed and the original stays.
    /// The original is never lost: if the move fails, it comes back from the Trash.
    public static func replace(_ original:URL,with output:URL,trash:(URL) throws -> URL = moveToTrash) throws -> Replacement? {
        let manager=FileManager.default
        if sameFormat(original,output),manager.contentsEqual(atPath:original.resolvingSymlinksInPath().path,andPath:output.path) {
            try? manager.removeItem(at:output);return nil
        }
        let folder=original.deletingLastPathComponent()
        let destination:URL
        if sameFormat(original,output) { destination=original }
        else {
            let stem=datedStem(for:original) ?? original.deletingPathExtension().lastPathComponent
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
