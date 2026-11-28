import AppKit

/// Shared vector artwork: the app, menu bar, installer icon and brand exports
/// all draw the same half pomegranate ("nar") with its crown, ruby seeds,
/// pale pith, two leaves and a few loose seeds.
enum NarArtwork {
    static let gold=NSColor(srgbRed:0.89,green:0.72,blue:0.35,alpha:1)
    static let ink=NSColor(srgbRed:0.20,green:0.25,blue:0.14,alpha:1)
    private static let ruby=NSColor(srgbRed:0.86,green:0.10,blue:0.23,alpha:1)
    private static let deepRuby=NSColor(srgbRed:0.52,green:0.04,blue:0.14,alpha:1)
    private static let pith=NSColor(srgbRed:1.0,green:0.91,blue:0.74,alpha:1)
    private static let center=CGPoint(x:0.50,y:0.60)
    private static let radius:CGFloat=0.35
    /// Map a point drawn around a fruit of radius 0.265 centred at (0.665, 0.665) onto this one.
    private static func hp(_ x:CGFloat,_ y:CGFloat)->CGPoint {
        let k=radius/0.265
        return CGPoint(x:center.x+(x-0.665)*k,y:center.y+(y-0.665)*k)
    }
    private static func rgb(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat,_ a:CGFloat=1)->CGColor { CGColor(srgbRed:r,green:g,blue:b,alpha:a) }
    private static func gradient(_ colors:[CGColor],_ locations:[CGFloat])->CGGradient { CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),colors:colors as CFArray,locations:locations)! }

    /// One pointed sepal from a base point to a tip, bowed a little to look like a petal.
    private static func petal(base:CGPoint,tip:CGPoint,width:CGFloat)->CGPath {
        let dx=tip.x-base.x,dy=tip.y-base.y,len=max(0.001,hypot(dx,dy)),nx = -dy/len,ny=dx/len
        let mid=CGPoint(x:base.x+dx*0.5,y:base.y+dy*0.5)
        let p=CGMutablePath();p.move(to:CGPoint(x:base.x-nx*width*0.5,y:base.y-ny*width*0.5))
        p.addQuadCurve(to:tip,control:CGPoint(x:mid.x-nx*width,y:mid.y-ny*width))
        p.addQuadCurve(to:CGPoint(x:base.x+nx*width*0.5,y:base.y+ny*width*0.5),control:CGPoint(x:mid.x+nx*width,y:mid.y+ny*width));p.closeSubpath();return p
    }
    private static func crown()->[CGPath] {
        let b=[(0.60,0.43),(0.63,0.425),(0.665,0.42),(0.70,0.425),(0.73,0.43)]
        let t=[(0.52,0.335),(0.575,0.285),(0.655,0.262),(0.745,0.288),(0.80,0.34)]
        return zip(b,t).map { petal(base:hp($0.0,$0.1),tip:hp($1.0,$1.1),width:0.055) }
    }
    private static func leaf(base:CGPoint,tip:CGPoint,bulge:CGFloat)->CGPath {
        let dx=tip.x-base.x,dy=tip.y-base.y,len=max(0.001,hypot(dx,dy)),nx = -dy/len,ny=dx/len
        let mid=CGPoint(x:base.x+dx*0.5,y:base.y+dy*0.5)
        let p=CGMutablePath();p.move(to:base)
        p.addQuadCurve(to:tip,control:CGPoint(x:mid.x+nx*bulge*2,y:mid.y+ny*bulge*2))
        p.addQuadCurve(to:base,control:CGPoint(x:mid.x-nx*bulge*2,y:mid.y-ny*bulge*2));p.closeSubpath();return p
    }
    private static func seed(_ c:CGContext,_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) {
        c.setFillColor(deepRuby.cgColor);c.fillEllipse(in:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
        c.setFillColor(ruby.cgColor);c.fillEllipse(in:CGRect(x:x-r*0.86,y:y-r*0.86,width:1.72*r,height:1.72*r))
        c.setFillColor(NSColor.white.withAlphaComponent(0.6).cgColor);c.fillEllipse(in:CGRect(x:x-r*0.55,y:y-r*0.66,width:r*0.5,height:r*0.62))
    }
    private static func sparkle(_ c:CGContext,_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:CGColor) {
        let p=CGMutablePath();p.move(to:CGPoint(x:x,y:y-r));p.addQuadCurve(to:CGPoint(x:x+r,y:y),control:CGPoint(x:x+r*0.15,y:y-r*0.15))
        p.addQuadCurve(to:CGPoint(x:x,y:y+r),control:CGPoint(x:x+r*0.15,y:y+r*0.15));p.addQuadCurve(to:CGPoint(x:x-r,y:y),control:CGPoint(x:x-r*0.15,y:y+r*0.15))
        p.addQuadCurve(to:CGPoint(x:x,y:y-r),control:CGPoint(x:x-r*0.15,y:y-r*0.15));c.setFillColor(color);c.addPath(p);c.fillPath()
    }
    /// Seed positions inside the fruit: a staggered grid kept off the rim.
    private static func seeds(spacing:CGFloat,margin:CGFloat)->[CGPoint] {
        var points=[CGPoint](),row=0,y=center.y-radius+0.05
        while y<center.y+radius {
            var x=center.x-radius+(row%2==0 ? 0.04:0.04+spacing/2)
            while x<center.x+radius {
                if hypot(x-center.x,y-center.y)<radius-margin { points.append(CGPoint(x:x,y:y)) }
                x+=spacing
            }
            y+=spacing*0.9;row+=1
        }
        return points
    }

    static func draw(in rect:NSRect,happy:Bool=false,monochrome:Bool=false) {
        guard let c=NSGraphicsContext.current?.cgContext else { return }
        c.saveGState();defer{c.restoreGState()}
        c.translateBy(x:rect.minX,y:rect.maxY);c.scaleBy(x:rect.width,y:-rect.height)
        c.setLineJoin(.round);c.setLineCap(.round)
        let fruit=CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius)
        if monochrome { drawMonochrome(c,fruit);return }

        // Leaves sit behind the fruit.
        for item in [(CGPoint(x:0.80,y:0.46),CGPoint(x:0.97,y:0.20),CGFloat(0.05)),(CGPoint(x:0.84,y:0.80),CGPoint(x:1.0,y:0.92),CGFloat(0.04))] {
            let path=leaf(base:item.0,tip:item.1,bulge:item.2)
            c.saveGState();c.addPath(path);c.clip()
            c.drawLinearGradient(gradient([rgb(0.40,0.58,0.27),rgb(0.64,0.80,0.46)],[0,1]),start:item.0,end:item.1,options:[])
            c.restoreGState()
            c.setStrokeColor(rgb(0.30,0.46,0.20,0.7));c.setLineWidth(0.008);c.move(to:item.0);c.addLine(to:CGPoint(x:item.0.x+(item.1.x-item.0.x)*0.85,y:item.0.y+(item.1.y-item.0.y)*0.85));c.strokePath()
        }

        // Crown, peach at the tips.
        for path in crown() {
            c.setFillColor(rgb(0.93,0.42,0.36));c.addPath(path);c.fillPath()
            c.saveGState();c.addPath(path);c.clip()
            c.drawLinearGradient(gradient([rgb(0.93,0.42,0.36,0),rgb(1.0,0.72,0.52,0.95)],[0,1]),start:hp(0.66,0.43),end:hp(0.66,0.27),options:[])
            c.restoreGState()
        }

        // Skin, pale rim, seeds, pith.
        c.saveGState();c.addEllipse(in:fruit);c.clip()
        c.drawLinearGradient(gradient([rgb(1.0,0.45,0.55),rgb(0.82,0.10,0.26)],[0,1]),start:CGPoint(x:fruit.minX,y:fruit.minY),end:CGPoint(x:fruit.maxX,y:fruit.maxY),options:[])
        c.restoreGState()
        c.setFillColor(rgb(1.0,0.94,0.84));c.fillEllipse(in:fruit.insetBy(dx:0.026,dy:0.026))
        c.setFillColor(deepRuby.cgColor);c.fillEllipse(in:fruit.insetBy(dx:0.062,dy:0.062))
        for point in seeds(spacing:0.074,margin:0.105) { seed(c,point.x,point.y,0.035) }
        c.saveGState();c.addEllipse(in:fruit.insetBy(dx:0.026,dy:0.026));c.clip()
        c.setFillColor(pith.cgColor)
        let wedge=CGMutablePath();wedge.move(to:hp(0.595,0.40));wedge.addLine(to:hp(0.735,0.40))
        wedge.addQuadCurve(to:hp(0.675,0.64),control:hp(0.715,0.52));wedge.addQuadCurve(to:hp(0.595,0.40),control:hp(0.625,0.52))
        c.addPath(wedge);c.fillPath()
        c.setStrokeColor(pith.cgColor);c.setLineWidth(0.02)
        for end in [hp(0.575,0.745),hp(0.775,0.74),hp(0.67,0.80)] { let start=hp(0.675,0.62);c.move(to:start);c.addQuadCurve(to:end,control:CGPoint(x:(start.x+end.x)/2,y:start.y+0.04));c.strokePath() }
        c.restoreGState()

        // Loose seeds and sparkles for a sweet finish.
        for point in [CGPoint(x:0.09,y:0.90),CGPoint(x:0.19,y:0.965),CGPoint(x:0.80,y:0.975)] { seed(c,point.x,point.y,0.024) }
        sparkle(c,0.10,0.28,0.05,rgb(1.0,0.80,0.45,0.95));sparkle(c,0.19,0.17,0.025,rgb(1.0,0.80,0.45,0.9))
    }

    /// Menu-bar version: one-colour silhouette. Seeds are cut out of the fruit.
    private static func drawMonochrome(_ c:CGContext,_ fruit:CGRect) {
        c.setFillColor(NSColor.black.cgColor);c.setStrokeColor(NSColor.black.cgColor)
        for path in crown() { c.addPath(path);c.fillPath() }
        c.fillEllipse(in:fruit)
        c.setBlendMode(.clear)
        for point in seeds(spacing:0.105,margin:0.10) { c.fillEllipse(in:CGRect(x:point.x-0.04,y:point.y-0.04,width:0.08,height:0.08)) }
        c.setBlendMode(.normal)
    }

    static func mark(size:CGFloat,happy:Bool=false)->NSImage {
        NSImage(size:NSSize(width:size,height:size),flipped:false) { rect in draw(in:rect,happy:happy);return true }
    }
    static func menuIcon(updateAvailable:Bool=false)->NSImage {
        let image=NSImage(size:NSSize(width:20,height:20),flipped:false) { rect in
            draw(in:rect.insetBy(dx:0.5,dy:0.5),monochrome:true)
            if updateAvailable { NSColor.black.setFill();NSBezierPath(ovalIn:NSRect(x:15,y:15,width:4,height:4)).fill() }
            return true
        }
        image.isTemplate=true;image.accessibilityDescription=updateAvailable ? "Nar update available":"Nar";return image
    }
}
