import XCTest
@testable import NarCore

final class UpdateVersionTests:XCTestCase {
    func testNewerTagsWin() {
        XCTAssertTrue(UpdateVersion.isNewer("0.7.20",than:"0.7.19"))
        XCTAssertTrue(UpdateVersion.isNewer("v0.7.20-51",than:"0.7.19"))
        XCTAssertTrue(UpdateVersion.isNewer("1.0",than:"0.9.9"))
        XCTAssertTrue(UpdateVersion.isNewer("0.7.19.51",than:"0.7.19"))
    }
    func testSameAndOlderTagsLose() {
        XCTAssertFalse(UpdateVersion.isNewer("0.7.19",than:"0.7.19"))
        XCTAssertFalse(UpdateVersion.isNewer("v0.7.18",than:"0.7.19"))
        XCTAssertFalse(UpdateVersion.isNewer("0.7",than:"0.7.0"))
        XCTAssertFalse(UpdateVersion.isNewer("Development",than:"0.7.19"))
        XCTAssertFalse(UpdateVersion.isNewer("",than:"0.7.19"))
    }
}
