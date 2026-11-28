import AppKit
import SwiftUI

// One shared visual language, with native light/dark appearance and motion preferences.
enum NarPalette {
    /// Light, soft pomegranate tones for the light appearance; deep wine tones for dark mode.
    static func adaptive(_ light:(Double,Double,Double),_ dark:(Double,Double,Double),alpha:Double=1)->NSColor {
        NSColor(name:nil) { appearance in
            let rgb=appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark:light
            return NSColor(srgbRed:rgb.0,green:rgb.1,blue:rgb.2,alpha:alpha)
        }
    }
    static let canvas=Color(nsColor:adaptive((1.0,0.985,0.982),(0.130,0.070,0.065)))
    static let surface=Color(nsColor:adaptive((1.0,0.999,0.998),(0.200,0.100,0.095),alpha:0.92))
    static let inset=Color(nsColor:adaptive((0.994,0.960,0.955),(0.165,0.085,0.080)))
    static let forest=Color(nsColor:adaptive((0.72,0.14,0.15),(1.0,0.68,0.64)))
    static let sand=Color(nsColor:adaptive((0.997,0.927,0.917),(0.310,0.140,0.130)))
    static let sage=Color(nsColor:adaptive((0.996,0.918,0.908),(0.310,0.130,0.125),alpha:0.9))
    static let border=Color(red:0.85,green:0.22,blue:0.20).opacity(0.11)
    static let gold=NSColor(srgbRed:0.93,green:0.40,blue:0.37,alpha:1)
    static let ink=NarArtwork.ink
    static let goldInk=Color(nsColor:adaptive((0.68,0.12,0.13),(1.0,0.66,0.62)))
    static let buttonInk=Color(red:0.50,green:0.07,blue:0.09)
    static let goldStart=Color(red:1.0,green:0.77,blue:0.73)
    static let goldEnd=Color(red:1.0,green:0.89,blue:0.87)
}
extension Color { static let nar=Color(nsColor:NarPalette.gold) }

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
