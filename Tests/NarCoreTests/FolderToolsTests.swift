import XCTest
@testable import NarCore

final class FolderToolsTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NarFolder-\(UUID().uuidString)")
        let photos = root.appendingPathComponent("Trip/Photos"), notes = root.appendingPathComponent("Trip/Notes")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try Data(count: 3000).write(to: photos.appendingPathComponent("a.jpg"))
        try Data(count: 1000).write(to: photos.appendingPathComponent("b.png"))
        try Data("hello".utf8).write(to: notes.appendingPathComponent("plan.txt"))
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testAPackageCountsAsOneFileWithTheSizeOfItsContents() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("NarPackage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:root) }
        let package=root.appendingPathComponent("Notes.rtfd")
        try FileManager.default.createDirectory(at:package,withIntermediateDirectories:true)
        try Data(repeating:1,count:500).write(to:package.appendingPathComponent("TXT.rtf"))
        for url in [package,root] {
            let info=try FolderInfo.scan([url])
            XCTAssertEqual(info.files,1);XCTAssertEqual(info.bytes,500)
        }
    }

    func testInfoCountsFilesFoldersSizeAndKinds() throws {
        let info = try FolderInfo.scan([root.appendingPathComponent("Trip")])
        XCTAssertEqual(info.files, 3)
        XCTAssertEqual(info.folders, 2)
        XCTAssertEqual(info.bytes, 4005)
        XCTAssertEqual(info.kinds.first?.name, "Images")
        XCTAssertEqual(info.kinds.first?.files, 2)
        XCTAssertEqual(info.largest.first?.name, "a.jpg")
    }

    func testCompressMakesAZipNextToTheFolderWithItsName() throws {
        let trip = root.appendingPathComponent("Trip")
        let zip = try FolderArchive.compress([trip])
        XCTAssertEqual(zip.lastPathComponent, "Trip.zip")
        XCTAssertEqual(zip.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trip.path), "The folder stays.")
        let out = root.appendingPathComponent("Out")
        try ArchiveCodec.extract(zip, into: out, token: .init())
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Trip/Notes/plan.txt")), Data("hello".utf8))
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Trip/Photos/a.jpg")).count, 3000)
    }
}
