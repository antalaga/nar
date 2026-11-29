import XCTest
@testable import NarCore

final class PhotoEditPipelineTests:XCTestCase {
    func image(_ width:Int,_ height:Int)->CGImage {
        let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1));context.fill(CGRect(x:0,y:0,width:width,height:height))
        return context.makeImage()!
    }
    func pixel(_ image:CGImage,_ x:Int,_ y:Int)->(UInt8,UInt8,UInt8) {
        let context=CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        let data=context.data!.assumingMemoryBound(to:UInt8.self),i=(y*image.width+x)*4
        return (data[i],data[i+1],data[i+2])
    }

    func testRotationThenCropUsesTheRotatedPixels() throws {
        var options=OperationOptions();options.rotation=90
        options.crop=EditRect(x:0,y:0,width:40,height:100)
        let result=try ImageEngine.photo(image(100,60),options:options)
        // 100 × 60 turns to 60 × 100; the crop keeps 40 × 100.
        XCTAssertEqual(result.width,40);XCTAssertEqual(result.height,100)
    }

    func testRedactionAndMarkComeBeforeTheCrop() throws {
        var options=OperationOptions()
        options.redactions=[EditRect(x:50,y:0,width:50,height:50)];options.redactionMode="black";options.backgroundColor="#000000"
        options.crop=EditRect(x:50,y:0,width:50,height:50)
        let result=try ImageEngine.photo(image(100,100),options:options)
        XCTAssertEqual(result.width,50)
        let (r,g,b)=pixel(result,25,25)
        XCTAssertLessThan(Int(r)+Int(g)+Int(b),30,"The hidden area stays hidden after the crop.")
    }

    func testPreviewStagesLeaveOutCropAndResize() throws {
        var options=OperationOptions();options.crop=EditRect(x:0,y:0,width:10,height:10);options.width=5;options.height=5
        let preview=try ImageEngine.photo(image(80,40),options:options,stages:[.redact,.annotate])
        XCTAssertEqual(preview.width,80)
        let saved=try ImageEngine.photo(image(80,40),options:options)
        XCTAssertEqual(saved.width,5)
    }

    func testEditPhotoSavesTheCrop() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NarPhoto-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let input=folder.appendingPathComponent("photo.png")
        let destination=CGImageDestinationCreateWithURL(input as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(destination,image(64,32),nil);XCTAssertTrue(CGImageDestinationFinalize(destination))
        var options=OperationOptions();options.crop=EditRect(x:8,y:8,width:16,height:16)
        let outputs=try ImageEngine.tool(.editImage,inputs:[input],options:options,token:.init())
        let saved=try ImageEngine.load(try XCTUnwrap(outputs.first))
        XCTAssertEqual(saved.width,16);XCTAssertEqual(saved.height,16)
    }

    func testSolidStrengthLetsSomeOfThePhotoShow() throws {
        var options=OperationOptions()
        options.redactions=[EditRect(x:0,y:0,width:20,height:20)];options.redactionMode="black";options.backgroundColor="#000000"
        options.redactionStrength=0
        let light=try ImageEngine.photo(image(20,20),options:options)
        XCTAssertGreaterThan(Int(pixel(light,10,10).0),150,"At 0 most of the white photo shows through.")
        options.redactionStrength=100
        let full=try ImageEngine.photo(image(20,20),options:options)
        XCTAssertLessThan(Int(pixel(full,10,10).0),5)
    }

    func testUpscaleKeepsTheShapeAndSize() throws {
        let enlarged=try ImageEngine.resized(image(120,80),width:480,height:320)
        XCTAssertEqual(enlarged.width,480);XCTAssertEqual(enlarged.height,320)
        var options=OperationOptions();options.width=240;options.height=160
        let saved=try ImageEngine.photo(image(120,80),options:options)
        XCTAssertEqual(saved.width,240)
    }
}
