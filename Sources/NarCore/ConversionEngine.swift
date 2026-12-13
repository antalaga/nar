import Foundation

public enum ConversionEngine {
    public static func run(_ request: ConversionRequest, token: CancellationToken = .init(), progress: @escaping ProgressHandler = {_,_ in}) throws -> [URL] {
        try runWithResult(request,token:token,progress:progress).outputs
    }
    /// Runs the job. With `replaceOriginals`, each one-file result takes its original's place and the original goes to the Trash.
    /// With `delivered`, a job that treats each file on its own saves each result as soon as it is ready and reports it
    /// there; those results stay if a later file fails or the job is cancelled. Without it, the job saves all or nothing.
    public static func runWithResult(_ request: ConversionRequest, token: CancellationToken = .init(), trash: (URL) throws -> URL = OriginalReplacement.moveToTrash, delivered: ((ConversionResult)->Void)? = nil, progress: @escaping ProgressHandler = {_,_ in}) throws -> ConversionResult {
        guard !request.inputs.isEmpty else { throw NarError.invalidInput("Choose at least one file.") }
        for url in request.inputs { guard url.isFileURL,FileManager.default.fileExists(atPath:url.path) else { throw NarError.invalidInput("File not found: \(url.lastPathComponent)") } }
        try token.check()
        let groups:[[URL]]
        if case .tool(let tool)=request.operation,[ToolKind.createPDF,.mergePDF,.createCollage,.joinVideos,.readQRCode].contains(tool) {
            groups=[request.inputs]
        } else { groups=request.inputs.map{[$0]} }
        let oneByOne=delivered != nil && groups.count>1
        var transaction=ExportTransaction()
        defer { transaction.cleanUp() }
        var pending:[(inputs:[URL],count:Int)]=[]
        var result=ConversionResult(outputs:[])
        for (index,inputs) in groups.enumerated() {
            try token.check()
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
        }
        if !oneByOne {
            progress(0.98,"Saving your files…")
            result=try save(transaction,pending,request:request,token:token,trash:trash)
            delivered?(result)
        }
        progress(1,"Done")
        return result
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
            return ConversionResult(outputs:outputs)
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
