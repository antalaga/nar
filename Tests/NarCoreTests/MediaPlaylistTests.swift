import XCTest
@testable import NarCore

final class MediaPlaylistTests:XCTestCase {
    private var root:URL!
    override func setUpWithError() throws {
        root=FileManager.default.temporaryDirectory.appendingPathComponent("nar-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at:root) }
    private func file(_ path:String) throws -> URL {
        let url=root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data("x".utf8).write(to:url);return url
    }
    func testFolderWithoutMediaCannotOpen() throws {
        _=try file("Docs/report.pdf");_=try file("Docs/notes/list.txt")
        XCTAssertFalse(MediaPlaylist.containsMedia([root.appendingPathComponent("Docs")]))
    }
    func testFolderWithMediaInASubfolderCanOpen() throws {
        _=try file("Music/readme.txt");_=try file("Music/Album/song.mp3")
        XCTAssertTrue(MediaPlaylist.containsMedia([root.appendingPathComponent("Music")]))
    }
    func testHiddenMediaDoesNotCount() throws {
        _=try file("Mixed/.hidden.mp4");_=try file("Mixed/a.txt")
        XCTAssertFalse(MediaPlaylist.containsMedia([root.appendingPathComponent("Mixed")]))
    }
    func testSingleFilesFollowTheirKind() throws {
        XCTAssertTrue(MediaPlaylist.containsMedia([try file("photo.jpg")]))
        XCTAssertFalse(MediaPlaylist.containsMedia([try file("letter.docx")]))
    }
}
