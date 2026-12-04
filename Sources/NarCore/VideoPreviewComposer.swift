import Foundation
import AVFoundation
import CoreImage

/// What the live preview draws over each frame: hidden areas with their real effect, and text.
public struct VideoPreviewSettings:Equatable,Sendable {
    public var redactions:[VideoRedaction]
    public var mode:String
    public var strength:Double?
    public var color:String
    public var texts:[VideoText]
    public var videoSize:CGSize
    public var look:VideoLook?=nil
    public var marks:[VideoMark]=[]
    public init(redactions:[VideoRedaction],mode:String,strength:Double?,color:String,texts:[VideoText],videoSize:CGSize,look:VideoLook?=nil,marks:[VideoMark]=[]) {
        self.redactions=redactions;self.mode=mode;self.strength=strength;self.color=color;self.texts=texts;self.videoSize=videoSize;self.look=look;self.marks=marks
    }
    public var isEmpty:Bool { redactions.isEmpty && texts.isEmpty && marks.isEmpty && (look?.isNeutral ?? true) }
    public static func == (a:Self,b:Self)->Bool {
        a.look == b.look && a.marks == b.marks && a.mode == b.mode && a.strength == b.strength && a.color == b.color && a.texts == b.texts && a.videoSize == b.videoSize
            && a.redactions.count == b.redactions.count && zip(a.redactions,b.redactions).allSatisfy { $0.rect == $1.rect && $0.start == $1.start && $0.end == $1.end }
    }
}

public enum VideoPreviewComposer {
    /// A video composition that applies the settings to every frame while the video plays.
    public static func composition(for asset:AVAsset,settings:VideoPreviewSettings) async throws -> AVVideoComposition {
        let texts:[(VideoText,CIImage)]=settings.texts.compactMap { text in VideoTextRenderer.image(text,videoHeight:settings.videoSize.height).map { (text,CIImage(cgImage:$0)) } }
        let marks:[(VideoMark,CIImage)]=settings.marks.compactMap { mark in (try? VideoMarkRenderer.image(mark,videoSize:settings.videoSize)).flatMap { $0 }.map { (mark,CIImage(cgImage:$0)) } }
        let look=settings.look.flatMap { $0.isNeutral ? nil:$0 }
        let solid=CIColor(cgColor:ImageEngine.color(settings.color).copy(alpha:CGFloat(RedactionStrength.opacity(settings.strength))) ?? CGColor(gray:0,alpha:1))
        let composition=try await AVMutableVideoComposition.videoComposition(with:asset) { request in
            let source=request.sourceImage,extent=source.extent,time=request.compositionTime.seconds
            let sx=extent.width/max(1,settings.videoSize.width),sy=extent.height/max(1,settings.videoSize.height)
            var output=source
            if let look {
                if look.exposure != 0 { output=output.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:look.exposure]) }
                if look.contrast != 1 || look.saturation != 1 { output=output.applyingFilter("CIColorControls",parameters:[kCIInputContrastKey:look.contrast,kCIInputSaturationKey:look.saturation]) }
                if look.warmth != 0 { output=output.applyingFilter("CITemperatureAndTint",parameters:["inputNeutral":CIVector(x:6500,y:0),"inputTargetNeutral":CIVector(x:6500-3000*max(-1,min(1,look.warmth)),y:0)]) }
                if look.sharpen>0 { output=output.applyingFilter("CISharpenLuminance",parameters:[kCIInputSharpnessKey:look.sharpen*0.8]) }
                if look.vignette>0 { output=output.applyingFilter("CIVignette",parameters:[kCIInputIntensityKey:min(2,look.vignette),kCIInputRadiusKey:2]) }
                output=output.cropped(to:extent)
            }
            for area in settings.redactions where time >= area.start && time < (area.end ?? .infinity) {
                // Core Image counts from the bottom; the editor counts from the top.
                let rect=CGRect(x:extent.minX+area.rect.x*sx,y:extent.maxY-(area.rect.y+area.rect.height)*sy,width:area.rect.width*sx,height:area.rect.height*sy).intersection(extent)
                guard !rect.isNull,rect.width>=1,rect.height>=1 else { continue }
                let side=Double(min(area.rect.width,area.rect.height))
                let patch:CIImage
                switch settings.mode {
                case "pixelate":
                    let block=RedactionStrength.blockSize(settings.strength,side:side,fallback:16)*Double(sx)
                    patch=output.cropped(to:rect).clampedToExtent().applyingFilter("CIPixellate",parameters:[kCIInputScaleKey:max(2,block),kCIInputCenterKey:CIVector(x:rect.minX,y:rect.minY)]).cropped(to:rect)
                case "blur":
                    let radius=RedactionStrength.blurRadius(settings.strength,side:side,fallback:20)*Double(sx)
                    patch=output.cropped(to:rect).clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius]).cropped(to:rect)
                default:
                    patch=CIImage(color:solid).cropped(to:rect)
                }
                output=patch.composited(over:output)
            }
            for (mark,image) in marks where time >= mark.start && time < (mark.end ?? .infinity) {
                output=image.transformed(by:CGAffineTransform(scaleX:sx,y:sy)).transformed(by:CGAffineTransform(translationX:extent.minX,y:extent.minY)).composited(over:output)
            }
            for (text,image) in texts where time >= text.start && time < (text.end ?? .infinity) {
                let origin=VideoTextRenderer.origin(text,imageSize:image.extent.size,videoSize:settings.videoSize)
                let placed=image.transformed(by:CGAffineTransform(scaleX:sx,y:sy)).transformed(by:CGAffineTransform(translationX:extent.minX+origin.x*sx,y:extent.maxY-(origin.y+image.extent.height)*sy))
                output=placed.composited(over:output)
            }
            request.finish(with:output.cropped(to:extent),context:nil)
        }
        // iPhone videos are often HDR (HLG or Dolby Vision). The player shows a filtered HDR frame far
        // brighter than the plain video. Standard video color makes AVFoundation tone-map each frame
        // first, so the preview never jumps to a glaring picture. Other videos keep their own color.
        if !(try await asset.loadTracks(withMediaCharacteristic:.containsHDRVideo)).isEmpty { applyStandardColor(to:composition) }
        return composition
    }
    static func applyStandardColor(to composition:AVMutableVideoComposition) {
        composition.colorPrimaries=AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction=AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix=AVVideoYCbCrMatrix_ITU_R_709_2
    }
}
