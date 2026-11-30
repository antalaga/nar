import SwiftUI
import NarCore

/// What the player shows for a song: the cover picture, five moving wave styles that follow the song's
/// real loudness, or a black screen. A click on it moves to the next one.
struct AudioVisual:View {
    @ObservedObject var model:PlayerModel
    var body:some View {
        switch model.visual {
        case 0: picture
        case 6: Color.black
        default:
            TimelineView(.animation) { timeline in
                Canvas { context,size in
                    let phase=timeline.date.timeIntervalSinceReferenceDate
                    switch model.visual {
                    case 1: bars(context,size)
                    case 2: scope(context,size,phase:phase)
                    case 3: ring(context,size,phase:phase)
                    case 4: scrolling(context,size)
                    default: pulse(context,size,phase:phase)
                    }
                }
            }.overlay(alignment:.top) {
                Text(verbatim:model.title).font(.system(size:15,weight:.semibold,design:.rounded)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).padding(.top,28).padding(.horizontal,40)
            }
        }
    }
    var picture:some View {
        VStack(spacing:18) {
            ZStack {
                RoundedRectangle(cornerRadius:20,style:.continuous).fill(Color.white.opacity(0.08))
                if let artwork=model.artwork { Image(nsImage:artwork).resizable().scaledToFill() }
                else { Image(systemName:"music.note").font(.system(size:80,weight:.light)).foregroundStyle(.white.opacity(0.5)) }
            }.frame(width:260,height:260).clipShape(RoundedRectangle(cornerRadius:20,style:.continuous)).shadow(radius:20)
            VStack(spacing:6) {
                Text(verbatim:model.title).font(.system(size:20,weight:.semibold,design:.rounded)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                if !model.artist.isEmpty { Text(verbatim:model.artist).font(.system(size:14)).foregroundStyle(.white.opacity(0.65)) }
            }.padding(.horizontal,40)
        }.padding(.bottom,80)
    }

    // MARK: Loudness

    /// The peak index at the playhead.
    var position:Int {
        guard !model.peaks.isEmpty,model.duration>0 else { return 0 }
        return min(model.peaks.count-1,max(0,Int(model.time/model.duration*Double(model.peaks.count))))
    }
    /// Loudness from 0 to 1, `offset` bins from the playhead. Square root makes quiet parts visible.
    func level(_ offset:Int)->CGFloat {
        guard !model.peaks.isEmpty else { return 0.15 }
        let index=min(model.peaks.count-1,max(0,position+offset))
        return CGFloat(sqrt(max(0,min(1,model.peaks[index]))))
    }
    var accent:Color { .nar }

    // MARK: Styles

    /// Bars that rise and fall around the middle line.
    func bars(_ context:GraphicsContext,_ size:CGSize) {
        let count=56,gap:CGFloat=4,width=min(18,(size.width*0.8-gap*CGFloat(count))/CGFloat(count))
        let total=CGFloat(count)*(width+gap),left=(size.width-total)/2,mid=size.height/2
        for i in 0..<count {
            let h=max(4,level(i-count/2)*size.height*0.38)
            let rect=CGRect(x:left+CGFloat(i)*(width+gap),y:mid-h,width:width,height:h*2)
            context.fill(Path(roundedRect:rect,cornerRadius:width/2),with:.linearGradient(Gradient(colors:[accent,.white.opacity(0.9),accent]),startPoint:CGPoint(x:0,y:rect.minY),endPoint:CGPoint(x:0,y:rect.maxY)))
        }
    }
    /// Three soft lines that swing with the loudness, like an oscilloscope.
    func scope(_ context:GraphicsContext,_ size:CGSize,phase:Double) {
        let amplitude=level(0)*size.height*0.3+6
        for layer in 0..<3 {
            var path=Path()
            let frequency=2.0+Double(layer)*1.3,speed=1.8+Double(layer)*0.7
            for x in stride(from:0,through:size.width,by:3) {
                let t=Double(x/size.width)
                let envelope=sin(t * .pi)
                let y=size.height/2+amplitude*CGFloat(envelope*sin(t*frequency*2 * .pi+phase*speed))
                if x == 0 { path.move(to:CGPoint(x:x,y:y)) } else { path.addLine(to:CGPoint(x:x,y:y)) }
            }
            context.stroke(path,with:.color(layer == 0 ? .white:accent.opacity(0.7-Double(layer)*0.2)),lineWidth:layer == 0 ? 3:2)
        }
    }
    /// Bars around a slowly turning circle.
    func ring(_ context:GraphicsContext,_ size:CGSize,phase:Double) {
        let center=CGPoint(x:size.width/2,y:size.height/2),radius=min(size.width,size.height)*0.2,count=96
        for i in 0..<count {
            let angle=Double(i)/Double(count)*2 * .pi+phase*0.15
            let length=8+level(i-count/2)*min(size.width,size.height)*0.22
            var path=Path()
            path.move(to:CGPoint(x:center.x+cos(angle)*radius,y:center.y+sin(angle)*radius))
            path.addLine(to:CGPoint(x:center.x+cos(angle)*(radius+length),y:center.y+sin(angle)*(radius+length)))
            context.stroke(path,with:.color(i%2 == 0 ? accent:.white.opacity(0.85)),style:StrokeStyle(lineWidth:3,lineCap:.round))
        }
        context.fill(Path(ellipseIn:CGRect(x:center.x-radius*0.8,y:center.y-radius*0.8,width:radius*1.6,height:radius*1.6)),with:.color(.white.opacity(0.06+Double(level(0))*0.12)))
    }
    /// The song's waveform moving past a line in the middle: what was, and what comes.
    func scrolling(_ context:GraphicsContext,_ size:CGSize) {
        let count=160,width=size.width/CGFloat(count),mid=size.height/2
        for i in 0..<count {
            let h=max(2,level(i-count/2)*size.height*0.32)
            let rect=CGRect(x:CGFloat(i)*width+1,y:mid-h,width:max(1,width-2),height:h*2)
            context.fill(Path(roundedRect:rect,cornerRadius:1),with:.color(i<count/2 ? accent:.white.opacity(0.35)))
        }
        var line=Path();line.move(to:CGPoint(x:size.width/2,y:mid-size.height*0.38));line.addLine(to:CGPoint(x:size.width/2,y:mid+size.height*0.38))
        context.stroke(line,with:.color(.white),lineWidth:2)
    }
    /// Rings that grow outward with each loud moment.
    func pulse(_ context:GraphicsContext,_ size:CGSize,phase:Double) {
        let center=CGPoint(x:size.width/2,y:size.height/2),base=min(size.width,size.height)*0.12,loud=level(0)
        for ring in 0..<6 {
            let progress=(phase*0.35+Double(ring)/6).truncatingRemainder(dividingBy:1)
            let radius=base+CGFloat(progress)*min(size.width,size.height)*0.45
            context.stroke(Path(ellipseIn:CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)),with:.color(accent.opacity((1-progress)*0.8)),lineWidth:2+loud*6)
        }
        let core=base*(0.8+loud*0.9)
        context.fill(Path(ellipseIn:CGRect(x:center.x-core,y:center.y-core,width:core*2,height:core*2)),with:.radialGradient(Gradient(colors:[.white,accent]),center:center,startRadius:0,endRadius:core))
    }
}
