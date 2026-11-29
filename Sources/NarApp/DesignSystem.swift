import AppKit
import SwiftUI

// One shared visual language, with native light/dark appearance and motion preferences.
/// The one color the person chooses. The whole app and the wheel take their tones from it.
enum NarAccent {
    static let key="accentColor"
    static let presets:[(name:String,hex:String)]=[
        ("Pomegranate","#ED665E"),("Rose","#E8607F"),("Amber","#F59E2E"),("Gold","#D4A72C"),("Lime","#8DBA3A"),("Forest","#3DA86B"),
        ("Teal","#2BA5A0"),("Sky","#3AA3E0"),("Ocean","#4085ED"),("Indigo","#5B67E0"),("Violet","#8F66E6"),("Graphite","#6B7079")
    ]
    static var isPreset:Bool { presets.contains { $0.hex == hex.uppercased() } }
    static func hex(of color:NSColor)->String {
        let rgb=color.usingColorSpace(.sRGB) ?? color
        func byte(_ v:CGFloat)->Int { Int((max(0,min(1,v))*255).rounded()) }
        return String(format:"#%02X%02X%02X",byte(rgb.redComponent),byte(rgb.greenComponent),byte(rgb.blueComponent))
    }
    static var hex:String { UserDefaults.standard.string(forKey:key) ?? presets[0].hex }
    /// Hue, saturation and brightness of the chosen color.
    static var hsb:(h:CGFloat,s:CGFloat,b:CGFloat) {
        let color=(NSColor(cgColor:parse(hex)) ?? .systemRed).usingColorSpace(.sRGB) ?? .systemRed
        var h:CGFloat=0,s:CGFloat=0,b:CGFloat=0,a:CGFloat=0;color.getHue(&h,saturation:&s,brightness:&b,alpha:&a)
        return (h,s,b)
    }
    static func parse(_ hex:String)->CGColor {
        var value=hex.trimmingCharacters(in:.whitespaces);if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6,let n=UInt32(value,radix:16) else { return CGColor(srgbRed:0.93,green:0.40,blue:0.37,alpha:1) }
        return CGColor(srgbRed:CGFloat((n>>16)&255)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:1)
    }
    /// A tone of the accent. Saturation follows the accent's own, so a gray accent gives gray tones.
    static func tone(_ s:CGFloat,_ b:CGFloat,alpha:CGFloat=1)->NSColor {
        let accent=hsb,factor=min(1,accent.s/0.6)
        return NSColor(hue:accent.h,saturation:min(1,s*factor),brightness:b,alpha:alpha)
    }
    static func adaptive(_ light:(CGFloat,CGFloat),_ dark:(CGFloat,CGFloat),alpha:CGFloat=1)->NSColor {
        NSColor(name:nil) { appearance in
            let pair=appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark:light
            return tone(pair.0,pair.1,alpha:alpha)
        }
    }
    static var color:NSColor { NSColor(cgColor:parse(hex)) ?? .systemRed }
}

// One shared visual language, with native light/dark appearance and motion preferences.
// Every tone comes from the chosen accent, so changing it recolors the app and the wheel together.
enum NarPalette {
    static var canvas:Color { Color(nsColor:NarAccent.adaptive((0.018,1.0),(0.5,0.13))) }
    static var surface:Color { Color(nsColor:NarAccent.adaptive((0.002,1.0),(0.52,0.20),alpha:0.92)) }
    static var inset:Color { Color(nsColor:NarAccent.adaptive((0.045,0.994),(0.52,0.165))) }
    static var forest:Color { Color(nsColor:NarAccent.adaptive((0.80,0.72),(0.36,1.0))) }
    static var sand:Color { Color(nsColor:NarAccent.adaptive((0.08,0.997),(0.58,0.31))) }
    static var sage:Color { Color(nsColor:NarAccent.adaptive((0.09,0.996),(0.6,0.31),alpha:0.9)) }
    static var border:Color { Color(nsColor:NarAccent.color).opacity(0.13) }
    static var gold:NSColor { NarAccent.color }
    static let ink=NarArtwork.ink
    static var goldInk:Color { Color(nsColor:NarAccent.adaptive((0.82,0.68),(0.38,1.0))) }
    static var buttonInk:Color { Color(nsColor:NarAccent.tone(0.86,0.50)) }
    static var goldStart:Color { Color(nsColor:NarAccent.tone(0.27,1.0)) }
    static var goldEnd:Color { Color(nsColor:NarAccent.tone(0.13,1.0)) }
}
extension Color { static var nar:Color { Color(nsColor:NarPalette.gold) } }

enum NarMotion {
    static var enabled:Bool { !UserDefaults.standard.bool(forKey:"reduceAnimations") && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
enum NarAppearance {
    @MainActor static func apply(_ choice:String?=nil) {
        let choice=choice ?? UserDefaults.standard.string(forKey:"appAppearance") ?? "system"
        NSApp.appearance=choice=="light" ? NSAppearance(named:.aqua):choice=="dark" ? NSAppearance(named:.darkAqua):nil
    }
}

struct NarMotionModifier<Value:Equatable>:ViewModifier {
    let value:Value
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceAnimations") private var reduced=false
    func body(content:Content)->some View { content.animation(systemReduced || reduced ? nil:.spring(response:0.32,dampingFraction:0.88),value:value) }
}
struct NarEntrance:ViewModifier {
    var delay=0.0
    @State private var visible=false
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceAnimations") private var reduced=false
    func body(content:Content)->some View {
        content.opacity(visible ? 1:0).offset(y:visible || systemReduced || reduced ? 0:8)
            .onAppear {
                if systemReduced || reduced { visible=true }
                else { withAnimation(.easeOut(duration:0.24).delay(delay)) { visible=true } }
            }
    }
}
extension View {
    func narAnimation<V:Equatable>(value:V)->some View { modifier(NarMotionModifier(value:value)) }
    func narEntrance(delay:Double=0)->some View { modifier(NarEntrance(delay:delay)) }
    func narCard(radius:CGFloat=22)->some View {
        background(NarPalette.surface,in:RoundedRectangle(cornerRadius:radius,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
    }
}

enum NarButtonKind { case primary,secondary,quiet }
struct NarButtonStyle:ButtonStyle {
    var kind:NarButtonKind = .secondary
    var compact=false
    init(_ kind:NarButtonKind = .secondary,compact:Bool=false) { self.kind=kind;self.compact=compact }
    func makeBody(configuration:Configuration)->some View { NarButtonBody(configuration:configuration,kind:kind,compact:compact) }
}
private struct NarButtonBody:View {
    let configuration:ButtonStyleConfiguration
    let kind:NarButtonKind
    let compact:Bool
    @State private var hovered=false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceAnimations") private var reduced=false
    private var primary:Bool { kind == .primary }
    var body:some View {
        configuration.label.font(.system(size:compact ? 11:13,weight:.semibold,design:.rounded))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal:false,vertical:true)
            .frame(minHeight:compact ? 14:18,alignment:.center)
            .padding(.horizontal,compact ? 10:15).padding(.vertical,compact ? 7:11)
            .foregroundStyle(primary ? NarPalette.buttonInk:Color.primary)
            .background {
                RoundedRectangle(cornerRadius:compact ? 10:13,style:.continuous)
                    .fill(primary ? AnyShapeStyle(LinearGradient(colors:[NarPalette.goldStart,NarPalette.goldEnd],startPoint:.leading,endPoint:.trailing)):AnyShapeStyle(kind == .quiet ? Color.clear:NarPalette.surface))
                    .overlay(RoundedRectangle(cornerRadius:compact ? 10:13,style:.continuous).strokeBorder(primary ? Color.white.opacity(0.12):NarPalette.border,lineWidth:kind == .quiet ? 0:1))
            }
            .overlay(RoundedRectangle(cornerRadius:compact ? 10:13).fill(Color.primary.opacity(hovered && !primary ? 0.035:0)))
            .overlay(RoundedRectangle(cornerRadius:compact ? 10:13).strokeBorder(focused ? NarPalette.goldInk:Color.clear,lineWidth:2).padding(-3))
            .shadow(color:primary && enabled ? Color.nar.opacity(hovered ? 0.20:0.10):.clear,radius:hovered ? 9:5,y:3)
            .scaleEffect(systemReduced || reduced ? 1:configuration.isPressed ? 0.97:hovered && enabled ? 1.015:1)
            .opacity(enabled ? 1:0.4).contentShape(RoundedRectangle(cornerRadius:13))
            .onHover { hovered=$0 }
            .animation(systemReduced || reduced ? nil:.easeOut(duration:0.14),value:configuration.isPressed)
            .animation(systemReduced || reduced ? nil:.easeOut(duration:0.16),value:hovered)
    }
}
struct NarGroupBoxStyle:GroupBoxStyle {
    func makeBody(configuration:Configuration)->some View {
        VStack(alignment:.leading,spacing:16) {
            configuration.label.font(.system(size:13,weight:.semibold,design:.rounded)).foregroundStyle(NarPalette.forest)
            configuration.content
        }.padding(20).frame(maxWidth:.infinity,alignment:.leading).narCard()
    }
}

struct NarMark:View {
    var size:CGFloat=44
    var happy=false
    var body:some View {
        Image(nsImage:NarArtwork.mark(size:size*2,happy:happy)).resizable().interpolation(.high).frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct NarPill:View {
    let title:String
    var symbol:String?=nil
    var color:Color=NarPalette.forest
    var body:some View {
        HStack(spacing:5) { if let symbol { Image(systemName:symbol) };LText(title) }
            .font(.system(size:10,weight:.semibold,design:.rounded)).foregroundStyle(color == .nar ? NarPalette.goldInk:color)
            .padding(.horizontal,9).padding(.vertical,5).background(color.opacity(0.09),in:Capsule())
    }
}
struct NarPageHeading:View {
    var eyebrow:String=""
    let title:String
    var subtitle:String=""
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            if !eyebrow.isEmpty { LText(eyebrow.uppercased()).font(.system(size:10,weight:.bold,design:.rounded)).tracking(1.4).foregroundStyle(NarPalette.goldInk) }
            LText(title).font(.system(size:27,weight:.bold,design:.rounded)).tracking(-0.7)
            if !subtitle.isEmpty { LText(subtitle).font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
        }
    }
}
struct NarCheck:View {
    @State private var arrived=false
    var body:some View {
        Image(systemName:"checkmark").font(.system(size:14,weight:.bold)).foregroundStyle(NarPalette.forest)
            .frame(width:34,height:34).background(NarPalette.sage,in:Circle())
            .scaleEffect(arrived ? 1:0.75).opacity(arrived ? 1:0)
            .narAnimation(value:arrived).onAppear{arrived=true}.accessibilityHidden(true)
    }
}
