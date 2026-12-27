import XCTest
@testable import NarCore

final class DragSessionTests: XCTestCase {
    func testASelectedFileCanBeDraggedAgainWhenFinderPublishesFirst() {
        var session = DragPasteboardSession()
        session.began(changeCount: 5)
        XCTAssertFalse(session.isFresh(changeCount: 5))
        XCTAssertTrue(session.isFresh(changeCount: 6))
        session.ended(changeCount: 6)
        // The second drag is on the pasteboard before the click arrives.
        session.began(changeCount: 7)
        XCTAssertTrue(session.isFresh(changeCount: 7))
        session.ended(changeCount: 7)
        // A plain click later is not a drag.
        session.began(changeCount: 7)
        XCTAssertFalse(session.isFresh(changeCount: 7))
    }

    func testTheWheelOpensAgainInTheSameDrag() {
        var request = WheelRequest()
        XCTAssertFalse(request.opens(keyHeld: false, pointerOnWheel: false))
        XCTAssertTrue(request.opens(keyHeld: true, pointerOnWheel: false))
        // Held or released, ⌘ changes nothing while the pointer is on the wheel.
        XCTAssertFalse(request.opens(keyHeld: true, pointerOnWheel: true))
        XCTAssertFalse(request.opens(keyHeld: false, pointerOnWheel: true))
        XCTAssertFalse(request.opens(keyHeld: true, pointerOnWheel: true))
        // Closed or left behind: only a new press or a scroll opens it.
        XCTAssertFalse(request.opens(keyHeld: true, pointerOnWheel: false))
        XCTAssertFalse(request.opens(keyHeld: false, pointerOnWheel: false))
        XCTAssertTrue(request.opens(keyHeld: true, pointerOnWheel: false))
        request.scrolled()
        XCTAssertTrue(request.opens(keyHeld: true, pointerOnWheel: false))
    }
}
