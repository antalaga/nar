import AppKit

/// Nar's logo. The app, the menu bar, the app icon and the pictures for GitHub all draw it from here.
/// The tile, the skin, the crown and the size are those of Nar Player's logo, so the two apps look like
/// one family. The inside is Nar's own: round seeds in rows and cream veins, with no play sign.
/// Points are in the 1024 square of Nar Player's icon, with y down. After a change, run the command in
/// scripts/make-icon.swift.
enum NarArtwork {
    static let gold=NSColor(srgbRed:0.89,green:0.72,blue:0.35,alpha:1)
    static let ink=NSColor(srgbRed:0.20,green:0.25,blue:0.14,alpha:1)
    private static let center=CGPoint(x:512,y:570)
    /// The square around the fruit and its crown, for the logo without a tile.
    private static let markSquare=CGRect(x:152,y:158,width:720,height:720)
    private static func rgb(_ hex:Int,_ alpha:CGFloat=1)->CGColor {
        CGColor(srgbRed:CGFloat(hex>>16&255)/255,green:CGFloat(hex>>8&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
    }
    private static func gradient(_ stops:[(CGFloat,CGColor)])->CGGradient {
        CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),colors:stops.map(\.1) as CFArray,locations:stops.map(\.0))!
    }
    private static func circle(_ point:CGPoint,_ radius:CGFloat)->CGRect { CGRect(x:point.x-radius,y:point.y-radius,width:2*radius,height:2*radius) }
    private static func fill(_ c:CGContext,_ path:CGPath,_ colors:CGGradient,from start:CGPoint,to end:CGPoint) {
        c.saveGState();c.addPath(path);c.clip();c.drawLinearGradient(colors,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation]);c.restoreGState()
    }

    // MARK: Shapes shared with Nar Player

    private static let tile=CGPath(roundedRect:CGRect(x:100,y:100,width:824,height:824),cornerWidth:185,cornerHeight:185,transform:nil)
    /// The two sepals behind the crown.
    private static let backSepals:CGPath={
        let p=CGMutablePath()
        p.move(to:CGPoint(x:462,y:302));p.addQuadCurve(to:CGPoint(x:434,y:172),control:CGPoint(x:418,y:224));p.addQuadCurve(to:CGPoint(x:500,y:302),control:CGPoint(x:486,y:206));p.closeSubpath()
        p.move(to:CGPoint(x:562,y:302));p.addQuadCurve(to:CGPoint(x:590,y:172),control:CGPoint(x:606,y:224));p.addQuadCurve(to:CGPoint(x:524,y:302),control:CGPoint(x:538,y:206));p.closeSubpath()
        return p
    }()
    private static let crown:CGPath={
        let p=CGMutablePath()
        p.move(to:CGPoint(x:352,y:216))
        p.addCurve(to:CGPoint(x:437,y:284),control1:CGPoint(x:408,y:222),control2:CGPoint(x:438,y:250))
        p.addCurve(to:CGPoint(x:366,y:340),control1:CGPoint(x:436,y:312),control2:CGPoint(x:408,y:324))
        p.addLine(to:CGPoint(x:512,y:420));p.addLine(to:CGPoint(x:658,y:340))
        p.addCurve(to:CGPoint(x:587,y:284),control1:CGPoint(x:616,y:324),control2:CGPoint(x:588,y:312))
        p.addCurve(to:CGPoint(x:672,y:216),control1:CGPoint(x:586,y:250),control2:CGPoint(x:616,y:222))
        p.addCurve(to:CGPoint(x:560,y:250),control1:CGPoint(x:622,y:196),control2:CGPoint(x:582,y:210))
        p.addQuadCurve(to:CGPoint(x:512,y:168),control:CGPoint(x:546,y:200))
        p.addQuadCurve(to:CGPoint(x:464,y:250),control:CGPoint(x:478,y:200))
        p.addCurve(to:CGPoint(x:352,y:216),control1:CGPoint(x:442,y:210),control2:CGPoint(x:402,y:196));p.closeSubpath()
        return p
    }()
    /// A shape with its 8 point round edge: the shape itself, then the edge.
    private static func round(_ path:CGPath)->[CGPath] { [path,path.copy(strokingWithWidth:8,lineCap:.round,lineJoin:.round,miterLimit:4)] }
    private static func skin(_ c:CGContext,shadow:CGFloat) {
        for path in round(backSepals) { fill(c,path,gradient([(0,rgb(0xD9704A)),(1,rgb(0x8E1C33))]),from:CGPoint(x:512,y:168),to:CGPoint(x:512,y:306)) }
        c.saveGState()
        if shadow>0 { c.setShadow(offset:CGSize(width:0,height:-12*shadow),blur:28*shadow,color:rgb(0,0.28)) }
        c.beginTransparencyLayer(auxiliaryInfo:nil)
        let colors=gradient([(0,rgb(0xF8A877)),(0.2,rgb(0xEE6A6C)),(0.42,rgb(0xEC5A72)),(1,rgb(0xC41C43))])
        for path in round(crown)+[CGPath(ellipseIn:circle(center,294),transform:nil)] { fill(c,path,colors,from:CGPoint(x:470,y:170),to:CGPoint(x:560,y:860)) }
        c.endTransparencyLayer();c.restoreGState()
        c.setFillColor(rgb(0xFCEBD0));c.fillEllipse(in:circle(center,266))
    }

    // MARK: Nar's own inside

    private static let cream=rgb(0xFFE8BD)
    private static func seed(_ c:CGContext,_ point:CGPoint,_ r:CGFloat) {
        c.saveGState();c.addEllipse(in:circle(point,r));c.clip()
        c.drawRadialGradient(gradient([(0,rgb(0xFF5E78)),(0.55,rgb(0xDC1B42)),(1,rgb(0xA80E31))]),startCenter:CGPoint(x:point.x-r*0.3,y:point.y-r*0.36),startRadius:0,endCenter:point,endRadius:r*1.12,options:[.drawsAfterEndLocation])
        c.restoreGState()
        c.setFillColor(rgb(0xFFFFFF,0.6));c.fillEllipse(in:CGRect(x:point.x-r*0.52,y:point.y-r*0.62,width:r*0.42,height:r*0.52))
    }
    /// Seeds in rows, each row moved by half a step.
    private static func seeds(step:CGFloat,limit:CGFloat)->[CGPoint] {
        var points:[CGPoint]=[]
        for row in -6...6 {
            let y=center.y+CGFloat(row)*step*0.9,shift=row%2 == 0 ? 0:step/2
            for column in -7...7 {
                let x=center.x+CGFloat(column)*step+shift
                if hypot(x-center.x,y-center.y)<limit { points.append(CGPoint(x:x,y:y)) }
            }
        }
        return points
    }
    /// The cream wedge under the crown, and the veins that grow from its point.
    private static let wedge:CGPath={
        let p=CGMutablePath();p.move(to:CGPoint(x:436,y:300));p.addLine(to:CGPoint(x:588,y:300))
        p.addQuadCurve(to:CGPoint(x:522,y:540),control:CGPoint(x:566,y:426));p.addQuadCurve(to:CGPoint(x:502,y:540),control:CGPoint(x:512,y:556))
        p.addQuadCurve(to:CGPoint(x:436,y:300),control:CGPoint(x:458,y:426));p.closeSubpath();return p
    }()
    private static func inside(_ c:CGContext,simple:Bool) {
        c.setFillColor(rgb(0x7A0A25));c.fillEllipse(in:circle(center,simple ? 226:242))
        c.saveGState();c.addEllipse(in:circle(center,266));c.clip()
        if simple { for point in seeds(step:124,limit:190) { seed(c,point,54) } }
        else { for point in seeds(step:58,limit:218) { seed(c,point,26) } }
        c.addPath(wedge);c.setFillColor(cream);c.fillPath()
        if !simple {
            c.setStrokeColor(cream);c.setLineWidth(17);c.setLineCap(.round)
            for (end,bend) in [(CGPoint(x:404,y:684),CGPoint(x:436,y:590)),(CGPoint(x:512,y:742),CGPoint(x:512,y:640)),(CGPoint(x:620,y:684),CGPoint(x:588,y:590))] {
                c.move(to:CGPoint(x:512,y:534));c.addQuadCurve(to:end,control:bend);c.strokePath()
            }
        }
        c.restoreGState()
    }

    // MARK: The logo

    private static func draw(_ square:CGRect,in rect:NSRect,_ body:(CGContext)->Void) {
        guard let c=NSGraphicsContext.current?.cgContext else { return }
        c.saveGState();defer { c.restoreGState() }
        c.translateBy(x:rect.minX,y:rect.maxY);c.scaleBy(x:rect.width/square.width,y:-rect.height/square.height);c.translateBy(x:-square.minX,y:-square.minY)
        body(c)
    }
    /// The logo without a tile. Small sizes have fewer, larger seeds.
    static func draw(in rect:NSRect) { draw(markSquare,in:rect) { skin($0,shadow:0);inside($0,simple:rect.width<40) } }
    /// The app icon: the logo on the dark tile.
    static func drawIcon(in rect:NSRect) {
        let scale=rect.width/1024
        draw(CGRect(x:0,y:0,width:1024,height:1024),in:rect) { c in
            c.saveGState();c.setShadow(offset:CGSize(width:0,height:-12*scale),blur:28*scale,color:rgb(0,0.28));c.addPath(tile);c.setFillColor(rgb(0x260E19));c.fillPath();c.restoreGState()
            fill(c,tile,gradient([(0,rgb(0x45182C)),(0.55,rgb(0x260E19)),(1,rgb(0x150A0F))]),from:CGPoint(x:512,y:100),to:CGPoint(x:512,y:924))
            c.saveGState();c.addPath(tile);c.clip()
            c.drawRadialGradient(gradient([(0,rgb(0xE3294A,0.34)),(1,rgb(0xE3294A,0))]),startCenter:CGPoint(x:512,y:560),startRadius:0,endCenter:CGPoint(x:512,y:560),endRadius:470,options:[])
            skin(c,shadow:scale);inside(c,simple:rect.width<=32);c.restoreGState()
            c.addPath(tile);c.setStrokeColor(rgb(0xFFFFFF,0.16));c.setLineWidth(4);c.strokePath()
        }
    }
    /// The menu bar version: one color, with the seeds and the crown cut out.
    private static func drawMonochrome(in rect:NSRect) {
        draw(markSquare,in:rect) { c in
            c.setFillColor(rgb(0));for path in round(crown) { c.addPath(path);c.fillPath() };c.fillEllipse(in:circle(center,294))
            c.setBlendMode(.clear);for point in seeds(step:136,limit:200) { c.fillEllipse(in:circle(point,50)) };c.setBlendMode(.normal)
        }
    }

    static func mark(size:CGFloat)->NSImage {
        NSImage(size:NSSize(width:size,height:size),flipped:false) { rect in draw(in:rect);return true }
    }
    static func menuIcon(updateAvailable:Bool=false)->NSImage {
        let image=NSImage(size:NSSize(width:20,height:20),flipped:false) { rect in
            drawMonochrome(in:rect.insetBy(dx:0.5,dy:0.5))
            if updateAvailable { NSColor.black.setFill();NSBezierPath(ovalIn:NSRect(x:15,y:15,width:4,height:4)).fill() }
            return true
        }
        image.isTemplate=true;image.accessibilityDescription=updateAvailable ? "Nar update available":"Nar";return image
    }
}
