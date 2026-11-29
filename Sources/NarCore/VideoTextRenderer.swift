import Foundation
import AppKit
import CoreGraphics

/// Draws one video text as a picture with a clear background. The export lays it over the video,
/// and the editor's live preview uses the same picture, so both look the same.
public enum VideoTextRenderer {
    /// A short list of clear fonts that come with macOS.
    public static let fonts:[(id:String,name:String)]=[("rounded","Rounded"),("system","System"),("serif","Serif"),("mono","Monospaced"),("condensed","Condensed"),("futura","Futura"),("impact","Impact"),("marker","Marker")]
    public static func font(_ text:VideoText,size:CGFloat)->NSFont {
        let system=NSFont.systemFont(ofSize:size,weight:.bold)
        func design(_ design:NSFontDescriptor.SystemDesign)->NSFont { system.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor:$0,size:size) } ?? system }
        switch text.font {
        case "system": return system
        case "serif": return design(.serif)
        case "mono": return design(.monospaced)
        case "condensed": return NSFont.systemFont(ofSize:size,weight:.heavy,width:.condensed)
        case "futura": return NSFont(name:"Futura-Bold",size:size) ?? system
        case "impact": return NSFont(name:"Impact",size:size) ?? NSFont.systemFont(ofSize:size,weight:.black,width:.condensed)
        case "marker": return NSFont(name:"MarkerFelt-Wide",size:size) ?? system
        default: return design(.rounded)
        }
    }
    public static func fontSize(_ text:VideoText,videoHeight:Double)->CGFloat { CGFloat(max(8,min(0.4,max(0.01,text.size))*videoHeight)) }
    public static func image(_ text:VideoText,videoHeight:Double)->CGImage? {
        let string=text.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !string.isEmpty,videoHeight>0 else { return nil }
        let size=fontSize(text,videoHeight:videoHeight)
        let font=font(text,size:size)
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
        let color=NSColor(cgColor:ImageEngine.color(text.color)) ?? .white
        var attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color,.paragraphStyle:paragraph]
        if !text.box { let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.6);shadow.shadowBlurRadius=size*0.12;shadow.shadowOffset=NSSize(width:0,height:-size*0.04);attributes[.shadow]=shadow }
        let attributed=NSAttributedString(string:string,attributes:attributes)
        let bounds=attributed.boundingRect(with:NSSize(width:CGFloat.greatestFiniteMagnitude,height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading])
        let padding=text.box ? size*0.4:size*0.2
        let width=Int(ceil(bounds.width+padding*2)),height=Int(ceil(bounds.height+padding*1.4))
        guard width>0,height>0,width<16384,height<16384,
              let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let graphics=NSGraphicsContext(cgContext:context,flipped:false)
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=graphics
        if text.box {
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect:NSRect(x:0,y:0,width:width,height:height),xRadius:size*0.3,yRadius:size*0.3).fill()
        }
        attributed.draw(with:NSRect(x:padding,y:padding*0.7,width:bounds.width,height:bounds.height),options:[.usesLineFragmentOrigin,.usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
    /// The text picture's size without drawing it, for the editor's move frame.
    public static func size(_ text:VideoText,videoHeight:Double)->CGSize {
        let string=text.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !string.isEmpty else { return .zero }
        let size=fontSize(text,videoHeight:videoHeight)
        let font=font(text,size:size)
        let bounds=NSAttributedString(string:string,attributes:[.font:font]).boundingRect(with:NSSize(width:CGFloat.greatestFiniteMagnitude,height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading])
        let padding=text.box ? size*0.4:size*0.2
        return CGSize(width:ceil(bounds.width+padding*2),height:ceil(bounds.height+padding*1.4))
    }
    /// The text picture's top left corner in a picture of the given size, kept inside the picture.
    public static func origin(_ text:VideoText,imageSize:CGSize,videoSize:CGSize)->CGPoint {
        let x=max(0,min(videoSize.width-imageSize.width,text.x*videoSize.width-imageSize.width/2))
        let y=max(0,min(videoSize.height-imageSize.height,text.y*videoSize.height-imageSize.height/2))
        return CGPoint(x:x.rounded(),y:y.rounded())
    }
}
