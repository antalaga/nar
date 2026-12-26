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
    /// More results from the same original, such as the other pages of a PDF made into images.
    public let others:[URL]
    fileprivate let originalStamp: Stamp?
    fileprivate let stamps: [Stamp?]

    // A name alone is not enough to identify an output later in the session.
    fileprivate struct Stamp: Equatable, Sendable {
        let volume, inode, bytes: UInt64
        let modified: Date
        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let device = attributes[.systemNumber] as? NSNumber,
                  let number = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let date = attributes[.modificationDate] as? Date else { return nil }
            volume = device.uint64Value
            inode = number.uint64Value
            bytes = size.uint64Value
            modified = date
        }
    }

    init(original: URL, trashed: URL, output: URL, others: [URL] = []) {
        self.original = original
        self.trashed = trashed
        self.output = output
        self.others = others
        originalStamp = Stamp(trashed)
        stamps = ([output] + others).map(Stamp.init)
    }
}

/// The files a job made, and the originals it sent to the Trash.
public struct ConversionResult:Sendable {
    public internal(set) var completedInputs: [URL] = []
    public var outputs:[URL]
    public var replacements:[Replacement]=[]
    /// Originals that were already as good as the result, so Nar kept them and saved nothing.
    public var unchanged:[URL]=[]
    /// Originals that should have gone but could not, such as on a disk without a Trash. The result is saved and both files stay.
    public internal(set) var keptOriginals:[URL]=[]
    public init(outputs:[URL],replacements:[Replacement]=[],unchanged:[URL]=[]) { self.outputs=outputs;self.replacements=replacements;self.unchanged=unchanged }
    public mutating func append(_ other:ConversionResult) { completedInputs += other.completedInputs;outputs += other.outputs;replacements += other.replacements;unchanged += other.unchanged;keptOriginals += other.keptOriginals }
}

/// The clock time when a photo or video was taken, in the time of the place where it was taken.
public struct CaptureTime:Equatable,Sendable {
    public var year,month,day,hour,minute,second:Int
    public init(year:Int,month:Int,day:Int,hour:Int,minute:Int,second:Int) { self.year=year;self.month=month;self.day=day;self.hour=hour;self.minute=minute;self.second=second }
}

/// A name pattern for converted files, such as `{year}{month}{day}_{hour}{minute}{second}`.
/// Tokens: {year} {month} {day} {hour} {minute} {second} {name}. The strftime codes %Y %m %d %H %M %S work too.
public enum NamePattern {
    public static let standard="{year}{month}{day}_{hour}{minute}{second}"
    /// Ready-made patterns for Settings, by title. The first is the standard one.
    public static let presets:[(title:String,pattern:String)]=[
        ("Date taken",standard),
        ("Date and time","{year}-{month}-{day} {hour}.{minute}.{second}"),
        ("Date only","{year}-{month}-{day}"),
        ("Date, then name","{year}-{month}-{day} {name}"),
        ("Name, then date","{name} {year}-{month}-{day}"),
        ("Year and month, then name","{year}-{month} {name}"),
    ]
    /// Token, then the strftime code that means the same, if any.
    static let dateTokens:[(String,String)]=[("{year}","%Y"),("{month}","%m"),("{day}","%d"),("{hour}","%H"),("{minute}","%M"),("{second}","%S")]
    public static func usesDate(_ pattern:String)->Bool {
        dateTokens.contains { pattern.range(of:$0.0,options:.caseInsensitive) != nil || pattern.contains($0.1) }
    }
    /// The file name, without extension, that `pattern` gives. `name` is the original's name without extension.
    /// Nil when the pattern needs a date and there is none, or when the result is empty.
    public static func render(_ pattern:String,time:CaptureTime?,name:String)->String? {
        if usesDate(pattern),time == nil { return nil }
        var result=pattern
        if let time {
            let values=[String(format:"%04d",time.year),String(format:"%02d",time.month),String(format:"%02d",time.day),String(format:"%02d",time.hour),String(format:"%02d",time.minute),String(format:"%02d",time.second)]
            for ((token,code),value) in zip(dateTokens,values) {
                result=result.replacingOccurrences(of:token,with:value,options:.caseInsensitive).replacingOccurrences(of:code,with:value)
            }
        }
        result=result.replacingOccurrences(of:"{name}",with:name,options:.caseInsensitive)
        // A file name cannot hold a slash, and Finder shows a colon as a slash.
        result=result.replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-")
        result=result.trimmingCharacters(in:.whitespacesAndNewlines)
        while result.hasPrefix(".") { result.removeFirst() }
        return result.isEmpty ? nil:result
    }
}

public enum OriginalReplacement {
    /// The capture time from the original's metadata. Photos use EXIF; videos use their container tags. Nil when there is no date.
    public static func captureTime(for original:URL)->CaptureTime? {
        if let time=photoTime(for:original) { return time }
        guard FileCategory.detect(original) == .video else { return nil }
        return videoTime(for:original)
    }

    /// The name, without extension, that `pattern` gives `original`. Nil when the pattern needs a date the original does not have.
    public static func renamedStem(for original:URL,pattern:String)->String? {
        let time=NamePattern.usesDate(pattern) ? captureTime(for:original):nil
        return NamePattern.render(pattern,time:time,name:original.deletingPathExtension().lastPathComponent)
    }

    static func photoTime(for original:URL)->CaptureTime? {
        guard let source=CGImageSourceCreateWithURL(original as CFURL,nil),
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any] else { return nil }
        let exif=properties[kCGImagePropertyExifDictionary] as? [CFString:Any]
        let tiff=properties[kCGImagePropertyTIFFDictionary] as? [CFString:Any]
        let raw=(exif?[kCGImagePropertyExifDateTimeOriginal] ?? exif?[kCGImagePropertyExifDateTimeDigitized] ?? tiff?[kCGImagePropertyTIFFDateTime]) as? String
        guard let raw else { return nil }
        return time(raw.trimmingCharacters(in:.whitespaces),format:"yyyy:MM:dd HH:mm:ss",shownIn:TimeZone(secondsFromGMT:0)!)
    }

    static func videoTime(for original:URL)->CaptureTime? {
        guard let ffprobe=try? Dependencies.executable("ffprobe"),
              let result=try? ProcessRunner.run(ffprobe,["-v","error","-show_entries","format_tags","-of","json",original.path]),
              let root=try? JSONSerialization.jsonObject(with:result.output) as? [String:Any],
              let format=root["format"] as? [String:Any] else { return nil }
        var tags:[String:String]=[:]
        for (key,value) in format["tags"] as? [String:Any] ?? [:] { if let text=value as? String { tags[key.lowercased()]=text } }
        return videoTime(fromTags:tags)
    }

    /// `tags` are the container tags with lowercase keys.
    /// Apple devices write the local time with its offset, such as `2024-05-12T14:30:05+0300`: its clock time is used as it is.
    /// `creation_time` is in UTC, so it is shown in this Mac's time zone.
    static func videoTime(fromTags tags:[String:String],timeZone:TimeZone = .current)->CaptureTime? {
        if let local=tags["com.apple.quicktime.creationdate"],
           let time=time(String(local.prefix(19)),format:"yyyy-MM-dd'T'HH:mm:ss",shownIn:TimeZone(secondsFromGMT:0)!) { return time }
        if let utc=tags["creation_time"] ?? tags["date"] {
            return time(String(utc.prefix(19)).replacingOccurrences(of:" ",with:"T"),format:"yyyy-MM-dd'T'HH:mm:ss",shownIn:timeZone)
        }
        return nil
    }

    /// Reads `raw` as UTC and gives its clock time in `zone`. Dates before 1990 are empty defaults, such as a zero QuickTime date.
    private static func time(_ raw:String,format:String,shownIn zone:TimeZone)->CaptureTime? {
        let reader=DateFormatter();reader.locale=Locale(identifier:"en_US_POSIX");reader.timeZone=TimeZone(secondsFromGMT:0);reader.dateFormat=format
        guard let date=reader.date(from:raw),date > Date(timeIntervalSince1970:631_152_000) else { return nil }
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=zone
        let c=calendar.dateComponents([.year,.month,.day,.hour,.minute,.second],from:date)
        return CaptureTime(year:c.year ?? 0,month:c.month ?? 0,day:c.day ?? 0,hour:c.hour ?? 0,minute:c.minute ?? 0,second:c.second ?? 0)
    }

    /// Renames a result by `pattern`, in the result's folder. Keeps the name when the pattern gives none.
    /// A taken name gets the next free number, as for a burst of photos.
    public static func rename(_ output:URL,original:URL,pattern:String)->URL {
        guard let stem=renamedStem(for:original,pattern:pattern) else { return output }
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
    /// - New format: the result keeps the original's name with the new extension. With `renamePattern`, it is named
    ///   by that pattern when the pattern gives a name.
    /// Returns nil when the result is byte-for-byte the original: the result is removed and the original stays.
    /// The original is never lost: if the move fails, it comes back from the Trash.
    public static func replace(_ original:URL,with output:URL,renamePattern:String?=nil,trash:(URL) throws -> URL = moveToTrash) throws -> Replacement? {
        let manager=FileManager.default
        if sameFormat(original,output),manager.contentsEqual(atPath:original.resolvingSymlinksInPath().path,andPath:output.path) {
            try? manager.removeItem(at:output);return nil
        }
        let folder=original.deletingLastPathComponent()
        let destination:URL
        if sameFormat(original,output) { destination=original }
        else {
            let stem=renamePattern.flatMap { renamedStem(for:original,pattern:$0) } ?? original.deletingPathExtension().lastPathComponent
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
            // The original's own name is free now. A pattern name can belong to another file, such as a burst photo.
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
        let manager = FileManager.default
        guard let originalStamp = replacement.originalStamp,
              Replacement.Stamp(replacement.trashed) == originalStamp else {
            throw NarError.failed("The original is missing or has changed in the Trash.")
        }
        let outputs = [replacement.output] + replacement.others
        if !outputs.contains(replacement.original), Replacement.Stamp(replacement.original) != nil {
            throw NarError.failed("A file named \(replacement.original.lastPathComponent) is already there. The original is still in the Trash.")
        }
        var pending: [URL] = []
        for (url, stamp) in zip(outputs, replacement.stamps) {
            guard let current = Replacement.Stamp(url) else { continue }
            guard current == stamp else {
                throw NarError.failed("\(url.lastPathComponent) has changed. The original is still in the Trash.")
            }
            pending.append(url)
        }
        var moved: [(from: URL, to: URL)] = []
        do {
            for url in pending { moved.append((url, try trash(url))) }
            try manager.moveItem(at: replacement.trashed, to: replacement.original)
        } catch {
            var failed = false
            for item in moved.reversed() {
                do { try manager.moveItem(at: item.to, to: item.from) }
                catch { failed = true }
            }
            if failed { throw NarError.failed("Undo could not restore every file. Check the Trash for the remaining files.") }
            throw error
        }
    }

    public static func moveToTrash(_ url:URL) throws -> URL {
        var result:NSURL?
        try FileManager.default.trashItem(at:url,resultingItemURL:&result)
        guard let trashed=result as URL? else { throw NarError.failed("Could not move \(url.lastPathComponent) to the Trash.") }
        return trashed
    }
}
