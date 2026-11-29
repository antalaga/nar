import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import NarCore

final class ImageCompressLevelTests: XCTestCase {
    /// A noisy JPEG: flat colors would compress to the same size at every level.
    private func noisyJPEG(at url:URL) throws {
        let width=400,height=300
        let context=try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        var generator=SystemRandomNumberGenerator()
        for y in stride(from:0,to:height,by:2) { for x in stride(from:0,to:width,by:2) {
            context.setFillColor(CGColor(red:.random(in:0...1,using:&generator),green:.random(in:0...1,using:&generator),blue:.random(in:0...1,using:&generator),alpha:1))
            context.fill(CGRect(x:x,y:y,width:2,height:2))
        } }
        let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL,UTType.jpeg.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,try XCTUnwrap(context.makeImage()),[kCGImageDestinationLossyCompressionQuality:1.0] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testStrongerLevelsGiveSmallerFilesAndThePreviewMatchesTheExport() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let input=directory.appendingPathComponent("photo.jpg");try noisyJPEG(at:input)
        var sizes:[Int64]=[]
        for level in CompressionLevel.allCases {
            var options=OperationOptions();options.compressionLevel=level;options.outputDirectory=directory.appendingPathComponent(level.rawValue)
            try FileManager.default.createDirectory(at:options.outputDirectory!,withIntermediateDirectories:true)
            let output=try XCTUnwrap(ImageEngine.compress(input,options:options,token:.init()).first)
            let bytes=try XCTUnwrap(FileManager.default.attributesOfItem(atPath:output.path)[.size] as? NSNumber).int64Value
            let preview=try ImageEngine.compressionPreview(input,options:options,token:.init())
            XCTAssertEqual(preview.bytes,bytes,level.rawValue)
            XCTAssertEqual(try ImageEngine.compressedSize(input,options:options,token:.init()),bytes,level.rawValue)
            XCTAssertEqual(preview.image.width,400)
            sizes.append(bytes)
        }
        XCTAssertGreaterThan(sizes[0],sizes[1]);XCTAssertGreaterThan(sizes[1],sizes[2])
    }

    func testStoredPreferencesFromOlderBuildsMapToLevels() {
        XCTAssertEqual(CompressionLevel(stored:nil),.smaller)
        XCTAssertEqual(CompressionLevel(stored:"balanced"),.smaller)
        XCTAssertEqual(CompressionLevel(stored:"strong"),.smallest)
        XCTAssertEqual(CompressionLevel(stored:"high"),.high)
    }

    func testLosslessKeepsEveryPixel() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        // An uncompressed TIFF: LZW must make it smaller with the same pixels.
        let tiff=directory.appendingPathComponent("scan.tiff"),jpeg=directory.appendingPathComponent("photo.jpg")
        try noisyJPEG(at:jpeg)
        let image=try ImageEngine.load(jpeg)
        let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(tiff as CFURL,UTType.tiff.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,image,[kCGImagePropertyTIFFDictionary:[kCGImagePropertyTIFFCompression:1]] as CFDictionary);XCTAssertTrue(CGImageDestinationFinalize(destination))
        var options=OperationOptions();options.losslessCompression=true;options.compressionLevel = .smallest;options.imageScale=0.5
        for input in [tiff,jpeg] {
            let output=try XCTUnwrap(ImageEngine.compress(input,options:options,token:.init()).first)
            XCTAssertTrue(output.lastPathComponent.contains(" - Compressed"))
            XCTAssertTrue(try ImageEngine.samePixels(try ImageEngine.load(input),try ImageEngine.load(output)),input.lastPathComponent)
            let before=try XCTUnwrap(FileManager.default.attributesOfItem(atPath:input.path)[.size] as? NSNumber).int64Value
            let after=try XCTUnwrap(FileManager.default.attributesOfItem(atPath:output.path)[.size] as? NSNumber).int64Value
            XCTAssertLessThanOrEqual(after,before)
            if input == tiff { XCTAssertLessThan(after,before) }
        }
    }
}
