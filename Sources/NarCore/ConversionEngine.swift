import Foundation
import ImageIO

public enum ConversionEngine {
    public static func run(_ request: ConversionRequest, token: CancellationToken = .init(), progress: @escaping ProgressHandler = {_,_ in}) throws -> [URL] {
        try runWithResult(request,token:token,progress:progress).outputs
    }
    /// Runs the job. With `replaceOriginals`, each one-file result takes its original's place and the original goes to the Trash.
    /// With `delivered`, a job that treats each file on its own saves each result as soon as it is ready and reports it
    /// there; those results stay if a later file fails or the job is cancelled. Without it, the job saves all or nothing.
    public static func runWithResult(_ request: ConversionRequest, token: CancellationToken = .init(), trash: (URL) throws -> URL = OriginalReplacement.moveToTrash, delivered: ((ConversionResult)->Void)? = nil, failed: (([URL])->Void)? = nil, progress: @escaping ProgressHandler = {_,_ in}) throws -> ConversionResult {
        guard !request.inputs.isEmpty else { throw NarError.invalidInput("Choose at least one file.") }
        for url in request.inputs { guard url.isFileURL,FileManager.default.fileExists(atPath:url.path) else { failed?([url]); throw NarError.invalidInput("File not found: \(url.lastPathComponent)") } }
        try token.check()
        let groups:[[URL]]
        if case .tool(let tool)=request.operation,[ToolKind.createPDF,.mergePDF,.createCollage,.joinVideos,.readQRCode].contains(tool) {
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
        var result=ConversionResult(outputs:[])
        for (index,inputs) in groups.enumerated() {
            try token.check()
            var completed = false
            defer { if !completed && !token.isCancelled { failed?(inputs) } }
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
            completed = true
            progress(Double(index+1)/Double(groups.count)*0.98,"\(oneByOne ? "Saved":"Prepared") \(index+1) of \(groups.count) files")
        }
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
        var next=0,running=0,saved=0,failure:Error?
        // The bar counts finished files and the parts done of the files in work.
        let shares=Shares(count:inputs.count)
        var result=ConversionResult(outputs:[])
        progress(0,"Processing \(inputs.count) files…")
        while true {
            while failure == nil,!token.isCancelled,running<width,next<inputs.count {
                let input=inputs[next],index=next;next += 1
                let transaction=ExportTransaction()
                do {
                    let area=try transaction.makeArea(destination:request.options.outputDirectory ?? input.deletingLastPathComponent())
                    var options=request.options;options.outputDirectory=area.directory
                    let staged=ConversionRequest(inputs:[input],operation:request.operation,options:options)
                    running += 1
                    DispatchQueue.global(qos:.userInitiated).async {
                        done.add(Finished.Item(index:index,input:input,transaction:transaction,area:area,outputs:Result { try autoreleasepool { try perform(staged,token:token) { value,_ in
                            if value.isFinite,value>=0 { progress(shares.set(index,to:value),"Processing \(inputs.count) files…") }
                        } } }))
                    }
                } catch { transaction.cleanUp();failed?([input]);failure=error }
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
        for (inputs,count) in groups {
            let made=Array(outputs[offset..<offset+count]);offset += count
            guard inputs.count == 1,count >= 1 else { result.outputs += made;continue }
            if count > 1 {
                // Many results from one original, such as one image per PDF page: they stay next to
                // where the original was, and the original goes to the Trash like any other conversion.
                let trashed=try trash(inputs[0])
                result.replacements.append(Replacement(original:inputs[0],trashed:trashed,output:made[0],others:Array(made.dropFirst())))
                result.outputs += made;continue
            }
            if let replacement=try OriginalReplacement.replace(inputs[0],with:made[0],renamePattern:renamePattern,trash:trash) { result.replacements.append(replacement);result.outputs.append(replacement.output) }
            else { result.unchanged.append(inputs[0]) }
        }
        result.completedInputs = groups.flatMap { $0.inputs }
        return result
    }

    private static func perform(_ request:ConversionRequest,token:CancellationToken,progress:@escaping ProgressHandler) throws -> [URL] {
        var outputs:[URL]=[]
        switch request.operation {
        case .convert(let requested):
            // Engines compare exact lowercase names; accept "PDF" or ".pdf" from callers such as the CLI.
            let format=requested.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:". "))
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
        }
        try token.check();try OutputFiles.validate(outputs)
        return outputs
    }
}
