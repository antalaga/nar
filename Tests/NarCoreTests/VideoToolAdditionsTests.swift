import XCTest
@testable import NarCore

final class VideoToolAdditionsTests:XCTestCase {
    var folder:URL!
    var video:URL!
    override func setUpWithError() throws {
        folder=FileManager.default.temporaryDirectory.appendingPathComponent("NarVideoAdd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        video=folder.appendingPathComponent("clip.mp4")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-f","lavfi","-i","color=c=white:size=320x180:rate=25:duration=4","-f","lavfi","-i","sine=frequency=440:duration=4","-c:v","libx264","-pix_fmt","yuv420p","-c:a","aac","-shortest",video.path])
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at:folder) }
    func brightness(_ url:URL,at time:Double) throws -> Int {
        let raw=folder.appendingPathComponent(UUID().uuidString+".gray")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-ss",String(time),"-i",url.path,"-frames:v","1","-vf","scale=1:1","-f","rawvideo","-pix_fmt","gray",raw.path])
        return Int(try Data(contentsOf:raw).first ?? 0)
    }

    func testTrimFadesFromBlack() throws {
        var options=OperationOptions();options.outputDirectory=folder;options.start=1;options.end=3;options.fadeIn=1
        let out=try XCTUnwrap(MediaEngine.tool(.trimVideo,inputs:[video],options:options,token:.init()).first)
        XCTAssertLessThan(try brightness(out,at:0),40,"The first frame is dark.")
        XCTAssertGreaterThan(try brightness(out,at:1.5),200,"After the fade the picture is white.")
    }

    func testCropTurnsTheVideo() throws {
        var options=OperationOptions();options.outputDirectory=folder;options.crop=EditRect(x:0,y:0,width:320,height:180);options.rotation=90
        let out=try XCTUnwrap(MediaEngine.tool(.cropVideo,inputs:[video],options:options,token:.init()).first)
        let info=try MediaEngine.inspect(out)
        XCTAssertEqual(info.video?.width,180);XCTAssertEqual(info.video?.height,320)
    }

    func testFramesCanBeJPEG() throws {
        var options=OperationOptions();options.outputDirectory=folder;options.snapshotTimes=[1];options.snapshotFormat="jpg"
        let out=try XCTUnwrap(MediaEngine.tool(.videoSnapshots,inputs:[video],options:options,token:.init()).first)
        XCTAssertEqual(out.pathExtension,"jpg")
    }
}
