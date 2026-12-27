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

    func testAFolderConvertsToEachArchiveAndStays() throws {
        let trip = root.appendingPathComponent("Trip")
        try Data("x".utf8).write(to: trip.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(FeatureCatalog.formats(for: [trip]), ["zip", "tar", "gz"])
        for (format, name) in [("zip", "Trip.zip"), ("tar", "Trip.tar"), ("gz", "Trip.tar.gz"), ("gz", "Trip 2.tar.gz")] {
            var options = OperationOptions(); options.replaceOriginals = true; options.renamePattern = "{date}"
            let result = try ConversionEngine.runWithResult(.init(inputs: [trip], operation: .convert(format), options: options), delivered: { _ in })
            XCTAssertEqual(result.outputs.map(\.lastPathComponent), [name])
            XCTAssertTrue(FileManager.default.fileExists(atPath: trip.path), "The folder stays.")
            let out = root.appendingPathComponent("Out-\(name)")
            try ArchiveCodec.extract(result.outputs[0], into: out, token: .init())
            XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Trip/Notes/plan.txt")), Data("hello".utf8), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("Trip/.DS_Store").path))
        }
    }

    func testFoldersAndFilesGoIntoOneArchiveAndSameNamesDoNotMix() throws {
        let trip = root.appendingPathComponent("Trip"), other = root.appendingPathComponent("Other/Trip"), file = root.appendingPathComponent("note.txt")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: other.appendingPathComponent("plan.txt")); try Data("note".utf8).write(to: file)
        final class Steps: @unchecked Sendable { var values: [Double] = [] }
        let steps = Steps()
        let result = try ConversionEngine.runWithResult(.init(inputs: [trip, other, file], operation: .convert("zip")), delivered: { _ in }) { value, _ in steps.values.append(value) }
        XCTAssertEqual(result.outputs.map(\.lastPathComponent), ["Archive.zip"])
        XCTAssertEqual(result.completedInputs.count, 3)
        XCTAssertTrue(steps.values.contains { $0 > 0.1 && $0 < 0.98 })
        let out = root.appendingPathComponent("Out")
        try ArchiveCodec.extract(result.outputs[0], into: out, token: .init())
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Trip/Notes/plan.txt")), Data("hello".utf8))
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Trip 2/plan.txt")), Data("other".utf8))
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("note.txt")), Data("note".utf8))
        XCTAssertThrowsError(try ConversionEngine.run(.init(inputs: [trip], operation: .convert("pdf"))))
    }
}
