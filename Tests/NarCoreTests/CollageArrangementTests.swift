import XCTest
import CoreGraphics
@testable import NarCore

final class CollageArrangementTests: XCTestCase {
    /// A picture whose left half is red and right half is blue.
    private func halves(_ width:Int,_ height:Int) throws -> CGImage {
        let ctx=try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(ImageEngine.color("#FF0000"));ctx.fill(CGRect(x:0,y:0,width:width/2,height:height))
        ctx.setFillColor(ImageEngine.color("#0000FF"));ctx.fill(CGRect(x:width/2,y:0,width:width-width/2,height:height))
        return try XCTUnwrap(ctx.makeImage())
    }
    private func pixel(_ image:CGImage,_ x:Int,_ y:Int) throws -> [UInt8] {
        var p=[UInt8](repeating:0,count:4)
        let ctx=try XCTUnwrap(CGContext(data:&p,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image,in:CGRect(x:-x,y:-(image.height-1-y),width:image.width,height:image.height))
        return Array(p.prefix(3))
    }

    func testFocusPicksTheVisiblePartOfAFilledCell() throws {
        // Wide pictures in tall cells: fill crops the sides, so the focus decides which half shows.
        let image=try halves(400,100)
        var settings=CollageOptions();settings.layout = .row;settings.width=200;settings.height=200;settings.spacing=0;settings.outerPadding=0
        XCTAssertEqual(try pixel(ImageEngine.collageImage([image,image],settings:settings),10,100),[255,0,0],"centered: left of the cell center is red")
        settings.setAdjustment(.init(focus:.init(x:0,y:0.5)),forImage:0)
        settings.setAdjustment(.init(focus:.init(x:1,y:0.5)),forImage:1)
        let moved=try ImageEngine.collageImage([image,image],settings:settings)
        XCTAssertEqual(try pixel(moved,95,100),[255,0,0],"focus 0 shows the left (red) side")
        XCTAssertEqual(try pixel(moved,105,100),[0,0,255],"focus 1 shows the right (blue) side")
    }

    func testAdjustmentFollowsTheImageWhenCellsSwap() throws {
        let image=try halves(400,100)
        var settings=CollageOptions();settings.layout = .row;settings.width=200;settings.height=200;settings.spacing=0;settings.outerPadding=0
        settings.setAdjustment(.init(focus:.init(x:1,y:0.5)),forImage:0)
        settings.imageOrder=[1,0]
        let result=try ImageEngine.collageImage([image,image],settings:settings)
        XCTAssertEqual(try pixel(result,195,100),[0,0,255],"image 0 is now in the right cell and still shows its blue side")
    }

    func testZoomAndDefaultsTrimTheList() throws {
        var settings=CollageOptions()
        settings.setAdjustment(.init(zoom:2),forImage:2)
        XCTAssertEqual(settings.imageAdjustments.count,3)
        let placed=ImageEngine.collagePlacement(imageSize:.init(width:100,height:100),cell:.init(x:0,y:0,width:50,height:50),fit:.fill,adjustment:settings.adjustment(forImage:2))
        XCTAssertEqual(placed,CGRect(x:-25,y:-25,width:100,height:100))
        settings.setAdjustment(.init(),forImage:2)
        XCTAssertTrue(settings.imageAdjustments.isEmpty)
        settings.imageAdjustments=[.init(zoom:.nan)]
        XCTAssertThrowsError(try ImageEngine.collageImage([try halves(4,4),try halves(4,4)],settings:settings))
    }

    func testNewLayoutsFillTheCanvasWithoutGaps() throws {
        var settings=CollageOptions();settings.width=300;settings.height=300;settings.spacing=0;settings.outerPadding=0
        for layout in [CollageLayout.mosaic,.featuredTop] {
            settings.layout=layout
            for count in 2...7 {
                let cells=try ImageEngine.collageCells(count:count,settings:settings).cells
                XCTAssertEqual(cells.count,count)
                XCTAssertEqual(cells.reduce(0) { $0+$1.width*$1.height },90000,"\(layout) \(count)")
            }
        }
    }

    func testSettingsSavedBeforeAdjustmentsStillDecode() throws {
        let old=##"{"layout":"grid","columns":3,"width":1000,"aspectRatio":1,"spacing":4,"outerPadding":0,"cornerRadius":0,"backgroundColor":"#000000","imageFit":"fill","imageOrder":[]}"##
        let settings=try JSONDecoder().decode(CollageOptions.self,from:Data(old.utf8))
        XCTAssertEqual(settings.columns,3);XCTAssertTrue(settings.imageAdjustments.isEmpty)
    }
}
