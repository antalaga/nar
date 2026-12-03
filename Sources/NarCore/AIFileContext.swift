import Foundation
import AppKit
import PDFKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// What Nar could read from the selected items, ready to send to an AI model.
public struct AIFileContext:Sendable {
    public enum Subject:Sendable,Equatable { case file(FileCategory),folder,items(Int) }
    /// "Report.pdf", "Invoices" or "5 items".
    public var title:String
    public var subject:Subject
    /// Text for the first message: one section per item.
    public var text:String
    public var images:[AIImage]
    /// The names the AI may use in suggested actions, and the file each one means.
    public var files:[String:URL]
    /// Some text was too long and Nar sent only its first part.
    public var truncated:Bool
    /// Short notes about what Nar could not include.
    public var notes:[String]
}

public enum AIFileContextBuilder {
    /// `budget` is the most characters of text to send. `images` false sends found text instead of pictures.
    public static func build(_ urls:[URL],budget:Int,images:Bool,maxImages:Int=8) async -> AIFileContext {
        var builder=Builder(budget:max(4_000,budget),allowImages:images,maxImages:maxImages)
        for (index,url) in urls.enumerated() {
            let share=builder.remaining/max(1,urls.count-index)
            if isFolder(url) { await builder.folder(url,limit:share) }
            else { await builder.file(url,name:url.lastPathComponent,limit:share,headerLevel:"###") }
        }
        let subject:AIFileContext.Subject
        if urls.count == 1 { subject=isFolder(urls[0]) ? .folder:.file(FileCategory.detect(urls[0])) } else { subject = .items(urls.count) }
        let title=urls.count == 1 ? urls[0].lastPathComponent:"\(urls.count) items"
        return AIFileContext(title:title,subject:subject,text:builder.sections.joined(separator:"\n\n"),images:builder.images,files:builder.files,truncated:builder.truncated,notes:builder.notes)
    }

    typealias Entry=(path:String,url:URL,folder:Bool,size:Int)
    /// Everything inside a folder, hidden files and package contents left out. Lists at most 2,000 items.
    static func list(_ url:URL,root:String) -> ([Entry],Int) {
        let keys:[URLResourceKey]=[.isDirectoryKey,.fileSizeKey,.isPackageKey]
        var entries:[Entry]=[],total=0
        guard let walker=FileManager.default.enumerator(at:url,includingPropertiesForKeys:keys,options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { return ([],0) }
        let base=url.standardizedFileURL.path
        for case let item as URL in walker {
            total+=1
            guard entries.count<2_000 else { continue }
            let values=try? item.resourceValues(forKeys:Set(keys))
            let relative=String(item.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in:CharacterSet(charactersIn:"/"))
            entries.append((root+"/"+relative,item,values?.isDirectory == true && values?.isPackage != true,values?.fileSize ?? 0))
        }
        return (entries,total)
    }

    public static func isFolder(_ url:URL) -> Bool {
        let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    struct Builder {
        var remaining:Int
        let allowImages:Bool
        let maxImages:Int
        var sections:[String]=[]
        var images:[AIImage]=[]
        var files:[String:URL]=[:]
        var truncated=false
        var notes:[String]=[]
        init(budget:Int,allowImages:Bool,maxImages:Int) { remaining=budget;self.allowImages=allowImages;self.maxImages=maxImages }

        mutating func clip(_ text:String,limit:Int) -> String {
            let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
            let limit=max(0,min(limit,remaining))
            guard trimmed.count>limit else { remaining-=trimmed.count;return trimmed }
            truncated=true;remaining-=limit
            return String(trimmed.prefix(limit))+"\n[Nar cut the text here: this shows \(limit) of \(trimmed.count) characters.]"
        }

        mutating func file(_ url:URL,name:String,limit:Int,headerLevel:String) async {
            files[name]=url
            let category=FileCategory.detect(url)
            var lines=["\(headerLevel) File: \(name)",AIFileText.details(url)]
            switch category {
            case .image:
                if let size=AIFileText.pixelSize(url) { lines.append("Size: \(size.width) × \(size.height) pixels") }
                if allowImages,images.count<maxImages,let data=AIFileText.jpeg(url) {
                    images.append(AIImage(name:name,data:data))
                    lines.append("The picture is attached (image \(images.count)).")
                } else {
                    if allowImages { notes.append("Nar attached only the first \(maxImages) pictures.") }
                    let found=AIFileText.recognizedText(url)
                    lines.append(found.isEmpty ? "The model cannot see this picture, and Nar found no text in it.":"The model cannot see this picture. Text Nar found in it:\n"+clip(found,limit:limit))
                }
            case .audio,.video:
                lines+=await AIFileText.mediaDetails(url)
                lines.append("Only these details are included, not the \(category == .audio ? "sound":"picture or sound").")
                notes.append("Sound and video content is not included yet; the AI sees only file details.")
            case .archive:
                let entries=AIFileText.archiveEntries(url)
                if !entries.isEmpty { lines.append("Contains \(entries.count) items:\n"+clip(entries.prefix(400).joined(separator:"\n"),limit:limit)) }
                else if let found=AIFileText.probe(url) { lines.append(found.title+(found.body.isEmpty ? "":"\n"+clip(found.body,limit:limit))) }
                else { lines.append("Nar could not list what is inside this archive.") }
            case .pdf:
                pdf(url,name:name,lines:&lines,limit:limit)
            default:
                if let text=AIFileText.text(url),!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    lines.append("Content:\n"+clip(text,limit:limit))
                } else if let found=AIFileText.probe(url) {
                    lines.append(found.title+(found.body.isEmpty ? "":"\n"+clip(found.body,limit:limit)))
                } else {
                    lines.append(AIFileText.unreadableNote(url))
                }
            }
            sections.append(lines.joined(separator:"\n"))
        }

        /// A PDF: its page count and page size, the text it stores, and the first pages as pictures.
        /// Plans, drawings and scans store their numbers and labels as shapes, not as text, so Nar also
        /// reads the page pictures here. The model then has the figures to work with, with or without vision.
        mutating func pdf(_ url:URL,name:String,lines:inout [String],limit:Int) {
            if PDFDocument(url:url)?.isLocked == true {
                lines.append("This PDF is locked. Nar needs its password before it can read what is inside.")
                return
            }
            if let summary=AIFileText.pdfSummary(url) { lines.append(summary) }
            let content=AIFileText.pdfText(url)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            if !content.isEmpty { lines.append("Content:\n"+clip(content,limit:limit)) }
            var added=false
            let room=allowImages ? min(4,maxImages-images.count):0
            if AIFileText.pdfIsVisual(url) {
                // The page is drawn once: as a picture for the model, and as the source of the text read from it.
                let pages=AIFileText.pdfPageImages(url,limit:max(room,3))
                if room>0 {
                    let pictures=pages.prefix(room).compactMap(AIFileText.jpeg)
                    if !pictures.isEmpty {
                        let first=images.count+1
                        for (index,data) in pictures.enumerated() { images.append(AIImage(name:"\(name) page \(index+1)",data:data)) }
                        lines.append("Nar attached page\(pictures.count == 1 ? " 1":"s 1–\(pictures.count)") of this PDF as picture\(pictures.count == 1 ? "":"s") (image\(pictures.count == 1 ? " \(first)":"s \(first)–\(images.count)")).")
                        added=true
                    }
                } else if allowImages {
                    notes.append("Nar attached only the first \(maxImages) pictures.")
                }
                let read=AIFileText.pictureText(pages.prefix(3))
                let fresh=AIFileText.withoutRepeats(read,of:lines.joined(separator:"\n"))
                if !fresh.isEmpty {
                    lines.append("Text Nar read from the page pictures. This is where a drawing keeps its numbers and labels:\n"+clip(fresh,limit:limit))
                    added=true
                }
            }
            if !added,content.isEmpty { lines.append(AIFileText.unreadableNote(url)) }
        }

        mutating func folder(_ url:URL,limit:Int) async {
            let root=url.lastPathComponent
            files[root]=url
            let (entries,total)=AIFileContextBuilder.list(url,root:root)
            let fileCount=entries.filter { !$0.folder }.count,folderCount=entries.count-fileCount
            var lines=["### Folder: \(root)","Contains \(fileCount) files and \(folderCount) folders\(total>entries.count ? " (\(total) items in all; Nar listed the first \(entries.count))":"").",AIFileText.details(url)]
            let listing=entries.prefix(500).map { $0.folder ? $0.path+"/":$0.path+" (\(ByteCountFormatter.string(fromByteCount:Int64($0.size),countStyle:.file)))" }
            if !listing.isEmpty { lines.append("Items:\n"+clip(listing.joined(separator:"\n"),limit:max(2_000,limit/3))) }
            if entries.count>500 { lines.append("[Nar listed the first 500 items.]");truncated=true }
            sections.append(lines.joined(separator:"\n"))
            for entry in entries where !entry.folder { files[entry.path]=entry.url }
            // Then the content of the files it can read, smallest first, inside this folder's share.
            let readable=entries.filter { !$0.folder && AIFileText.isReadable($0.url) }.sorted { $0.size<$1.size }.prefix(40)
            var share=max(0,limit-(limit/3))
            let picked=Array(readable)
            for (index,entry) in picked.enumerated() where share>500 && remaining>500 {
                let per=share/max(1,picked.count-index)
                let before=remaining
                await file(entry.url,name:entry.path,limit:per,headerLevel:"####")
                share-=before-remaining
            }
            if readable.count<entries.filter({ !$0.folder && AIFileText.isReadable($0.url) }).count { notes.append("Nar read the 40 smallest readable files of the folder.") }
        }
    }
}

/// Reads text and details from single files.
enum AIFileText {
    static let textExtensions:Set<String>=["txt","md","markdown","csv","tsv","json","xml","yaml","yml","toml","ini","cfg","conf","log","srt","vtt","swift","py","js","ts","tsx","jsx","java","kt","c","h","m","mm","cpp","hpp","cs","go","rs","rb","php","sh","zsh","bash","sql","css","scss","tex","bib","plist","env","gitignore","textclipping"]

    static func details(_ url:URL) -> String {
        let values=try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.localizedTypeDescriptionKey,.isDirectoryKey])
        var parts:[String]=[]
        if let type=values?.localizedTypeDescription { parts.append("Type: \(type)") }
        if values?.isDirectory != true,let size=values?.fileSize { parts.append("Size: "+ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.file)) }
        if let date=values?.contentModificationDate { parts.append("Modified: "+date.formatted(date:.abbreviated,time:.shortened)) }
        var lines=[parts.joined(separator:" · ")]
        // Where a download came from often names its subject: a strong clue for questions and web search.
        let sources=downloadSources(url)
        if !sources.isEmpty { lines.append("Downloaded from: "+sources.joined(separator:" , ")) }
        if let caption=imageCaption(url) { lines.append(caption) }
        return lines.joined(separator:"\n")
    }

    /// The web addresses macOS saved when the file was downloaded (Safari, Chrome, Mail, AirDrop).
    static func downloadSources(_ url:URL) -> [String] {
        let name="com.apple.metadata:kMDItemWhereFroms"
        let size=getxattr(url.path,name,nil,0,0,0)
        guard size>0,size<100_000 else { return [] }
        var data=Data(count:size)
        let read=data.withUnsafeMutableBytes { getxattr(url.path,name,$0.baseAddress,size,0,0) }
        guard read>0,let list=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String] else { return [] }
        return Array(list.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }.map { String($0.prefix(400)) }.prefix(3))
    }

    /// Title, caption and keywords stored in a picture.
    static func imageCaption(_ url:URL) -> String? {
        guard FileCategory.detect(url) == .image,let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any] else { return nil }
        let iptc=properties[kCGImagePropertyIPTCDictionary] as? [CFString:Any] ?? [:]
        let tiff=properties[kCGImagePropertyTIFFDictionary] as? [CFString:Any] ?? [:]
        var parts:[String]=[]
        for (label,value) in [("Title",iptc[kCGImagePropertyIPTCObjectName]),("Headline",iptc[kCGImagePropertyIPTCHeadline]),("Caption",iptc[kCGImagePropertyIPTCCaptionAbstract] ?? tiff[kCGImagePropertyTIFFImageDescription]),("Credit",iptc[kCGImagePropertyIPTCCredit] ?? iptc[kCGImagePropertyIPTCSource])] {
            if let text=(value as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),!text.isEmpty { parts.append("\(label): \(text.prefix(600))") }
        }
        if let keywords=iptc[kCGImagePropertyIPTCKeywords] as? [String],!keywords.isEmpty { parts.append("Keywords: "+keywords.prefix(30).joined(separator:", ")) }
        return parts.isEmpty ? nil:parts.joined(separator:"\n")
    }

    static func isReadable(_ url:URL) -> Bool {
        let ext=url.pathExtension.lowercased()
        if textExtensions.contains(ext) { return true }
        switch FileCategory.detect(url) {
        case .pdf,.document,.spreadsheet,.presentation,.ebook,.subtitle:return !["pages","numbers","key"].contains(ext)
        default:return false
        }
    }

    /// The readable text of a document, or nil when Nar cannot read this kind of file.
    static func text(_ url:URL) -> String? {
        let ext=url.pathExtension.lowercased()
        switch ext {
        case "pdf":return pdfText(url)
        case "html","htm":return (try? DocumentText.read(url)).map(stripTags)
        case "rtf","rtfd","doc","docx","odt","webarchive":
            return try? NSAttributedString(url:url,options:[:],documentAttributes:nil).string
        case "xlsx":return xlsxText(url)
        case "pptx":return pptxText(url)
        case "epub":return epubText(url)
        case "ods","odp":return zipRead(url,"content.xml").map { stripTags(String(decoding:$0,as:UTF8.self)) }
        case "pages","numbers","key","xls","ppt":return nil
        default:break
        }
        if textExtensions.contains(ext) || looksLikeText(url) { return try? DocumentText.read(url) }
        return nil
    }

    static func unreadableNote(_ url:URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pages","numbers","key":return "Nar cannot read the text inside Pages, Numbers or Keynote files yet. Converting it to PDF or Word first would make it readable."
        case "xls","ppt":return "Nar cannot read the text of this older Office format. Converting it first would make it readable."
        case "pdf":return "This PDF has no text Nar could read."
        default:return "Nar cannot read the content of this kind of file. Only its details are included."
        }
    }

    static func looksLikeText(_ url:URL) -> Bool {
        guard let handle=try? FileHandle(forReadingFrom:url) else { return false }
        defer { try? handle.close() }
        guard let head=try? handle.read(upToCount:4_096),!head.isEmpty,!head.contains(0) else { return false }
        return String(data:head,encoding:.utf8) != nil
    }

    /// PDF text; a scanned PDF without a text layer is read from its page pictures by `pictureText`.
    static func pdfText(_ url:URL) -> String? {
        guard let document=PDFDocument(url:url),!document.isLocked else { return nil }
        let layer=(document.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        return layer.isEmpty ? nil:layer
    }

    /// "Pages: 1 · Page size: 29.7 × 21.0 cm, A4 landscape", so a question about the size of the paper gets an answer.
    static func pdfSummary(_ url:URL) -> String? {
        guard let document=PDFDocument(url:url),!document.isLocked,document.pageCount>0 else { return nil }
        var parts=["Pages: \(document.pageCount)"]
        if let page=document.page(at:0) {
            let box=page.bounds(for:.cropBox)
            if box.width>0,box.height>0 {
                func cm(_ points:CGFloat) -> String { String(format:"%.1f",points/72*2.54) }
                var name=""
                for (label,width,height) in [("A4",595.0,842.0),("A3",842.0,1191.0),("A5",420.0,595.0),("Letter",612.0,792.0),("Legal",612.0,1008.0),("Tabloid",792.0,1224.0)] {
                    if abs(min(box.width,box.height)-min(width,height))<12,abs(max(box.width,box.height)-max(width,height))<12 {
                        name=", \(label) \(box.width>box.height ? "landscape":"portrait")"
                    }
                }
                parts.append("Page size: \(cm(box.width)) × \(cm(box.height)) cm"+name)
            }
        }
        return parts.joined(separator:" · ")
    }

    /// Little text per page: a plan, drawing, slide deck or scan.
    static func pdfIsVisual(_ url:URL) -> Bool {
        guard let document=PDFDocument(url:url),!document.isLocked,document.pageCount>0 else { return false }
        let pages=min(document.pageCount,10)
        let characters=(0..<pages).reduce(0) { $0+(document.page(at:$1)?.string?.count ?? 0) }
        return characters/pages<1_500
    }

    /// The first pages drawn on white, at most `maxSide` pixels on the long side.
    static func pdfPageImages(_ url:URL,limit:Int,maxSide:CGFloat=1_568) -> [CGImage] {
        guard let document=PDFDocument(url:url),!document.isLocked else { return [] }
        return (0..<min(limit,document.pageCount)).compactMap { index in
            guard let page=document.page(at:index) else { return nil }
            let box=page.bounds(for:.cropBox),scale=maxSide/max(box.width,box.height,1)
            let size=CGSize(width:max(1,(box.width*scale).rounded()),height:max(1,(box.height*scale).rounded()))
            guard let context=CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(origin:.zero,size:size))
            context.interpolationQuality = .high
            context.scaleBy(x:scale,y:scale)
            context.translateBy(x:-box.minX,y:-box.minY)
            page.draw(with:.cropBox,to:context)
            return context.makeImage()
        }
    }

    /// The first pages as JPEGs of at most 1568 pixels on the long side, on white.
    static func pdfPagePictures(_ url:URL,limit:Int) -> [Data] {
        pdfPageImages(url,limit:limit).compactMap(jpeg)
    }

    /// A JPEG of at most 1568 pixels on the long side, on white.
    static func jpeg(_ image:CGImage) -> Data? {
        let data=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(destination,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data:nil
    }

    /// Text read (on this Mac) from page pictures: the numbers and labels of a plan, drawing, slide or
    /// scan. These are drawn as shapes, so the text layer of the PDF does not hold them.
    static func pictureText(_ images:ArraySlice<CGImage>) -> String {
        var lines:[String]=[],seen:Set<String>=[]
        for (index,image) in images.enumerated() {
            guard let read=try? TextReaderEngine.readImage(image,name:"page",page:index+1,accurate:true) else { continue }
            for line in read.text.split(separator:"\n").map({ $0.trimmingCharacters(in:.whitespaces) }) where isUseful(line) && seen.insert(normalized(line)).inserted {
                lines.append(line)
            }
        }
        return lines.joined(separator:"\n")
    }

    /// Short lines of only punctuation or a digit or two are noise from the drawing.
    static func isUseful(_ line:String) -> Bool { line.count>=3 && line.contains { $0.isLetter || $0.isNumber } }

    /// The lines of `text` that `known` does not already say: a text layer and the pictures of the same
    /// page often repeat each other, and the model needs each fact once.
    static func withoutRepeats(_ text:String,of known:String) -> String {
        let haystack=normalized(known)
        var seen:Set<String>=[]
        return text.split(separator:"\n").map { $0.trimmingCharacters(in:.whitespaces) }.filter { line in
            let key=normalized(line)
            guard !key.isEmpty,!haystack.contains(key) else { return false }
            return seen.insert(key).inserted
        }.joined(separator:"\n")
    }

    static func normalized(_ text:String) -> String {
        text.lowercased().replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression).trimmingCharacters(in:.whitespaces)
    }

    static func pixelSize(_ url:URL) -> (width:Int,height:Int)? {
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width=properties[kCGImagePropertyPixelWidth] as? Int,let height=properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width,height)
    }

    /// A JPEG of at most 1568 pixels on the long side, turned the right way up.
    static func jpeg(_ url:URL) -> Data? {
        var image:CGImage?
        if let source=CGImageSourceCreateWithURL(url as CFURL,nil) {
            let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1568]
            image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
        }
        if image == nil,let loaded=try? ImageEngine.load(url) {
            let scale=min(1,1568/CGFloat(max(loaded.width,loaded.height)))
            let size=CGSize(width:max(1,CGFloat(loaded.width)*scale),height:max(1,CGFloat(loaded.height)*scale))
            if let context=CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) {
                context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(origin:.zero,size:size))
                context.interpolationQuality = .high;context.draw(loaded,in:CGRect(origin:.zero,size:size));image=context.makeImage()
            }
        }
        guard let image else { return nil }
        return NSBitmapImageRep(cgImage:image).representation(using:.jpeg,properties:[.compressionFactor:0.82])
    }

    static func recognizedText(_ url:URL) -> String {
        guard let image=try? ImageEngine.load(url),let page=try? TextReaderEngine.readImage(image,name:url.lastPathComponent,page:nil,accurate:false) else { return "" }
        return page.text
    }

    static func mediaDetails(_ url:URL) async -> [String] {
        let asset=AVURLAsset(url:url)
        var lines:[String]=[]
        if let duration=try? await asset.load(.duration),duration.isNumeric,duration.seconds>0 {
            let seconds=Int(duration.seconds.rounded())
            lines.append(String(format:"Length: %d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60))
        }
        if let tracks=try? await asset.loadTracks(withMediaType:.video),let track=tracks.first,let size=try? await track.load(.naturalSize) {
            lines.append("Video: \(Int(abs(size.width))) × \(Int(abs(size.height)))")
        }
        if let metadata=try? await asset.load(.commonMetadata) {
            for (key,label) in [(AVMetadataKey.commonKeyTitle,"Title"),(.commonKeyArtist,"Artist"),(.commonKeyAlbumName,"Album"),(.commonKeyCreationDate,"Created")] {
                if let item=AVMetadataItem.metadataItems(from:metadata,withKey:key,keySpace:.common).first,let value=try? await item.load(.stringValue),!value.isEmpty { lines.append("\(label): \(value)") }
            }
        }
        return lines
    }

    static func archiveEntries(_ url:URL) -> [String] {
        let ext=url.pathExtension.lowercased()
        if ext == "zip" { return zipEntries(url) }
        if ["tar","tgz","gz","gzip"].contains(ext),let data=run("/usr/bin/tar",["-tf",url.path]) {
            return String(decoding:data,as:UTF8.self).split(separator:"\n").map(String.init)
        }
        return []
    }

    // MARK: Office and EPUB files are zip archives of XML.

    static func zipEntries(_ url:URL) -> [String] {
        guard let data=run("/usr/bin/zipinfo",["-1",url.path]) else { return [] }
        return String(decoding:data,as:UTF8.self).split(separator:"\n").map(String.init)
    }
    static func zipRead(_ url:URL,_ entry:String) -> Data? { run("/usr/bin/unzip",["-p",url.path,entry]) }

    static func numbered(_ entries:[String],prefix:String,suffix:String) -> [String] {
        entries.filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }.sorted {
            Int($0.dropFirst(prefix.count).dropLast(suffix.count)) ?? 0 < Int($1.dropFirst(prefix.count).dropLast(suffix.count)) ?? 0
        }
    }

    static func xlsxText(_ url:URL) -> String? {
        let entries=zipEntries(url)
        var shared:[String]=[]
        if let data=zipRead(url,"xl/sharedStrings.xml"),let xml=try? XMLDocument(data:data) {
            shared=((try? xml.nodes(forXPath:"//*[local-name()='si']")) ?? []).map { item in
                ((try? item.nodes(forXPath:".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined()
            }
        }
        var names:[String]=[]
        if let data=zipRead(url,"xl/workbook.xml"),let xml=try? XMLDocument(data:data) {
            names=((try? xml.nodes(forXPath:"//*[local-name()='sheet']")) ?? []).compactMap { ($0 as? XMLElement)?.attribute(forName:"name")?.stringValue }
        }
        var output:[String]=[]
        for (index,entry) in numbered(entries,prefix:"xl/worksheets/sheet",suffix:".xml").enumerated() {
            guard let data=zipRead(url,entry),let xml=try? XMLDocument(data:data) else { continue }
            output.append("Sheet: "+(index<names.count ? names[index]:"\(index+1)"))
            for row in (try? xml.nodes(forXPath:"//*[local-name()='row']")) ?? [] {
                let cells=((try? row.nodes(forXPath:"./*[local-name()='c']")) ?? []).map { node -> String in
                    guard let cell=node as? XMLElement else { return "" }
                    let type=cell.attribute(forName:"t")?.stringValue
                    if type == "inlineStr" { return ((try? cell.nodes(forXPath:".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined() }
                    let value=((try? cell.nodes(forXPath:"./*[local-name()='v']")) ?? []).first?.stringValue ?? ""
                    if type == "s",let index=Int(value),index<shared.count { return shared[index] }
                    return value
                }
                if cells.contains(where:{!$0.isEmpty}) { output.append(cells.joined(separator:"\t")) }
            }
        }
        return output.isEmpty ? nil:output.joined(separator:"\n")
    }

    static func pptxText(_ url:URL) -> String? {
        var output:[String]=[]
        for (index,entry) in numbered(zipEntries(url),prefix:"ppt/slides/slide",suffix:".xml").enumerated() {
            guard let data=zipRead(url,entry),let xml=try? XMLDocument(data:data) else { continue }
            let paragraphs=((try? xml.nodes(forXPath:"//*[local-name()='p']")) ?? []).map { paragraph in
                ((try? paragraph.nodes(forXPath:".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined()
            }.filter { !$0.isEmpty }
            output.append("Slide \(index+1):\n"+paragraphs.joined(separator:"\n"))
        }
        return output.isEmpty ? nil:output.joined(separator:"\n\n")
    }

    static func epubText(_ url:URL) -> String? {
        let pages=zipEntries(url).filter { ["xhtml","html","htm"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let text=pages.compactMap { zipRead(url,$0).map { stripTags(String(decoding:$0,as:UTF8.self)) } }.joined(separator:"\n\n")
        return text.isEmpty ? nil:text
    }

    static func stripTags(_ html:String) -> String {
        var text=html
        for pattern in [#"(?is)<(script|style|head)[^>]*>.*?</\1>"#] { text=text.replacingOccurrences(of:pattern,with:"",options:.regularExpression) }
        text=text.replacingOccurrences(of:#"(?i)<br\s*/?>|</(p|div|tr|li|h[1-6]|text:p|table)>"#,with:"\n",options:.regularExpression)
        text=text.replacingOccurrences(of:#"<[^>]+>"#,with:"",options:.regularExpression)
        for (entity,value) in [("&nbsp;"," "),("&lt;","<"),("&gt;",">"),("&quot;","\""),("&#39;","'"),("&apos;","'"),("&amp;","&")] { text=text.replacingOccurrences(of:entity,with:value) }
        return text.replacingOccurrences(of:#"[ \t]+\n"#,with:"\n",options:.regularExpression).replacingOccurrences(of:#"\n{3,}"#,with:"\n\n",options:.regularExpression)
    }

    // MARK: Files of any other kind

    /// Looks inside a file Nar has no reader for: compressed, packed, property-list and database files,
    /// and at least the readable text fragments of anything else. Returns nil for Pages, Numbers and Keynote.
    static func probe(_ url:URL) -> (title:String,body:String)? {
        guard !["pages","numbers","key","pdf"].contains(url.pathExtension.lowercased()),
              let handle=try? FileHandle(forReadingFrom:url) else { return nil }
        defer { try? handle.close() }
        let head=(try? handle.read(upToCount:64)) ?? Data()
        guard !head.isEmpty else { return ("The file is empty.","") }
        func starts(_ bytes:[UInt8]) -> Bool { head.count>=bytes.count && Array(head.prefix(bytes.count)) == bytes }
        let size=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        if starts(Array("Salted__".utf8)) { return ("The file is encrypted with a password, so its content cannot be read.","") }
        if starts([0x1f,0x8b]),size<200_000_000,let data=run("/usr/bin/gunzip",["-c",url.path]) {
            if data.starts(with:Array("Salted__".utf8)) { return ("The file is compressed, and inside it is encrypted with a password, so its content cannot be read.","") }
            if let text=readableText(data) { return ("The file is gzip-compressed. Its decompressed content:",text) }
            return ("The file is gzip-compressed. Readable fragments of its decompressed data:",fragments(data))
        }
        if starts([0x50,0x4b,0x03,0x04]) {
            let entries=zipEntries(url)
            var body="Contains \(entries.count) items:\n"+entries.prefix(300).joined(separator:"\n")
            for entry in entries.filter({ textExtensions.contains(($0 as NSString).pathExtension.lowercased()) }).prefix(12) {
                if let data=zipRead(url,entry),data.count<400_000,let text=readableText(data) { body+="\n\n[\(entry)]\n"+text }
            }
            return ("The file is a zip archive.",body)
        }
        if starts(Array("bplist".utf8)),let data=run("/usr/bin/plutil",["-convert","xml1","-o","-",url.path]) {
            return ("The file is a property list. Its content:",String(decoding:data,as:UTF8.self))
        }
        if starts(Array("SQLite format 3".utf8)) { return ("The file is an SQLite database.",sqliteSummary(url)) }
        guard let data=try? Data(contentsOf:url,options:.mappedIfSafe) else { return nil }
        // Encrypted or compressed data looks random: its readable "fragments" are only noise.
        if data.count>=4_096,entropy(data.prefix(1_000_000))>7.5 {
            let magic=String(decoding:head.prefix { $0>=0x20 && $0<0x7f },as:UTF8.self)
            let tag=magic.count>=3 ? " It starts with the tag \"\(magic)\", which names the app format.":""
            return ("The file holds encrypted or compressed data.\(tag) Only the app that made it can read it, often with a password. Nar found no readable content.","")
        }
        let found=fragments(data.prefix(8_000_000))
        if found.count<40 { return ("The file holds binary data that looks encrypted or compressed. Nar found no readable text in it.","") }
        return ("The file holds binary data. These are the readable text fragments Nar found in it, in order:",found)
    }

    /// Bits of information per byte: about 8 for encrypted or compressed data, much less for text and most binaries.
    static func entropy(_ data:Data) -> Double {
        var counts=[Int](repeating:0,count:256)
        for byte in data { counts[Int(byte)]+=1 }
        let total=Double(data.count)
        return counts.reduce(0.0) { sum,count in count == 0 ? sum:sum-Double(count)/total*log2(Double(count)/total) }
    }

    /// The text of data that is UTF-8 text, or nil.
    static func readableText(_ data:Data) -> String? {
        let head=data.prefix(4_096)
        guard !head.contains(0),let text=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.isoLatin1),String(data:head,encoding:.utf8) != nil else { return nil }
        return text
    }

    /// Runs of at least six readable characters, like the strings tool, without repeats next to each other.
    static func fragments(_ data:Data) -> String {
        var runs:[String]=[],current:[UInt8]=[]
        func flush() {
            if current.count>=6,let text=String(bytes:current,encoding:.utf8) ?? String(bytes:current,encoding:.isoLatin1),runs.last != text { runs.append(text) }
            current.removeAll(keepingCapacity:true)
        }
        for byte in data {
            if (byte>=0x20 && byte<0x7f) || byte == 0x09 || byte>=0xc2 { current.append(byte) } else { flush() }
            if runs.count>=20_000 { break }
        }
        flush()
        return runs.joined(separator:"\n")
    }

    /// The tables of a database, their columns, and the first rows of each.
    static func sqliteSummary(_ url:URL) -> String {
        let tool="/usr/bin/sqlite3",location="file:"+url.path+"?immutable=1"
        guard let tablesData=run(tool,["-readonly",location,"SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"]) else { return "Nar could not open the database." }
        let tables=String(decoding:tablesData,as:UTF8.self).split(separator:"\n").map(String.init)
        var parts=["Tables: "+tables.joined(separator:", ")]
        for table in tables.prefix(12) {
            let quoted="\""+table.replacingOccurrences(of:"\"",with:"\"\"")+"\""
            let count=run(tool,["-readonly",location,"SELECT count(*) FROM \(quoted)"]).map { String(decoding:$0,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) } ?? "?"
            let rows=run(tool,["-readonly","-header","-separator"," | ",location,"SELECT * FROM \(quoted) LIMIT 15"]).map { String(decoding:$0,as:UTF8.self) } ?? ""
            parts.append("[\(table), \(count) rows]\n"+rows)
        }
        return parts.joined(separator:"\n\n")
    }

    /// Runs a system tool and returns its output, or nil when it fails.
    static func run(_ tool:String,_ arguments:[String]) -> Data? {
        let process=Process();process.executableURL=URL(fileURLWithPath:tool);process.arguments=arguments
        let output=Pipe();process.standardOutput=output;process.standardError=FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data=output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 && !data.isEmpty ? data:nil
    }
}
