import XCTest
@testable import NarCore

final class ScrollStepperTests: XCTestCase {
    func testMouseNotchesGiveOneStepEachAndFastBurstsCountOnce() {
        var stepper=ScrollStepper()
        XCTAssertEqual(stepper.step(deltaY:-1,precise:false,momentum:false,time:0),1)
        // An accelerated wheel sends more events for the same notch.
        XCTAssertEqual(stepper.step(deltaY:-3,precise:false,momentum:false,time:0.05),0)
        XCTAssertEqual(stepper.step(deltaY:-1,precise:false,momentum:false,time:0.3),1)
        XCTAssertEqual(stepper.step(deltaY:2,precise:false,momentum:false,time:0.6),-1)
    }

    func testTrackpadNeedsDistanceAndIgnoresMomentum() {
        var stepper=ScrollStepper()
        XCTAssertEqual(stepper.step(deltaY:-15,precise:true,momentum:false,time:0),0)
        XCTAssertEqual(stepper.step(deltaY:-15,precise:true,momentum:false,time:0.02),0)
        XCTAssertEqual(stepper.step(deltaY:-15,precise:true,momentum:false,time:0.04),1)
        XCTAssertEqual(stepper.step(deltaY:-200,precise:true,momentum:true,time:0.5),0)
        // Turning back starts a new count instead of cancelling the old one.
        XCTAssertEqual(stepper.step(deltaY:-30,precise:true,momentum:false,time:1),0)
        XCTAssertEqual(stepper.step(deltaY:25,precise:true,momentum:false,time:1.1),0)
        XCTAssertEqual(stepper.step(deltaY:20,precise:true,momentum:false,time:1.2),-1)
    }

    func testResetForgetsAPartialSwipe() {
        var stepper=ScrollStepper()
        XCTAssertEqual(stepper.step(deltaY:-35,precise:true,momentum:false,time:0),0)
        stepper.reset()
        XCTAssertEqual(stepper.step(deltaY:-10,precise:true,momentum:false,time:0.1),0)
    }
}
