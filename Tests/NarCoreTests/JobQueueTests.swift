import XCTest

@testable import NarCore

final class JobQueueTests: XCTestCase {
    let a = URL(fileURLWithPath: "/a.pdf")
    let b = URL(fileURLWithPath: "/b.pdf")
    let c = URL(fileURLWithPath: "/c.pdf")

    func testNewArrivalsCannotPassPausedWork() {
        var queue = JobQueue()
        queue.enqueue(.init(inputs: [a], operation: .convert("png")))
        XCTAssertNil(queue.takeNext(busy: true, paused: false))
        queue.enqueue(.init(inputs: [b], operation: .convert("png")))
        XCTAssertNil(queue.takeNext(busy: false, paused: true))
        queue.enqueue(.init(inputs: [c], operation: .convert("jpg")))
        for file in [a, b, c] {
            XCTAssertEqual(queue.takeNext(busy: false, paused: false)?.request.inputs, [file])
        }
        XCTAssertTrue(queue.waiting.isEmpty)
    }

    func testReorderRemoveAndStopAll() {
        var queue = JobQueue()
        for file in [a, b, c] { queue.enqueue(.init(inputs: [file], operation: .convert("jpg"))) }
        let ids = queue.waiting.map(\.id)
        queue.move(ids[0], by: -1)
        queue.move(ids[2], by: -1)
        queue.remove(ids[0])
        XCTAssertEqual(queue.waiting.map(\.id), [ids[2], ids[1]])
        queue.clear()
        XCTAssertNil(queue.takeNext(busy: false, paused: false))
    }

    func testRetryOnlyUnfinishedInputsInOriginalOrder() {
        var options = OperationOptions()
        options.replaceOriginals = true
        let job = ConversionJob(.init(inputs: [a, b, c], operation: .convert("jpg"), options: options))
        var result = ConversionResult(outputs: [a, b, c])
        result.completedInputs = [b]
        XCTAssertEqual(job.remaining(after: result)?.inputs, [a, c])
        XCTAssertEqual(job.remaining(after: result)?.options.replaceOriginals, true)
        result.completedInputs += [c, a]
        XCTAssertNil(job.remaining(after: result))
    }

    func testMemoryBudgetLimitsLargeImageBatches() {
        let memory: UInt64 = 8 * 1024 * 1024 * 1024
        XCTAssertEqual(ConversionEngine.imageWidth(pixels: 100_000_000, memory: memory, limit: 8), 1)
        XCTAssertEqual(ConversionEngine.imageWidth(pixels: 1_000_000, memory: memory, limit: 8), 8)
        XCTAssertEqual(ConversionEngine.imageWidth(pixels: 1_000_000, memory: memory, limit: 2), 2)
    }
}
