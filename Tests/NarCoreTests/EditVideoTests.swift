import XCTest
import AVFoundation
import AppKit
@testable import NarCore

final class EditVideoTests:XCTestCase {
    var folder:URL!
    var video:URL!
    override func setUpWithError() throws {
        folder=FileManager.default.temporaryDirectory.appendingPathComponent("NarEditVideo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        video=folder.appendingPathComponent("clip.mp4")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-f","lavfi","-i","testsrc2=size=640x360:rate=25:duration=4","-f","lavfi","-i","sine=frequency=440:duration=4","-c:v","libx264","-pix_fmt","yuv420p","-c:a","aac","-shortest",video.path])
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at:folder) }
    func testAutoLookBrightensADarkBlueVideo() throws {
        let dark=folder.appendingPathComponent("dark.mp4")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-f","lavfi","-i","color=c=0x1a2240:size=320x180:rate=25:duration=2","-pix_fmt","yuv420p",dark.path])
        let look=ImageEngine.autoVideoLook(dark,duration:2)
        XCTAssertGreaterThan(look.exposure,0)
        XCTAssertNotEqual(look.warmth,0)
    }

    /// Spread of the gray levels in an area: low when the area is pixelated, blurred or covered.
    func detail(_ image:CGImage,_ rect:CGRect)->Double {
        let crop=image.cropping(to:rect)!
        let w=crop.width,h=crop.height
        var pixels=[UInt8](repeating:0,count:w*h)
        let context=CGContext(data:&pixels,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
        context.draw(crop,in:CGRect(x:0,y:0,width:w,height:h))
        var changes=0.0
        for y in 0..<h { for x in 1..<w { changes += abs(Double(pixels[y*w+x])-Double(pixels[y*w+x-1])) } }
        return changes/Double(w*h)
    }

    /// Mean gray difference between two frames in an area.
    func difference(_ a:CGImage,_ b:CGImage,_ rect:CGRect)->Double {
        func gray(_ image:CGImage)->[UInt8] {
            let crop=image.cropping(to:rect)!;var pixels=[UInt8](repeating:0,count:crop.width*crop.height)
            CGContext(data:&pixels,width:crop.width,height:crop.height,bitsPerComponent:8,bytesPerRow:crop.width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!.draw(crop,in:CGRect(x:0,y:0,width:crop.width,height:crop.height))
            return pixels
        }
        let x=gray(a),y=gray(b)
        return zip(x,y).reduce(0.0) { $0+abs(Double($1.0)-Double($1.1)) }/Double(max(1,x.count))
    }
    func testLivePreviewPixelatesTheArea() async throws {
        let asset=AVURLAsset(url:video)
        let area=VideoRedaction(rect:EditRect(x:200,y:100,width:200,height:150),start:0,end:4)
        let settings=VideoPreviewSettings(redactions:[area],mode:"pixelate",strength:70,color:"#000000",texts:[],videoSize:CGSize(width:640,height:360))
        let composition=try await VideoPreviewComposer.composition(for:asset,settings:settings)
        let plain=AVAssetImageGenerator(asset:asset),edited=AVAssetImageGenerator(asset:asset)
        edited.videoComposition=composition
        for generator in [plain,edited] { generator.requestedTimeToleranceBefore = .zero;generator.requestedTimeToleranceAfter = .zero }
        let time=CMTime(seconds:1,preferredTimescale:600)
        let before=try await plain.image(at:time).image,after=try await edited.image(at:time).image
        try NSBitmapImageRep(cgImage:after).representation(using:.png,properties:[:])?.write(to:FileManager.default.temporaryDirectory.appendingPathComponent("nar-live-preview.png"))
        XCTAssertGreaterThan(difference(before,after,CGRect(x:210,y:110,width:180,height:130)),8,"The area changes in the preview.")
        XCTAssertLessThan(difference(before,after,CGRect(x:120,y:280,width:150,height:60)),2,"The rest of the picture stays the same.")
    }

    func testEditVideoAppliesEveryPart() throws {
        var options=OperationOptions();options.outputDirectory=folder
        options.start=0.5;options.end=3.5;options.speed=2;options.crop=EditRect(x:0,y:0,width:320,height:360);options.rotation=90
        options.redactionMode="blur";options.videoRedactions=[VideoRedaction(rect:EditRect(x:10,y:10,width:100,height:100),start:0,end:4)]
        var text=VideoText(text:"Hello",start:0,end:4);text.size=0.08;options.videoTexts=[text];options.removeAudio=true
        let out=try XCTUnwrap(MediaEngine.tool(.editVideo,inputs:[video],options:options,token:.init()).first)
        let info=try MediaEngine.inspect(out)
        XCTAssertEqual(info.video?.width,360);XCTAssertEqual(info.video?.height,320,"Cropped to 320 × 360, then turned.")
        XCTAssertEqual(info.duration,1.5,accuracy:0.15,"Three seconds kept at twice the speed.")
        XCTAssertFalse(info.hasAudio,"The sound is removed.")
    }

    func testLookMarksAndVolumeExport() throws {
        var options=OperationOptions();options.outputDirectory=folder
        var look=VideoLook();look.exposure=0.5;look.saturation=1.4;look.warmth=0.4;look.sharpen=0.5;look.vignette=0.5;options.videoLook=look
        var arrow=ImageAnnotation(kind:.arrow,rect:EditRect(x:100,y:100,width:200,height:100));arrow.points=[ImagePoint(x:100,y:100),ImagePoint(x:300,y:200)];arrow.color="#FF0000";arrow.strokeWidth=8
        options.videoMarks=[VideoMark(mark:arrow,start:0,end:4)]
        options.volume=1.5
        let out=try XCTUnwrap(MediaEngine.tool(.editVideo,inputs:[video],options:options,token:.init()).first)
        let info=try MediaEngine.inspect(out)
        XCTAssertEqual(info.video?.width,640);XCTAssertTrue(info.hasAudio)
        let mark=try XCTUnwrap(VideoMarkRenderer.image(options.videoMarks[0],videoSize:CGSize(width:640,height:360)))
        XCTAssertEqual(mark.width,640,"A mark is drawn on a clear picture the size of the video.")
    }

    func testLivePreviewDrawsAMark() async throws {
        let asset=AVURLAsset(url:video)
        var box=ImageAnnotation(kind:.rectangle,rect:EditRect(x:300,y:150,width:120,height:80));box.color="#00FF00";box.strokeWidth=10
        let settings=VideoPreviewSettings(redactions:[],mode:"solid",strength:nil,color:"#000000",texts:[],videoSize:CGSize(width:640,height:360),marks:[VideoMark(mark:box,start:0,end:4)])
        let edited=AVAssetImageGenerator(asset:asset),plain=AVAssetImageGenerator(asset:asset)
        edited.videoComposition=try await VideoPreviewComposer.composition(for:asset,settings:settings)
        for generator in [plain,edited] { generator.requestedTimeToleranceBefore = .zero;generator.requestedTimeToleranceAfter = .zero }
        let time=CMTime(seconds:1,preferredTimescale:600)
        let before=try await plain.image(at:time).image,after=try await edited.image(at:time).image
        XCTAssertGreaterThan(difference(before,after,CGRect(x:296,y:146,width:128,height:10)),10,"The box edge shows in the preview.")
    }
}
