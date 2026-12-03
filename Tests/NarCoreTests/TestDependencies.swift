import XCTest
@testable import NarCore

/// Tests that encode media skip when the installed ffmpeg has no such encoder.
enum TestDependencies {
    static func hasEncoder(_ name:String)->Bool {
        guard let ffmpeg=try? Dependencies.executable("ffmpeg"),
              let result=try? ProcessRunner.run(ffmpeg,["-hide_banner","-encoders"]) else { return false }
        return String(decoding:result.output,as:UTF8.self).contains(name)
    }
}
extension XCTestCase {
    func skipUnlessEncoder(_ name:String) throws {
        try XCTSkipUnless(TestDependencies.hasEncoder(name), "The ffmpeg \(name) encoder is not installed.")
    }
}
