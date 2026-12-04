import XCTest
@testable import NarCore

final class NarplayerInstallerTests:XCTestCase {
    var work:URL!
    override func setUpWithError() throws {
        work=FileManager.default.temporaryDirectory.appendingPathComponent("narplayer-installer-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:work.appendingPathComponent("Applications"),withIntermediateDirectories:true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at:work) }

    /// A tiny app bundle, zipped the way Nar's build zips Narplayer.
    func archive(identifier:String=NarplayerInstaller.bundleID,version:String)throws->URL {
        let source=work.appendingPathComponent("source-\(UUID().uuidString)",isDirectory:true)
        let contents=source.appendingPathComponent("Narplayer.app/Contents",isDirectory:true)
        try FileManager.default.createDirectory(at:contents,withIntermediateDirectories:true)
        try (["CFBundleIdentifier":identifier,"CFBundleVersion":version] as NSDictionary).write(to:contents.appendingPathComponent("Info.plist"))
        let zip=work.appendingPathComponent("Narplayer-\(version).zip")
        let ditto=Process();ditto.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
        ditto.arguments=["-c","-k","--keepParent",source.appendingPathComponent("Narplayer.app").path,zip.path]
        try ditto.run();ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus,0)
        return zip
    }

    func testInstallsAndThenReplacesAnOlderCopy() throws {
        let folder=work.appendingPathComponent("Applications")
        let first=try NarplayerInstaller.install(archive:archive(version:"1"),into:folder)
        XCTAssertEqual(first.lastPathComponent,"Narplayer.app")
        XCTAssertEqual(NarplayerInstaller.version(of:first),1)
        let second=try NarplayerInstaller.install(archive:archive(version:"2"),into:folder)
        XCTAssertEqual(second.standardizedFileURL,first.standardizedFileURL)
        XCTAssertEqual(NarplayerInstaller.version(of:second),2,"An update replaces the installed copy.")
    }

    func testDoesNotReplaceAnotherAppWithTheSameName() throws {
        let folder=work.appendingPathComponent("Applications")
        let other=folder.appendingPathComponent("Narplayer.app/Contents",isDirectory:true)
        try FileManager.default.createDirectory(at:other,withIntermediateDirectories:true)
        try (["CFBundleIdentifier":"com.example.other","CFBundleVersion":"7"] as NSDictionary).write(to:other.appendingPathComponent("Info.plist"))
        XCTAssertThrowsError(try NarplayerInstaller.install(archive:archive(version:"1"),into:folder))
        XCTAssertEqual(NarplayerInstaller.identifier(of:folder.appendingPathComponent("Narplayer.app")),"com.example.other","The other app stays.")
    }

    func testRefusesAnArchiveThatIsNotNarplayer() throws {
        XCTAssertThrowsError(try NarplayerInstaller.install(archive:archive(identifier:"com.example.other",version:"1"),into:work.appendingPathComponent("Applications")))
    }

    func testRefusesADamagedCopy() throws {
        let zip=work.appendingPathComponent("broken.zip")
        try Data(repeating:1,count:100).write(to:zip)
        XCTAssertThrowsError(try NarplayerInstaller.install(archive:zip,into:work.appendingPathComponent("Applications")))
    }
    func testBothNarplayerIdentifiersCountAndOthersDoNot() {
        XCTAssertEqual(NarplayerInstaller.bundleID,"com.antalaga.narplayer")
        XCTAssertTrue(NarplayerInstaller.isNarplayer("com.antalaga.narplayer"))
        XCTAssertTrue(NarplayerInstaller.isNarplayer("local.narplayer.app"),"A copy from before 1.1.0 still works.")
        XCTAssertFalse(NarplayerInstaller.isNarplayer("com.example.other"))
        XCTAssertFalse(NarplayerInstaller.isNarplayer(nil))
    }
}
