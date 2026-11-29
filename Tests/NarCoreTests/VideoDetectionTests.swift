import XCTest
import AppKit
@testable import NarCore

final class VideoDetectionTests:XCTestCase {
    func testFindsTextAcrossAVideo() async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NarVideoDetect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let image=NSImage(size:NSSize(width:640,height:360),flipped:true) { rect in
            NSColor.white.setFill();rect.fill()
            ("Card 4111 1111 1111 1111" as NSString).draw(at:NSPoint(x:40,y:150),withAttributes:[.font:NSFont.systemFont(ofSize:36,weight:.bold),.foregroundColor:NSColor.black])
            return true
        }
        let png=folder.appendingPathComponent("frame.png")
        try NSBitmapImageRep(cgImage:image.cgImage(forProposedRect:nil,context:nil,hints:nil)!).representation(using:.png,properties:[:])!.write(to:png)
        let video=folder.appendingPathComponent("clip.mp4")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-loop","1","-i",png.path,"-t","3","-r","25","-pix_fmt","yuv420p","-c:v","libx264",video.path])
        let info=try MediaEngine.inspect(video)
        let size=CGSize(width:Double(info.video?.width ?? 0),height:Double(info.video?.height ?? 0))
        let text=try await MediaEngine.detectRedactions(video,target:.text,videoSize:size,duration:info.duration)
        XCTAssertFalse(text.isEmpty,"Text is found in the frames.")
        let sensitive=try await MediaEngine.detectRedactions(video,target:.sensitive,videoSize:size,duration:info.duration)
        XCTAssertFalse(sensitive.isEmpty,"The card number is found.")
        XCTAssertEqual(text.count,1,"One still area becomes one region for the whole clip: \(text)")
    }
}
