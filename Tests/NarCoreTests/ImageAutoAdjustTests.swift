import XCTest
import CoreImage
@testable import NarCore

final class ImageAutoAdjustTests: XCTestCase {
    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: r, green: g, blue: b, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        return context.makeImage()!
    }
    private func cast(of image: CIImage) -> Double {
        var pixel = [UInt8](repeating: 0, count: 4)
        let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        CIContext().render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let r = Double(pixel[0]), g = Double(pixel[1]), b = Double(pixel[2])
        return abs(r - b) + abs(g - (r + b) / 2)
    }

    func testAutoReducesABlueCast() {
        let blue = solid(0.35, 0.45, 0.7)
        let auto = ImageEngine.autoAdjustments(blue)
        XCTAssertNotEqual(auto.temperature, 0)
        let source = CIImage(cgImage: blue)
        let fixed = source.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6500 - auto.temperature * 3000, y: -auto.tint * 100)]).cropped(to: source.extent)
        XCTAssertLessThan(cast(of: fixed), cast(of: source) * 0.8)
    }

    func testAutoLeavesANeutralPhotoColorAlone() {
        let auto = ImageEngine.autoAdjustments(solid(0.5, 0.5, 0.5))
        XCTAssertEqual(auto.temperature, 0)
        XCTAssertEqual(auto.tint, 0)
    }
}
