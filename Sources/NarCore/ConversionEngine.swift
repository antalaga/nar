import Foundation
import ImageIO

public enum ConversionEngine {
    public static func run(_ request: ConversionRequest, token: CancellationToken = .init(), progress: @escaping ProgressHandler = {_,_ in}) throws -> [URL] {
        try runWithResult(request,token:token,progress:progress).outputs
    }
    /// Runs the job. With `replaceOriginals`, each one-file result takes its original's place and the original goes to the Trash.
    /// With `delivered`, a job that treats each file on its own saves each result as soon as it is ready and reports it
    /// there; those results stay if another file fails or the job is cancelled. A file that fails does not stop the
    /// others: `failed` gets it, and the first error is thrown at the end. Without `delivered`, the job saves all or nothing.
    public static func runWithResult(_ request: ConversionRequest, token: CancellationToken = .init(), trash: (URL) throws -> URL = OriginalReplacement.moveToTrash, delivered: ((ConversionResult)->Void)? = nil, failed: (([URL])->Void)? = nil, progress: @escaping ProgressHandler = {_,_ in}) throws -> ConversionResult {
        var request=request
        guard !request.inputs.isEmpty else { throw NarError.invalidInput("Choose at least one file.") }
        if case .move=request.operation { return try moveFiles(request,token:token,delivered:delivered,failed:failed,progress:progress) }
        if delivered == nil || request.inputs.count == 1 {
            for url in request.inputs { do { try requireFile(url) } catch { failed?([url]);throw error } }
        }
        try token.check()
        let groups:[[URL]]
        if case .convert(let requested)=request.operation,FeatureCatalog.hasFolder(request.inputs) {
            guard FeatureCatalog.folderFormats.contains(cleanFormat(requested)) else { throw NarError.unsupported("A folder can become a ZIP, TAR or GZIP archive.") }
            // One archive holds the whole selection. The folders stay, and the archive has the folder's name.
            request.options.replaceOriginals=false;request.options.renamePattern=nil
            groups=[request.inputs]
        } else if case .tool(let tool)=request.operation,[ToolKind.createPDF,.mergePDF,.createCollage,.joinVideos,.readQRCode].contains(tool) {
            for url in request.inputs { do { try requireFile(url) } catch { failed?([url]);throw error } }
            groups=[request.inputs]
        } else { groups=request.inputs.map{[$0]} }
        let oneByOne=delivered != nil && groups.count>1
        if oneByOne,let delivered {
            let width=parallelWidth(request)
            if width>1 { return try runInParallel(request,width:width,token:token,trash:trash,delivered:delivered,failed:failed,progress:progress) }
        }
        var transaction=ExportTransaction()
        defer { transaction.cleanUp() }
        var pending:[(inputs:[URL],count:Int)]=[]
        var result=ConversionResult(outputs:[]),failure:Error?
        for (index,inputs) in groups.enumerated() {
            try token.check()
            do {
            for url in inputs { try requireFile(url) }
            let destination=request.options.outputDirectory ?? inputs[0].deletingLastPathComponent()
            let area=try transaction.makeArea(destination:destination)
            var options=request.options;options.outputDirectory=area.directory
            let staged=ConversionRequest(inputs:inputs,operation:request.operation,options:options)
            let outputs=try perform(staged,token:token) { value,label in
                let detail = groups.count>1 ? "File \(index+1) of \(groups.count) · \(label)" : label
                progress(OperationProgress.map(value, from: Double(index)/Double(groups.count)*0.98, to: Double(index+1)/Double(groups.count)*0.98),detail)
            }
            try transaction.record(outputs,in:area);pending.append((inputs,outputs.count))
            if oneByOne {
                let saved=try save(transaction,pending,request:request,token:token,trash:trash)
                result.append(saved);delivered?(saved)
                transaction.cleanUp();transaction=ExportTransaction();pending=[]
            }
            progress(Double(index+1)/Double(groups.count)*0.98,"\(oneByOne ? "Saved":"Prepared") \(index+1) of \(groups.count) files")
            } catch {
                if token.isCancelled { throw error }
                failed?(inputs)
                guard oneByOne,!isDiskFull(error) else { throw error }
                if failure == nil { failure=error }
                transaction.cleanUp();transaction=ExportTransaction();pending=[]
            }
        }
        if let failure { throw failure }
        if !oneByOne {
            progress(0.98,"Saving your files…")
            do { result=try save(transaction,pending,request:request,token:token,trash:trash) }
            catch {
                if !token.isCancelled { failed?(request.inputs) }
                throw error
            }
            delivered?(result)
        }
        progress(1,"Done")
        return result
    }

    private static func cleanFormat(_ format:String)->String { format.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:". ")) }
    private static func requireFile(_ url:URL) throws {
        guard url.isFileURL,FileManager.default.fileExists(atPath:url.path) else { throw NarError.invalidInput("File not found: \(url.lastPathComponent)") }
    }

    /// With a full disk every other file would fail too, so the job stops there.
    static func isDiskFull(_ error:Error)->Bool {
        let error=error as NSError
        if error.domain == NSCocoaErrorDomain,error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain,error.code == Int(ENOSPC) { return true }
        if let cause=error.userInfo[NSUnderlyingErrorKey] as? Error,isDiskFull(cause) { return true }
        return error.localizedDescription.contains("No space left on device")
    }

    /// Moves each file to the chosen folder. A file that cannot move does not stop the others.
    private static func moveFiles(_ request:ConversionRequest,token:CancellationToken,delivered:((ConversionResult)->Void)?,failed:(([URL])->Void)?,progress:@escaping ProgressHandler) throws -> ConversionResult {
        guard let folder=request.options.outputDirectory else { throw NarError.invalidInput("Choose a folder.") }
        var result=ConversionResult(outputs:[]),failure:Error?
        let count=Double(request.inputs.count)
        for (index,source) in request.inputs.enumerated() {
            try token.check()
            let label="Moving \(source.lastPathComponent)…"
            progress(Double(index)/count,label)
            do {
                var one=ConversionResult(outputs:[source])
                if !OutputFiles.sameFolder(source.deletingLastPathComponent(),folder) {
                    let moved=try OutputFiles.move(source,into:folder,token:token) { progress((Double(index)+$0)/count,label) }
                    one.outputs=[moved.url]
                    if !moved.originalRemoved { one.keptOriginals=[source] }
                }
                one.completedInputs=[source]
                result.append(one);delivered?(one)
            } catch {
                if token.isCancelled { throw error }
                failed?([source])
                if failure == nil { failure=error }
            }
        }
        if let failure { throw failure }
        progress(1,"Done")
        return result
    }

    /// How many files to work on at once. Most work on one file leaves processor cores idle, so several at once
    /// finish much sooner. Encoding video already uses the whole machine. Web pages, SVG and rich-text folders go
    /// through Apple renderers that take one file at a time.
    static func parallelWidth(_ request:ConversionRequest,processors:Int=ProcessInfo.processInfo.activeProcessorCount, memory: UInt64 = ProcessInfo.processInfo.physicalMemory)->Int {
        var target="",stripsMetadata=false
        switch request.operation {
        case .convert(let format): target=format.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:". "))
        case .tool(let tool):
            guard [.compress,.removeMetadata,.extractArchive].contains(tool) else { return 1 }
            stripsMetadata=tool == .removeMetadata
        case .move: return 1
        }
        // A video made into sound or a GIF, or a copy without metadata, leaves cores free.
        let lightVideo=stripsMetadata || target == "gif" || ["mp3","m4a","wav","flac","ogg","opus","aiff","wma"].contains(target)
        let widest=max(1,min(8,processors-2))
        return request.inputs.map { input->Int in
            if ["svg","html","htm","rtfd","textclipping"].contains(input.pathExtension.lowercased()) { return 1 }
            switch FileCategory.detect(input) {
            case .image:
                guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
                      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = info[kCGImagePropertyPixelWidth] as? NSNumber,
                      let height = info[kCGImagePropertyPixelHeight] as? NSNumber else { return widest }
                return imageWidth(pixels: width.doubleValue * height.doubleValue, memory: memory, limit: widest)
            case .audio: return widest
            case .video: return lightVideo ? widest:1
            // Each PDF or Office job needs much more memory.
            default: return min(4,widest)
            }
        }.min() ?? 1
    }

    // Allow room for decoded pixels, intermediate buffers and the encoder.
    // Keep at least three quarters of RAM available to other work.
    static func imageWidth(pixels: Double, memory: UInt64, limit: Int) -> Int {
        let bytes = max(128 * 1024 * 1024, pixels * 24)
        return max(1, min(limit, Int(Double(memory) / 4 / bytes)))
    }

    /// One file per group, `width` at a time. Workers only write into their own staging folders; this thread
    /// moves each finished result into place, so names and originals are still handled one at a time.
    private static func runInParallel(_ request:ConversionRequest,width:Int,token:CancellationToken,trash:(URL) throws -> URL,delivered:(ConversionResult)->Void,failed:(([URL])->Void)?,progress:@escaping ProgressHandler) throws -> ConversionResult {
        let inputs=request.inputs,done=Finished()
        var next=0,running=0,saved=0,failure:Error?,diskFull=false
        // The bar counts finished files and the parts done of the files in work.
        let shares=Shares(count:inputs.count)
        var result=ConversionResult(outputs:[])
        progress(0,"Processing \(inputs.count) files…")
        while true {
            while !diskFull,!token.isCancelled,running<width,next<inputs.count {
                let input=inputs[next],index=next;next += 1
                let transaction=ExportTransaction()
                do {
                    try requireFile(input)
                    let area=try transaction.makeArea(destination:request.options.outputDirectory ?? input.deletingLastPathComponent())
                    var options=request.options;options.outputDirectory=area.directory
                    let staged=ConversionRequest(inputs:[input],operation:request.operation,options:options)
                    running += 1
                    DispatchQueue.global(qos:.userInitiated).async {
                        done.add(Finished.Item(index:index,input:input,transaction:transaction,area:area,outputs:Result { try autoreleasepool { try perform(staged,token:token) { value,_ in
                            if value.isFinite,value>=0 { progress(shares.set(index,to:value),"Processing \(inputs.count) files…") }
                        } } }))
                    }
                } catch {
                    transaction.cleanUp();failed?([input])
                    if failure == nil { failure=error }
                    diskFull=isDiskFull(error)
                }
            }
            if running == 0 { break }
            let item=done.take();running -= 1
            defer { item.transaction.cleanUp() }
            do {
                let outputs=try item.outputs.get()
                try item.transaction.record(outputs,in:item.area)
                let one=try save(item.transaction,[([item.input],outputs.count)],request:request,token:token,trash:trash)
                result.append(one);delivered(one);saved += 1
                progress(shares.set(item.index,to:1),"Saved \(saved) of \(inputs.count) files")
            } catch {
                if !token.isCancelled { failed?([item.input]) }
                if failure == nil { failure=error }
                if isDiskFull(error) { diskFull=true }
            }
        }
        try token.check()
        if let failure { throw failure }
        progress(1,"Done")
        return result
    }

    /// How far each file of a parallel job is.
    private final class Shares:@unchecked Sendable {
        private let lock=NSLock()
        private var total = 0.0
        private var parts:[Double]
        init(count:Int) { parts=Array(repeating:0,count:count) }
        /// Records one file's part and gives the whole job's progress.
        func set(_ index:Int,to value:Double)->Double {
            lock.lock();defer { lock.unlock() }
            let next = max(parts[index], min(1, value))
            total += next - parts[index]
            parts[index] = next
            return total/Double(parts.count)*0.98
        }
    }

    /// Hands finished work from the workers back to the thread that runs the job.
    private final class Finished:@unchecked Sendable {
        struct Item { let index:Int;let input:URL;let transaction:ExportTransaction;let area:ExportTransaction.Area;let outputs:Result<[URL],Error> }
        private let lock=NSLock(),ready=DispatchSemaphore(value:0)
        private var items:[Item]=[]
        func add(_ item:Item) { lock.lock();items.append(item);lock.unlock();ready.signal() }
        func take()->Item { ready.wait();lock.lock();defer { lock.unlock() };return items.removeFirst() }
    }

    /// Moves the staged results into place, then renames them or gives them their originals' places.
    private static func save(_ transaction:ExportTransaction,_ groups:[(inputs:[URL],count:Int)],request:ConversionRequest,token:CancellationToken,trash:(URL) throws -> URL) throws -> ConversionResult {
        var outputs=try transaction.publish(token:token)
        // Only a format conversion of one file into one file is renamed by the pattern.
        var renamePattern:String?
        if case .convert=request.operation { renamePattern=request.options.renamePattern }
        guard request.options.replaceOriginals else {
            if let renamePattern {
                var offset=0
                for (inputs,count) in groups {
                    if inputs.count == 1,count == 1 { outputs[offset]=OriginalReplacement.rename(outputs[offset],original:inputs[0],pattern:renamePattern) }
                    offset += count
                }
            }
            var saved = ConversionResult(outputs: outputs)
            saved.completedInputs = groups.flatMap { $0.inputs }
            return saved
        }
        // Past this point these results cannot be cancelled: they are saved, and each swap is one quick step.
        var result=ConversionResult(outputs:[]),offset=0
        // A disk without a Trash, such as many network disks, keeps the original next to the result.
        var stays=false
        func trashOrStay(_ url:URL) throws -> URL {
            do { return try trash(url) }
            catch { stays=(try? FileManager.default.attributesOfItem(atPath:url.path)) != nil;throw error }
        }
        for (inputs,count) in groups {
            stays=false
            let made=Array(outputs[offset..<offset+count]);offset += count
            guard inputs.count == 1,count >= 1 else { result.outputs += made;continue }
            if count > 1 {
                // Many results from one original, such as one image per PDF page: they stay next to
                // where the original was, and the original goes to the Trash like any other conversion.
                do {
                    let trashed=try trashOrStay(inputs[0])
                    result.replacements.append(Replacement(original:inputs[0],trashed:trashed,output:made[0],others:Array(made.dropFirst())))
                } catch where stays { result.keptOriginals.append(inputs[0]) }
                result.outputs += made;continue
            }
            do {
                if let replacement=try OriginalReplacement.replace(inputs[0],with:made[0],renamePattern:renamePattern,trash:trashOrStay) { result.replacements.append(replacement);result.outputs.append(replacement.output) }
                else { result.unchanged.append(inputs[0]) }
            } catch where stays {
                result.keptOriginals.append(inputs[0])
                result.outputs.append(renamePattern.map { OriginalReplacement.rename(made[0],original:inputs[0],pattern:$0) } ?? made[0])
            }
        }
        result.completedInputs = groups.flatMap { $0.inputs }
        return result
    }

    private static func perform(_ request:ConversionRequest,token:CancellationToken,progress:@escaping ProgressHandler) throws -> [URL] {
        var outputs:[URL]=[]
        switch request.operation {
        case .convert(let requested):
            // Engines compare exact lowercase names; accept "PDF" or ".pdf" from callers such as the CLI.
            let format=cleanFormat(requested)
            if FeatureCatalog.hasFolder(request.inputs) {
                outputs=[try FolderArchive.compress(request.inputs,format:format,into:request.options.outputDirectory,token:token,progress:progress)]
                break
            }
            for input in request.inputs {
                try token.check();progress(OperationProgress.indeterminate,"Processing \(input.lastPathComponent)…")
                switch FileCategory.detect(input) {
                case .image: outputs += try ImageEngine.convert(input,to:format,options:request.options,token:token)
                case .video,.audio: outputs += try MediaEngine.convert(input,to:format,options:request.options,token:token,progress:progress)
                case .pdf where ["png","jpg"].contains(format): outputs += try PDFEngine.render(input,to:format,options:request.options,token:token,progress:progress)
                default: outputs += try DocumentEngine.convert(input,to:format,options:request.options,token:token)
                }
            }
        case .tool(let tool):
            progress(OperationProgress.indeterminate,tool.title)
            switch tool {
            case .readQRCode: outputs=try QRCodeEngine.export(request.inputs,options:request.options,token:token,progress:progress)
            case .createPDF: outputs=try PDFEngine.create(inputs:request.inputs,options:request.options,token:token,progress:progress)
            case .mergePDF,.splitPDF,.organizePDF: outputs=try PDFEngine.tool(tool,inputs:request.inputs,options:request.options,token:token,progress:progress)
            case .extractArchive:
                for input in request.inputs { try token.check();outputs += try DocumentEngine.extractArchive(input,options:request.options,token:token) }
            case .compress,.removeMetadata:
                for input in request.inputs {
                    try token.check()
                    switch FileCategory.detect(input) {
                    case .image: outputs += try ImageEngine.tool(tool,inputs:[input],options:request.options,token:token)
                    case .video where tool == .removeMetadata && input.pathExtension.lowercased()=="gif":
                        outputs += try ImageEngine.tool(tool,inputs:[input],options:request.options,token:token)
                    case .pdf: outputs += try PDFEngine.tool(tool,inputs:[input],options:request.options,token:token,progress:progress)
                    case .audio,.video: outputs += try MediaEngine.tool(tool,inputs:[input],options:request.options,token:token,progress:progress)
                    default: throw NarError.unsupported("This tool does not support \(input.pathExtension.uppercased()) files.")
                    }
                }
            case .editImage,.annotateImage,.frameImage,.cropImage,.createCollage,.redactImage:
                outputs=try ImageEngine.tool(tool,inputs:request.inputs,options:request.options,token:token)
            default: outputs=try MediaEngine.tool(tool,inputs:request.inputs,options:request.options,token:token,progress:progress)
            }
        case .move: throw NarError.unsupported("Move does not make new files.")
        }
        try token.check();try OutputFiles.validate(outputs)
        return outputs
    }
}
