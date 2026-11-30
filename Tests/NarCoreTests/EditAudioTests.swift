import XCTest
@testable import NarCore

final class EditAudioTests:XCTestCase {
    func testEditAudioAppliesEveryPart() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NarEditAudio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let input=folder.appendingPathComponent("talk.m4a")
        try ProcessRunner.run(Dependencies.executable("ffmpeg"),["-loglevel","error","-f","lavfi","-i","sine=frequency=440:duration=6","-ac","2",input.path])
        var options=OperationOptions();options.outputDirectory=folder
        options.start=1;options.end=5;options.fadeIn=0.5;options.speed=2;options.outputChannels=1;options.normalizeLoudness=true;options.volume=1.5
        options.audioMode="mute";options.audioRedactions=[TimeRange(start:2,end:3)]
        let out=try XCTUnwrap(MediaEngine.tool(.editAudio,inputs:[input],options:options,token:.init()).first)
        let info=try MediaEngine.inspect(out)
        XCTAssertEqual(info.duration,2,accuracy:0.15,"Four seconds kept at twice the speed.")
        XCTAssertEqual(info.audio?.channels,1,"Saved as mono.")
        XCTAssertEqual(out.pathExtension,"m4a","The format stays the same.")
    }
}
