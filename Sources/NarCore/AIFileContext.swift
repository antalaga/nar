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
                if entries.isEmpty { lines.append("Nar could not list what is inside this archive.") }
                else { lines.append("Contains \(entries.count) items:\n"+clip(entries.prefix(400).joined(separator:"\n"),limit:limit)) }
            default:
                if let text=AIFileText.text(url),!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    lines.append("Content:\n"+clip(text,limit:limit))
                } else {
                    lines.append(AIFileText.unreadableNote(url))
                }
            }
            sections.append(lines.joined(separator:"\n"))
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
        return parts.joined(separator:" · ")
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

    /// PDF text; a scanned PDF without a text layer is read with on-device text recognition (first five pages).
    static func pdfText(_ url:URL) -> String? {
        guard let document=PDFDocument(url:url),!document.isLocked else { return nil }
        var text="Pages: \(document.pageCount)\n"
        let layer=document.string ?? ""
        if layer.trimmingCharacters(in:.whitespacesAndNewlines).count>20 { return text+layer }
        for index in 0..<min(5,document.pageCount) {
            guard let page=document.page(at:index) else { continue }
            let box=page.bounds(for:.cropBox),scale=min(2.5,2_400/max(box.width,box.height,1))
            let image=page.thumbnail(of:NSSize(width:box.width*scale,height:box.height*scale),for:.cropBox)
            guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),let read=try? TextReaderEngine.readImage(cg,name:url.lastPathComponent,page:index+1,accurate:false) else { continue }
            text+="\n[Page \(index+1), read from the scan]\n"+read.text
        }
        return text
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
