import Foundation
import AVFoundation
import CoreGraphics

/// How strong a redaction is, from 0 (lightest) to 100 (harshest). Nil keeps Nar's former fixed strength.
public enum RedactionStrength {
    public static func clamp(_ value:Double)->Double { max(0,min(100,value.isFinite ? value:100))/100 }
    /// Solid: 0 lets 80% of the picture show through; 100 hides it fully.
    public static func opacity(_ strength:Double?)->Double { strength.map { 0.2+0.8*clamp($0) } ?? 1 }
    /// Blur radius in pixels for an area whose short side is `side` pixels.
    public static func blurRadius(_ strength:Double?,side:Double,fallback:Double)->Double {
        strength.map { max(1,side*(0.01+0.24*clamp($0))) } ?? fallback
    }
    /// Size of one pixelate block, in pixels.
    public static func blockSize(_ strength:Double?,side:Double,fallback:Double)->Double {
        strength.map { max(2,side*(0.03+0.30*clamp($0))) } ?? fallback
    }
}

extension MediaEngine {
    /// Looks for faces, text, private details or codes in frames across the video and returns
    /// areas with the time each one is on screen. Areas are in video pixels.
    public static func detectRedactions(_ input:URL,target:ImageEngine.RedactionTarget,videoSize:CGSize,duration:Double,
                                        token:CancellationToken = .init(),progress:@escaping(Double)->Void={_ in}) async throws -> [VideoRedaction] {
        guard duration.isFinite,duration>0,videoSize.width>0,videoSize.height>0 else { throw NarError.invalidInput("This video has no frames to read.") }
        let generator=AVAssetImageGenerator(asset:AVURLAsset(url:input))
        // The editor and ffmpeg both use the picture as it is shown, so read frames turned the same way.
        generator.appliesPreferredTrackTransform=true
        // Nearby frames are fine and much faster to read than exact ones, which decode from the last key frame.
        generator.maximumSize=CGSize(width:1920,height:1920)
        // About two frames a second for faces, one for text, and never more than 240 frames.
        let step=max(target == .faces ? 0.5:1.0,duration/240)
        let times=Array(stride(from:0.0,to:duration,by:step))
        generator.requestedTimeToleranceBefore=CMTime(seconds:step/2,preferredTimescale:600)
        generator.requestedTimeToleranceAfter=CMTime(seconds:step/2,preferredTimescale:600)
        struct Track { var rect:EditRect;var start:Double;var end:Double;var last:Int }
        var tracks:[Track]=[],finished:[Track]=[]
        for (index,time) in times.enumerated() {
            try token.check()
            guard let frame=try? generator.copyCGImage(at:CMTime(seconds:time,preferredTimescale:600),actualTime:nil) else { continue }
            let sx=videoSize.width/Double(frame.width),sy=videoSize.height/Double(frame.height)
            let found=try ImageEngine.redactionRegions(frame,target:target,padding:target == .faces ? 0.18:0.04).map { region in
                EditRect(x:region.rect.x*sx,y:region.rect.y*sy,width:region.rect.width*sx,height:region.rect.height*sy)
            }
            var used=Set<Int>()
            for rect in found {
                // Join a track that saw the same thing one frame ago, if the union stays close to the new area.
                if let match=tracks.indices.first(where:{ !used.contains($0) && tracks[$0].last == index-1 && overlap(tracks[$0].rect,rect)>0.2 }),
                   area(union(tracks[match].rect,rect))<=area(rect)*1.8 {
                    tracks[match].rect=union(tracks[match].rect,rect);tracks[match].end=min(duration,time+step);tracks[match].last=index;used.insert(match)
                } else {
                    tracks.append(Track(rect:rect,start:max(0,time-step/2),end:min(duration,time+step),last:index));used.insert(tracks.count-1)
                }
            }
            finished += tracks.filter { $0.last<index }
            tracks.removeAll { $0.last<index }
            progress(Double(index+1)/Double(times.count))
        }
        let bounds=CGRect(origin:.zero,size:videoSize)
        return (finished+tracks).sorted { $0.start<$1.start }.compactMap { track in
            let r=CGRect(x:track.rect.x,y:track.rect.y,width:track.rect.width,height:track.rect.height).intersection(bounds).integral
            guard r.width>=2,r.height>=2 else { return nil }
            return VideoRedaction(rect:EditRect(x:r.minX,y:r.minY,width:r.width,height:r.height),start:track.start,end:track.end)
        }
    }
    static func area(_ r:EditRect)->Double { r.width*r.height }
    static func union(_ a:EditRect,_ b:EditRect)->EditRect {
        let x=min(a.x,b.x),y=min(a.y,b.y)
        return EditRect(x:x,y:y,width:max(a.x+a.width,b.x+b.width)-x,height:max(a.y+a.height,b.y+b.height)-y)
    }
    static func overlap(_ a:EditRect,_ b:EditRect)->Double {
        let w=min(a.x+a.width,b.x+b.width)-max(a.x,b.x),h=min(a.y+a.height,b.y+b.height)-max(a.y,b.y)
        guard w>0,h>0 else { return 0 }
        return w*h/min(area(a),area(b))
    }
}
