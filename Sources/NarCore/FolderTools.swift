import Foundation

/// What is inside the chosen files and folders: size, counts, kinds, dates and the largest files.
public struct FolderInfo:Sendable {
    public struct Item:Sendable,Identifiable { public var id:String { path };public let name:String;public let path:String;public let bytes:Int64 }
    public var bytes:Int64=0
    /// Space the items take on the disk, which can be more than their size.
    public var diskBytes:Int64=0
    public var files=0
    public var folders=0
    public var hidden=0
    public var links=0
    /// File count per kind, such as Images or Videos, largest first.
    public var kinds:[(name:String,files:Int,bytes:Int64)]=[]
    public var largest:[Item]=[]
    public var created:Date?
    public var modified:Date?
    /// Newest change of any file inside.
    public var lastChangeInside:Date?
    public var deepest=0
    public var unreadable=0
    public init() {}

    /// Walks the items. Links are counted, not followed, so a loop cannot trap the scan.
    public static func scan(_ urls:[URL],token:CancellationToken = .init(),progress:ProgressHandler={_,_ in}) throws -> FolderInfo {
        var info=FolderInfo()
        var byKind:[String:(Int,Int64)]=[:]
        var largest:[Item]=[]
        let keys:[URLResourceKey]=[.isDirectoryKey,.isSymbolicLinkKey,.isHiddenKey,.fileSizeKey,.totalFileAllocatedSizeKey,.contentModificationDateKey,.isPackageKey]
        func add(_ url:URL,depth:Int) {
            guard let values=try? url.resourceValues(forKeys:Set(keys)) else { info.unreadable += 1;return }
            if values.isHidden == true { info.hidden += 1 }
            if values.isSymbolicLink == true { info.links += 1;return }
            if values.isDirectory == true && values.isPackage != true { info.folders += 1;info.deepest=max(info.deepest,depth);return }
            if let date=values.contentModificationDate,date > (info.lastChangeInside ?? .distantPast) { info.lastChangeInside=date }
            count(url,size:Int64(values.fileSize ?? 0),disk:Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0))
        }
        func addPackage(_ url:URL) throws {
            var size:Int64=0,disk:Int64=0
            for case let child as URL in FileManager.default.enumerator(at:url,includingPropertiesForKeys:keys) ?? .init() {
                try token.check()
                guard let values=try? child.resourceValues(forKeys:Set(keys)),values.isDirectory != true,values.isSymbolicLink != true else { continue }
                size += Int64(values.fileSize ?? 0);disk += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            }
            count(url,size:size,disk:disk)
        }
        func count(_ url:URL,size:Int64,disk:Int64) {
            info.files += 1;info.bytes += size;info.diskBytes += disk
            let kind=kindName(url)
            let current=byKind[kind] ?? (0,0);byKind[kind]=(current.0+1,current.1+size)
            largest.append(Item(name:url.lastPathComponent,path:url.path,bytes:size))
            if largest.count>40 { largest.sort { $0.bytes>$1.bytes };largest.removeLast(largest.count-10) }
        }
        for url in urls {
            try token.check()
            let values=try? url.resourceValues(forKeys:[.creationDateKey,.contentModificationDateKey,.isDirectoryKey,.isPackageKey])
            if let created=values?.creationDate,created < (info.created ?? .distantFuture) { info.created=created }
            if let modified=values?.contentModificationDate,modified > (info.modified ?? .distantPast) { info.modified=modified }
            // A chosen app or bundle counts as one file with the size of what is inside.
            if values?.isDirectory == true,values?.isPackage == true { try addPackage(url);continue }
            guard values?.isDirectory == true else { add(url,depth:0);continue }
            info.folders += urls.count == 1 ? 0:1
            guard let walker=FileManager.default.enumerator(at:url,includingPropertiesForKeys:keys,options:[],errorHandler:{ _,_ in info.unreadable += 1;return true }) else { info.unreadable += 1;continue }
            var seen=0
            for case let child as URL in walker {
                seen += 1
                if seen%500 == 0 { try token.check();progress(.nan,"\(info.files) files, \(info.folders) folders…") }
                // Treat an app or bundle as one file, as Finder does.
                if (try? child.resourceValues(forKeys:[.isPackageKey]).isPackage) == true { walker.skipDescendants();try addPackage(child);continue }
                add(child,depth:walker.level)
            }
        }
        info.kinds=byKind.map { (name:$0.key,files:$0.value.0,bytes:$0.value.1) }.sorted { $0.bytes>$1.bytes }
        info.largest=Array(largest.sorted { $0.bytes>$1.bytes }.prefix(5))
        return info
    }

    static func kindName(_ url:URL)->String {
        switch FileCategory.detect(url) {
        case .image: return "Images"
        case .video: return "Videos"
        case .audio: return "Music and sound"
        case .pdf: return "PDFs"
        default:
            let ext=url.pathExtension.lowercased()
            if ["doc","docx","pages","odt","rtf","txt","md","xls","xlsx","numbers","csv","ppt","pptx","key","epub","html"].contains(ext) { return "Documents" }
            if ["zip","rar","7z","tar","gz","tgz","dmg","pkg"].contains(ext) { return "Archives" }
            if ["swift","js","ts","py","rb","go","rs","c","h","cpp","java","kt","json","yml","yaml","xml","sh","css"].contains(ext) { return "Code" }
            return "Other"
        }
    }
}

public enum FolderArchive {
    /// Puts the chosen folders and files into one archive next to the first of them. One folder makes
    /// "Folder.zip"; more items make "Archive.zip". Folder names stay inside the archive.
    /// GZIP makes "Folder.tar.gz", the name other apps expect for a folder.
    public static func compress(_ urls:[URL],format:String="zip",into directory:URL?=nil,token:CancellationToken = .init(),progress:ProgressHandler={_,_ in}) throws -> URL {
        guard let first=urls.first else { throw NarError.invalidInput("Choose a folder to compress.") }
        let folder=directory ?? first.deletingLastPathComponent()
        let base=urls.count == 1 ? first.lastPathComponent:"Archive"
        let ext=format == "gz" ? "tar.gz":format
        let output=OutputFiles.unique(for:folder.appendingPathComponent(base+".archive"),extension:ext,directory:folder)
        let partial=folder.appendingPathComponent(".nar-\(UUID().uuidString).\(format)")
        do {
            try ArchiveCodec.create(items:urls,at:partial,format:format,token:token,progress:progress)
            try FileManager.default.moveItem(at:partial,to:output)
        } catch { try? FileManager.default.removeItem(at:partial);throw error }
        return output
    }
}
