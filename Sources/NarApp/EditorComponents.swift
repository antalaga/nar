import SwiftUI
import AppKit

/// A short group of controls under a quiet label. One section is one idea.
struct PanelSection<Content:View>:View {
    let title:String
    var trailing:String?=nil
    @ViewBuilder var content:Content
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.firstTextBaseline) {
                Text(verbatim:L10n.uppercase(title)).font(.system(size:10,weight:.bold,design:.rounded)).tracking(0.9).foregroundStyle(.secondary)
                Spacer()
                if let trailing { LText(trailing).font(.system(size:11)).foregroundStyle(.secondary) }
            }
            content
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

/// One choice from a few, as chips that wrap. Used for ratios, quality and styles.
struct ChipRow<Value:Hashable>:View {
    let options:[(value:Value,label:String)]
    @Binding var selection:Value
    var minimumWidth:CGFloat=62
    var body:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:minimumWidth),spacing:6)],spacing:6) {
            ForEach(options,id:\.value) { option in
                let selected=option.value == selection
                Button { selection=option.value } label:{
                    LText(option.label).font(.system(size:11,weight:selected ? .semibold:.medium,design:.rounded)).lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth:.infinity).padding(.vertical,7)
                        .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                        .background(selected ? Color.nar.opacity(0.16):NarPalette.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                        .overlay(RoundedRectangle(cornerRadius:9,style:.continuous).strokeBorder(selected ? Color.nar.opacity(0.55):NarPalette.border,lineWidth:1))
                        .contentShape(RoundedRectangle(cornerRadius:9))
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
            }
        }
    }
}

/// A round color or pattern choice.
struct Swatch<Fill:View>:View {
    let label:String
    let selected:Bool
    let action:()->Void
    @ViewBuilder var fill:Fill
    var body:some View {
        Button(action:action) {
            fill.frame(width:26,height:26).clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.14),lineWidth:1))
                .padding(3).overlay(Circle().strokeBorder(selected ? Color.nar:Color.clear,lineWidth:2))
                .contentShape(Circle())
        }.buttonStyle(.plain).help(L10n.text(label)).accessibilityLabel(L10n.text(label)).accessibilityAddTraits(selected ? .isSelected:[])
    }
}

/// The gray-and-white squares that mean "transparent".
struct Checkerboard:View {
    var body:some View {
        Canvas { context,size in
            let cell=size.width/4
            for row in 0..<4 { for column in 0..<4 where (row+column)%2 == 0 {
                context.fill(Path(CGRect(x:CGFloat(column)*cell,y:CGFloat(row)*cell,width:cell,height:cell)),with:.color(.gray.opacity(0.35)))
            } }
        }.background(Color.white)
    }
}

/// A square tool button with an icon, for tool palettes.
struct PaletteButton:View {
    let label:String
    let symbol:String
    let selected:Bool
    let action:()->Void
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:14,weight:.medium)).frame(maxWidth:.infinity).frame(height:34)
                .foregroundStyle(selected ? NarPalette.goldInk:Color.primary)
                .background(selected ? Color.nar.opacity(0.16):NarPalette.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:9,style:.continuous).strokeBorder(selected ? Color.nar.opacity(0.55):NarPalette.border,lineWidth:1))
                .contentShape(RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).help(L10n.text(label)).accessibilityLabel(L10n.text(label)).accessibilityAddTraits(selected ? .isSelected:[])
    }
}

/// Shows the original while the pointer is held down, then returns to the edit.
struct HoldToCompare:View {
    @Binding var showingOriginal:Bool
    var body:some View {
        Label { LText(showingOriginal ? "Original":"Hold to compare") } icon:{ Image(systemName:"square.split.2x1") }
            .font(.system(size:11,weight:.semibold,design:.rounded)).padding(.horizontal,10).padding(.vertical,6)
            .foregroundStyle(showingOriginal ? NarPalette.goldInk:Color.primary)
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance:0).onChanged { _ in if !showingOriginal { showingOriginal=true } }.onEnded { _ in showingOriginal=false })
            .help(L10n.text("Hold to see the original"))
            .accessibilityAddTraits(.isButton).accessibilityLabel(L10n.text("Show original"))
            .accessibilityAction { showingOriginal.toggle() }
    }
}

/// Zoom controls that sit on the preview.
struct ZoomControl:View {
    @Binding var zoom:CGFloat
    var body:some View {
        HStack(spacing:2) {
            Button { zoom=max(0.25,zoom/1.25) } label:{ Image(systemName:"minus").frame(width:22,height:22).contentShape(Rectangle()) }.help(L10n.text("Zoom out"))
            Button { zoom=1 } label:{ Text(Int((zoom*100).rounded()),format:.percent).font(.system(size:11,weight:.medium).monospacedDigit()).frame(minWidth:40) }.help(L10n.text("Fit to window"))
            Button { zoom=min(4,zoom*1.25) } label:{ Image(systemName:"plus").frame(width:22,height:22).contentShape(Rectangle()) }.help(L10n.text("Zoom in"))
        }.buttonStyle(.plain).font(.system(size:11,weight:.semibold)).padding(.horizontal,6)
    }
}

/// A slider with its name and value. The value turns to the accent color once changed,
/// and a reset arrow appears only then.
struct AdjustmentRow:View {
    let title:String
    @Binding var value:Double
    let range:ClosedRange<Double>
    var unit:String=""
    var neutral:Double=0
    var changed:Bool { abs(value-neutral)>0.0001 }
    var valueText:String {
        // Signed percent for the -1…1 style controls, plain numbers with a unit for the others.
        if unit.isEmpty,range.lowerBound >= -2,range.upperBound <= 2 {
            let percent=Int(((value-neutral)*100).rounded())
            return percent>0 ? "+\(percent)":"\(percent)"
        }
        // Wide controls such as Size show whole numbers: 49, not 48,74.
        let digits=range.upperBound-range.lowerBound > 10 ? 0...0:0...2
        return "\(value.formatted(.number.precision(.fractionLength(digits))))\(unit.isEmpty ? "":" "+unit)"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:3) {
            HStack(spacing:6) {
                LText(title).font(.system(size:12))
                Spacer()
                if changed { Button { value=neutral } label:{ Image(systemName:"arrow.counterclockwise").font(.system(size:9,weight:.bold)) }.buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("Reset")).accessibilityLabel(L10n.text("Reset \(title)")) }
                Text(verbatim:valueText).font(.system(size:11,weight:changed ? .semibold:.regular).monospacedDigit()).foregroundStyle(changed ? NarPalette.goldInk:Color.secondary)
            }
            Slider(value:$value,in:range).tint(changed ? Color.nar:Color.secondary.opacity(0.35)).controlSize(.small).labelsHidden().accessibilityLabel(L10n.text(title))
        }.contentShape(Rectangle()).onTapGesture(count:2) { value=neutral }
    }
}

/// A quiet link-style button that opens more controls below.
struct MoreToggle:View {
    @Binding var expanded:Bool
    var title="More"
    var body:some View {
        Button { expanded.toggle() } label:{
            HStack(spacing:4) { LText(expanded ? "Less":title);Image(systemName:"chevron.down").rotationEffect(.degrees(expanded ? 180:0)) }
                .font(.system(size:11,weight:.semibold,design:.rounded)).foregroundStyle(NarPalette.goldInk).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
