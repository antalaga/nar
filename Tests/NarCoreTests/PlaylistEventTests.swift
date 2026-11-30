import XCTest
@testable import NarCore

final class PlaylistEventTests:XCTestCase {
    func testReadsSongProgressAndSavedFiles() {
        guard case .item(let index,let total,let title)=WebDownloadEngine.playlistEvent("NAR_ITEM:3|23|Yeni Türkü - Fırtına") else { return XCTFail() }
        XCTAssertEqual(index,3);XCTAssertEqual(total,23);XCTAssertEqual(title,"Yeni Türkü - Fırtına")
        guard case .progress(let percent,let speed,let eta)=WebDownloadEngine.playlistEvent("NAR_PROGRESS: 45.3%|1.20MiB/s|00:12") else { return XCTFail() }
        XCTAssertEqual(percent,45.3,accuracy:0.01);XCTAssertEqual(speed,"1.20MiB/s");XCTAssertEqual(eta,"00:12")
        guard case .progress(_,let unknown,_)=WebDownloadEngine.playlistEvent("NAR_PROGRESS:10%|Unknown B/s|NA") else { return XCTFail() }
        XCTAssertEqual(unknown,"")
        guard case .saved(let file)=WebDownloadEngine.playlistEvent(#"NAR_FILE:"/tmp/Mix/003 - Song.mp3""#) else { return XCTFail() }
        XCTAssertEqual(file.lastPathComponent,"003 - Song.mp3")
        XCTAssertNil(WebDownloadEngine.playlistEvent("[download] Destination: x"))
    }
}
