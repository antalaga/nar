import AVFoundation
import Foundation
import CoreImage
import Vision

/// On-device helpers that do a job for the person: lift the subject, fix the light, find what to hide.
extension ImageEngine {
    public static var canRemoveBackground:Bool { if #available(macOS 14.0,*) { return true };return false }

    private static let liftLock=NSLock()
    nonisolated(unsafe) private static var lastLift:(source:CGImage,subject:CGImage)?

    /// The subject on a transparent background, cropped to the subject.
    /// The last result is kept, so a live preview does not run Vision again for every slider move.
    public static func liftedSubject(_ image:CGImage) throws -> CGImage {
        liftLock.lock();if let last=lastLift,last.source === image { liftLock.unlock();return last.subject };liftLock.unlock()
        guard #available(macOS 14.0,*) else { throw NarError.unsupported("Removing the background needs macOS 14 or later.") }
        let request=VNGenerateForegroundInstanceMaskRequest()
        let handler=VNImageRequestHandler(cgImage:image)
        try handler.perform([request])
        guard let observation=request.results?.first,!observation.allInstances.isEmpty else { throw NarError.invalidInput("Nar found no clear subject in this photo.") }
        let buffer=try observation.generateMaskedImage(ofInstances:observation.allInstances,from:handler,croppedToInstancesExtent:true)
        let ci=CIImage(cvPixelBuffer:buffer)
        guard let subject=imageContext.createCGImage(ci,from:ci.extent,format:.RGBA8,colorSpace:imageColorSpace) else { throw NarError.failed("Could not lift the subject.") }
        liftLock.lock();lastLift=(image,subject);liftLock.unlock()
        return subject
    }

    /// Light and color settings that suit this photo, from Core Image's auto enhance and the mean brightness.
    public static func autoAdjustments(_ image:CGImage) -> ImageAdjustments {
        var result=ImageAdjustments()
        let ci=CIImage(cgImage:image)
        for filter in ci.autoAdjustmentFilters(options:[.redEye:false,.features:[]]) {
            switch filter.name {
            case "CIHighlightShadowAdjust":
                if let highlight=filter.value(forKey:"inputHighlightAmount") as? Double { result.highlights=max(-1,min(0,highlight-1)) }
                if let shadow=filter.value(forKey:"inputShadowAmount") as? Double { result.shadows=max(0,min(1,shadow*0.6)) }
            case "CIVibrance":
                if let amount=filter.value(forKey:"inputAmount") as? Double { result.vibrance=max(-1,min(1,amount)) }
            default: break
            }
        }
        // Mean brightness in sRGB. A dark photo gets more exposure, a bright one less.
        let average=ci.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIAreaAverage",parameters:[kCIInputExtentKey:CIVector(cgRect:ci.extent)])
        var pixel=[UInt8](repeating:0,count:4)
        imageContext.render(average,toBitmap:&pixel,rowBytes:4,bounds:CGRect(x:0,y:0,width:1,height:1),format:.RGBA8,colorSpace:nil)
        let luminance=(0.2126*Double(pixel[0])+0.7152*Double(pixel[1])+0.0722*Double(pixel[2]))/255
        if luminance>0.02 {
            let exposure=log2(0.46/luminance)*0.6
            if abs(exposure)>0.08 { result.exposure=(max(-1,min(1,exposure))*100).rounded()/100 }
        }
        result.contrast=1.06
        // Color cast: find the Warmth and Tint that bring the photo's average color closest to neutral
        // gray, through the same filter the editor uses. Only a clear cast is fixed, and only partly,
        // so a sunset or a candle-lit room keeps its mood.
        let mean=CIImage(color:CIColor(red:CGFloat(pixel[0])/255,green:CGFloat(pixel[1])/255,blue:CGFloat(pixel[2])/255)).cropped(to:CGRect(x:0,y:0,width:1,height:1))
        func cast(_ temperature:Double,_ tint:Double)->Double {
            var image=mean
            if temperature != 0 || tint != 0 {
                image=image.applyingFilter("CITemperatureAndTint",parameters:["inputNeutral":CIVector(x:6500,y:0),"inputTargetNeutral":CIVector(x:6500-temperature*3000,y:-tint*100)]).cropped(to:mean.extent)
            }
            var out=[UInt8](repeating:0,count:4)
            imageContext.render(image,toBitmap:&out,rowBytes:4,bounds:mean.extent,format:.RGBA8,colorSpace:nil)
            let r=Double(out[0]),g=Double(out[1]),b=Double(out[2])
            return abs(r-b)+abs(g-(r+b)/2)
        }
        let before=cast(0,0)
        if before>12 {
            var best=(temperature:0.0,tint:0.0,score:before)
            for t in stride(from:-0.6,through:0.6,by:0.05) {
                for n in stride(from:-0.6,through:0.6,by:0.05) {
                    let score=cast(t,n);if score<best.score { best=(t,n,score) }
                }
            }
            result.temperature=(best.temperature*0.7*100).rounded()/100
            result.tint=(best.tint*0.7*100).rounded()/100
        }
        for key in [\ImageAdjustments.highlights,\.shadows,\.vibrance] { result[keyPath:key]=(result[keyPath:key]*100).rounded()/100 }
        return result
    }

    /// Auto for a video: the photo Auto on a few frames across the video, averaged, as a video look.
    public static func autoVideoLook(_ url:URL,duration:Double) -> VideoLook {
        let generator=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        generator.appliesPreferredTrackTransform=true;generator.maximumSize=CGSize(width:640,height:640)
        let times=(1...5).map { CMTime(seconds:max(0,duration)*Double($0)/6,preferredTimescale:600) }
        let frames=times.compactMap { try? generator.copyCGImage(at:$0,actualTime:nil) }
        var look=VideoLook()
        guard !frames.isEmpty else { return look }
        let all=frames.map(autoAdjustments),n=Double(all.count)
        func mean(_ key:KeyPath<ImageAdjustments,Double>)->Double { all.map { $0[keyPath:key] }.reduce(0,+)/n }
        func round(_ value:Double)->Double { (value*100).rounded()/100 }
        look.exposure=round(max(-1,min(1,mean(\.exposure))))
        look.contrast=round(mean(\.contrast))
        look.saturation=round(1+max(0,mean(\.vibrance))*0.4)
        look.warmth=round(max(-1,min(1,mean(\.temperature))))
        return look
    }

    /// Areas to hide: faces, all text, private details in text, or codes.
    public enum RedactionTarget:String,Sendable { case faces,text,sensitive,codes }

    /// `quick` reads text with the fast recognizer: less exact, but quick enough for many video frames.
    public static func redactionRegions(_ image:CGImage,target:RedactionTarget,padding:Double=0.02,quick:Bool=false) throws -> [DetectedImageRegion] {
        let bounds=CGRect(x:0,y:0,width:image.width,height:image.height)
        func pixels(_ box:CGRect)->EditRect {
            let r=CGRect(x:box.minX*Double(image.width),y:(1-box.maxY)*Double(image.height),width:box.width*Double(image.width),height:box.height*Double(image.height))
            let expanded=r.insetBy(dx:-max(2,r.width*padding),dy:-max(2,r.height*padding)).intersection(bounds).integral
            return EditRect(x:expanded.minX,y:expanded.minY,width:expanded.width,height:expanded.height)
        }
        switch target {
        case .faces: return try recognizedRegions(image,faces:true,text:false,padding:padding)
        case .text where quick:
            let request=VNRecognizeTextRequest();request.recognitionLevel = .fast;request.usesLanguageCorrection=false
            try VNImageRequestHandler(cgImage:TextReaderEngine.onWhite(image)).perform([request])
            return (request.results ?? []).map { DetectedImageRegion(kind:.text,rect:pixels($0.boundingBox),confidence:Double($0.confidence),text:$0.topCandidates(1).first?.string) }
        case .text: return try recognizedRegions(image,faces:false,text:true,padding:padding)
        case .codes:
            let request=VNDetectBarcodesRequest()
            try VNImageRequestHandler(cgImage:TextReaderEngine.onWhite(image)).perform([request])
            return (request.results ?? []).map { DetectedImageRegion(kind:.code,rect:pixels($0.boundingBox),confidence:Double($0.confidence),text:$0.payloadStringValue) }
        case .sensitive:
            let request=VNRecognizeTextRequest();request.recognitionLevel=quick ? .fast:.accurate;request.usesLanguageCorrection=false
            try VNImageRequestHandler(cgImage:TextReaderEngine.onWhite(image)).perform([request])
            var regions:[DetectedImageRegion]=[]
            for observation in request.results ?? [] {
                guard let candidate=observation.topCandidates(1).first else { continue }
                for range in sensitiveRanges(in:candidate.string) {
                    guard let box=try? candidate.boundingBox(for:range)?.boundingBox else { continue }
                    regions.append(DetectedImageRegion(kind:.sensitive,rect:pixels(box),confidence:Double(candidate.confidence),text:String(candidate.string[range])))
                }
            }
            return regions
        }
    }

    /// Card numbers, IBANs, email addresses, phone numbers, street addresses and long ID numbers.
    public static func sensitiveRanges(in text:String)->[Range<String.Index>] {
        var ranges:[Range<String.Index>]=[]
        let whole=NSRange(text.startIndex...,in:text)
        if let detector=try? NSDataDetector(types:NSTextCheckingResult.CheckingType.phoneNumber.rawValue|NSTextCheckingResult.CheckingType.address.rawValue|NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in:text,range:whole) {
                // Web links are public; email links are private.
                if match.resultType == .link,match.url?.scheme != "mailto" { continue }
                if let range=Range(match.range,in:text) { ranges.append(range) }
            }
        }
        let patterns=[
            #"\b(?:\d[ -]?){13,19}\b"#,                     // card numbers, checked with Luhn below
            #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b"#, // IBAN
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,  // email
            #"\b\d{9,}\b"#                                   // long ID or account numbers
        ]
        for (index,pattern) in patterns.enumerated() {
            guard let expression=try? NSRegularExpression(pattern:pattern) else { continue }
            for match in expression.matches(in:text,range:whole) {
                guard let range=Range(match.range,in:text) else { continue }
                if index == 0 { let digits=text[range].compactMap { $0.wholeNumberValue };guard luhn(digits) else { continue } }
                ranges.append(range)
            }
        }
        // Merge overlaps so one detail gets one box.
        let sorted=ranges.sorted { $0.lowerBound<$1.lowerBound }
        var merged:[Range<String.Index>]=[]
        for range in sorted {
            if let last=merged.last,range.lowerBound<=last.upperBound { merged[merged.count-1]=last.lowerBound..<max(last.upperBound,range.upperBound) }
            else { merged.append(range) }
        }
        return merged
    }

    static func luhn(_ digits:[Int])->Bool {
        guard digits.count>=13 else { return false }
        var sum=0
        for (index,digit) in digits.reversed().enumerated() { let d=index%2 == 1 ? digit*2:digit;sum += d>9 ? d-9:d }
        return sum%10 == 0
    }
}
