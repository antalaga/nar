import XCTest
@testable import NarCore

/// Runs only when NAR_TEST_PLAYLIST_URL points to a local page with several videos.
final class PlaylistDownloadLocalTests:XCTestCase {
    func testSavesEachItemAsItGoes() async throws {
        guard let address=ProcessInfo.processInfo.environment["NAR_TEST_PLAYLIST_URL"],let url=URL(string:address),
              let out=ProcessInfo.processInfo.environment["NAR_TEST_PLAYLIST_OUT"] else { throw XCTSkip("No local playlist") }
        let events=Events()
        let files=try await WebDownloadEngine.downloadPlaylist(url,mode:.audioMP3,maximumHeight:nil,destination:URL(fileURLWithPath:out),limit:2) { events.add($0) }
        XCTAssertEqual(files.count,2,"\(events.lines)")
        XCTAssertTrue(events.lines.contains { $0.hasPrefix("item 1/") },"\(events.lines)")
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath:$0.path) && $0.pathExtension == "mp3" })
    }
    final class Events:@unchecked Sendable {
        private let lock=NSLock();private var list:[String]=[]
        func add(_ event:PlaylistEvent) {
            lock.lock();defer { lock.unlock() }
            switch event { case .item(let i,let t,_): list.append("item \(i)/\(t)");case .progress: break;case .saved(let u): list.append("saved \(u.lastPathComponent)") }
        }
        var lines:[String] { lock.lock();defer { lock.unlock() };return list }
    }
}
