import Foundation
import CoreGraphics

/// Draws one video mark on a clear picture the size of the video. The export lays it over the
/// video, and the live preview uses the same picture.
public enum VideoMarkRenderer {
    public static func image(_ mark:VideoMark,videoSize:CGSize) throws -> CGImage? {
        let width=Int(videoSize.width),height=Int(videoSize.height)
        guard width>0,height>0,width<=16384,height<=16384,
              let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let blank=context.makeImage() else { return nil }
        // A magnifier needs the picture under it, which a video mark does not have, so it is left out.
        guard mark.mark.kind != .magnifier && mark.mark.kind != .image else { return nil }
        try ImageEngine.drawAnnotations([mark.mark],in:context,source:blank)
        return context.makeImage()
    }
}
