import XCTest
import PDFKit
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import NarCore

final class OriginalReplacementTests:XCTestCase {
    var folder:URL!
    var trash:URL!
    override func setUpWithError() throws {
        folder=FileManager.default.temporaryDirectory.appendingPathComponent("NarReplace-\(UUID().uuidString)")
        trash=folder.appendingPathComponent(".FakeTrash")
        try FileManager.default.createDirectory(at:trash,withIntermediateDirectories:true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at:folder) }
    /// Moves into a private folder instead of the real Trash.
    func fakeTrash(_ url:URL) throws -> URL {
        let target=trash.appendingPathComponent(UUID().uuidString+"-"+url.lastPathComponent)
        try FileManager.default.moveItem(at:url,to:target);return target
    }
    func write(_ name:String,_ text:String)throws->URL { let url=folder.appendingPathComponent(name);try Data(text.utf8).write(to:url);return url }
    func datedPhoto(_ name:String,_ date:String)throws->URL {
        let original=folder.appendingPathComponent(name)
        let context=CGContext(data:nil,width:8,height:8,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(original as CFURL,UTType.jpeg.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,context.makeImage()!,[kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeOriginal:date]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination));return original
    }

    func testEachResultIsSavedAsSoonAsItIsReadyAndStaysWhenALaterFileFails() throws {
        let first=try datedPhoto("IMG_1.jpg","2024:05:12 14:30:05")
        let bad=try write("IMG_2.jpg","not a picture")
        var options=OperationOptions();options.replaceOriginals=true
        var failed: [URL] = []
        var delivered:[[String]]=[]
        XCTAssertThrowsError(try ConversionEngine.runWithResult(.init(inputs:[first,bad],operation:.convert("png"),options:options),trash:fakeTrash,delivered:{ saved in
            XCTAssertTrue(saved.outputs.allSatisfy { FileManager.default.fileExists(atPath:$0.path) })
            delivered.append(saved.outputs.map(\.lastPathComponent))
        }, failed: { failed += $0 }))
        XCTAssertEqual(failed, [bad])
        XCTAssertEqual(delivered,[["IMG_1.png"]])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path).sorted(),[".FakeTrash","IMG_1.png","IMG_2.jpg"])
    }

    func testABadFileDoesNotStopTheOthers() throws {
        // Photos run several at once; an SVG in the batch makes it run one by one.
        for serial in [false,true] {
            var inputs=try (1...12).map { try datedPhoto("\(serial)_\($0).jpg","2024:05:12 14:30:05") }
            let bad=try write("\(serial)_bad.jpg","not a picture"),missing=folder.appendingPathComponent("\(serial)_missing.jpg")
            inputs.insert(bad,at:1);inputs.insert(missing,at:3)
            if serial { inputs.append(try write("drawing.svg","<svg xmlns='http://www.w3.org/2000/svg' width='8' height='8'><rect width='8' height='8'/></svg>")) }
            let request=ConversionRequest(inputs:inputs,operation:.convert("png"))
            XCTAssertEqual(ConversionEngine.parallelWidth(request,processors:10) == 1,serial)
            var failed:[URL]=[],done:[URL]=[]
            XCTAssertThrowsError(try ConversionEngine.runWithResult(request,delivered:{ done += $0.completedInputs },failed:{ failed += $0 }))
            XCTAssertEqual(Set(failed),[bad,missing])
            XCTAssertEqual(Set(done),Set(inputs).subtracting([bad,missing]))
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:folder.path).contains { $0.hasPrefix(".Nar-") })
        }
    }

    func testAFullDiskStopsTheBatch() {
        XCTAssertTrue(ConversionEngine.isDiskFull(NSError(domain:NSCocoaErrorDomain,code:NSFileWriteOutOfSpaceError)))
        XCTAssertTrue(ConversionEngine.isDiskFull(NarError.failed("av_interleaved_write_frame(): No space left on device")))
        XCTAssertFalse(ConversionEngine.isDiskFull(NarError.failed("Invalid data")))
    }

    func testADiskWithoutATrashKeepsBothFilesAndGoesOn() throws {
        struct NoTrash:Error {}
        let photos=try (1...3).map { try datedPhoto("IMG_\($0).jpg","2024:05:12 14:30:05") }
        var options=OperationOptions();options.replaceOriginals=true
        let result=try ConversionEngine.runWithResult(.init(inputs:photos,operation:.convert("png"),options:options),trash:{ _ in throw NoTrash() },delivered:{ _ in })
        XCTAssertEqual(Set(result.keptOriginals),Set(photos))
        XCTAssertEqual(Set(result.completedInputs),Set(photos))
        XCTAssertTrue(result.replacements.isEmpty)
        XCTAssertEqual(Set(result.outputs.map(\.lastPathComponent)),["IMG_1.png","IMG_2.png","IMG_3.png"])
        XCTAssertTrue((photos+result.outputs).allSatisfy { FileManager.default.fileExists(atPath:$0.path) })
    }

    func testSeveralPhotosAreConvertedAtOnceAndEachIsSaved() throws {
        let originals=try (1...12).map { try datedPhoto("IMG_\($0).jpg","2024:05:12 14:30:05") }
        var options=OperationOptions();options.replaceOriginals=true
        let request=ConversionRequest(inputs:originals,operation:.convert("png"),options:options)
        XCTAssertGreaterThan(ConversionEngine.parallelWidth(request,processors:10),1)
        var delivered=0
        let result=try ConversionEngine.runWithResult(request,trash:fakeTrash,delivered:{ delivered += $0.outputs.count })
        XCTAssertEqual(delivered,12)
        XCTAssertEqual(Set(result.outputs.map(\.lastPathComponent)),Set((1...12).map { "IMG_\($0).png" }))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path).count,13)
    }

    func testHowManyFilesEachKindOfJobRunsAtOnce() {
        func width(_ names:[String],_ operation:NarCore.Operation)->Int {
            ConversionEngine.parallelWidth(.init(inputs:names.map { folder.appendingPathComponent($0) },operation:operation),processors:10)
        }
        XCTAssertEqual(width(["a.jpg","b.jpg"],.convert("png")),8)
        XCTAssertEqual(width(["a.pdf","b.pdf"],.convert("jpg")),4)
        XCTAssertEqual(width(["a.docx","b.docx"],.convert("pdf")),4)
        XCTAssertEqual(width(["a.mov","b.mov"],.convert("mp4")),1)
        XCTAssertEqual(width(["a.mov","b.mov"],.convert("mp3")),8)
        XCTAssertEqual(width(["a.jpg","b.html"],.convert("pdf")),1)
    }

    func testDatedNameIsOffByDefault() throws {
        let original=try datedPhoto("IMG_0003.jpg","2024:05:12 14:30:05")
        let output=try write("IMG_0003.png","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        XCTAssertEqual(replacement.output.lastPathComponent,"IMG_0003.png")
        var options=OperationOptions();options.replaceOriginals=true
        let other=try datedPhoto("IMG_0004.jpg","2024:05:12 14:30:06")
        let result=try ConversionEngine.runWithResult(.init(inputs:[other],operation:.convert("png"),options:options),trash:fakeTrash)
        XCTAssertEqual(result.outputs.map(\.lastPathComponent),["IMG_0004.png"])
    }

    func testPDFPagesTakeTheOriginalsPlaceWithoutAFolderAndUndoRestoresIt() throws {
        let original=folder.appendingPathComponent("Report.pdf")
        let pdf=PDFDocument()
        for _ in 0..<2 { pdf.insert(PDFPage(image:NSImage(size:NSSize(width:20,height:20),flipped:false) { NSColor.white.setFill();$0.fill();return true })!,at:pdf.pageCount) }
        XCTAssertTrue(pdf.write(to:original))
        var options=OperationOptions();options.replaceOriginals=true;options.dpi=36
        let result=try ConversionEngine.runWithResult(.init(inputs:[original],operation:.convert("png"),options:options),trash:fakeTrash)
        XCTAssertEqual(result.completedInputs, [original])
        XCTAssertEqual(result.outputs.map(\.lastPathComponent),["Report - Page 001.png","Report - Page 002.png"])
        XCTAssertEqual(Set(result.outputs.map{$0.deletingLastPathComponent().standardizedFileURL.path}),[folder.standardizedFileURL.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath:original.path))
        try OriginalReplacement.undo(try XCTUnwrap(result.replacements.first),trash:fakeTrash)
        XCTAssertTrue(FileManager.default.fileExists(atPath:original.path))
        XCTAssertFalse(result.outputs.contains { FileManager.default.fileExists(atPath:$0.path) })
    }

    func testDatedNameWithoutReplacingKeepsTheOriginal() throws {
        let original=try datedPhoto("IMG_0005.jpg","2023:11:30 08:09:10")
        var options=OperationOptions();options.renamePattern="%Y-%m-%d {name}"
        let result=try ConversionEngine.runWithResult(.init(inputs:[original],operation:.convert("png"),options:options),trash:fakeTrash)
        XCTAssertEqual(result.outputs.map(\.lastPathComponent),["2023-11-30 IMG_0005.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath:original.path))
    }

    func testVideoTagsGiveTheCaptureDate() {
        let utc=TimeZone(secondsFromGMT:0)!,berlin=TimeZone(identifier:"Europe/Berlin")!
        // Apple's local date wins over the UTC creation time, and keeps its own clock time.
        XCTAssertEqual(OriginalReplacement.videoTime(fromTags:["com.apple.quicktime.creationdate":"2024-05-12T14:30:05+0300","creation_time":"2024-05-12T11:30:05.000000Z"],timeZone:utc),CaptureTime(year:2024,month:5,day:12,hour:14,minute:30,second:5))
        // The UTC creation time is shown in the given time zone (summer time in Berlin is UTC+2).
        XCTAssertEqual(OriginalReplacement.videoTime(fromTags:["creation_time":"2024-05-12T11:30:05.000000Z"],timeZone:berlin),CaptureTime(year:2024,month:5,day:12,hour:13,minute:30,second:5))
        XCTAssertNil(OriginalReplacement.videoTime(fromTags:["creation_time":"1904-01-01T00:00:00.000000Z"]),"A zero QuickTime date is no date.")
        XCTAssertNil(OriginalReplacement.videoTime(fromTags:["title":"Holiday"]))
    }

    func testNamePatternTokens() {
        let time=CaptureTime(year:2024,month:5,day:2,hour:9,minute:3,second:7)
        XCTAssertEqual(NamePattern.render(NamePattern.standard,time:time,name:"IMG_1"),"20240502_090307")
        XCTAssertEqual(NamePattern.render("%Y%m%d_%H%M%S",time:time,name:"IMG_1"),"20240502_090307")
        XCTAssertEqual(NamePattern.render("{Year}-{month} {name}",time:time,name:"IMG_1"),"2024-05 IMG_1")
        XCTAssertEqual(NamePattern.render("Trip {name}",time:nil,name:"IMG_1"),"Trip IMG_1","A pattern without date parts needs no date.")
        XCTAssertNil(NamePattern.render("{year}",time:nil,name:"IMG_1"),"No date: the file keeps its name.")
        XCTAssertNil(NamePattern.render("  ",time:time,name:"IMG_1"))
        XCTAssertEqual(NamePattern.render("{hour}:{minute}/x",time:time,name:"IMG_1"),"09-03-x","Slashes and colons cannot be in a file name.")
    }

    func testSameFormatTakesTheOriginalName() throws {
        let original=try write("photo.jpg","old"),output=try write("photo - Edited.jpg","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        XCTAssertEqual(replacement.output.lastPathComponent,"photo.jpg")
        XCTAssertEqual(try String(contentsOf:original),"new")
        XCTAssertEqual(try String(contentsOf:replacement.trashed),"old")
        XCTAssertFalse(FileManager.default.fileExists(atPath:output.path))
    }

    func testUndoBringsTheOriginalBack() throws {
        let original=try write("photo.png","old"),output=try write("photo - Framed.png","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        try OriginalReplacement.undo(replacement,trash:fakeTrash)
        XCTAssertEqual(try String(contentsOf:original),"old")
    }

    func testIdenticalResultKeepsTheOriginal() throws {
        let original=try write("small.jpg","same"),output=try write("small - Compressed.jpg","same")
        XCTAssertNil(try OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        XCTAssertTrue(FileManager.default.fileExists(atPath:original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:output.path))
    }

    func testNewFormatWithoutDateKeepsTheName() throws {
        let original=try write("scan.jpg","old"),output=try write("scan - Framed.png","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        XCTAssertEqual(replacement.output.lastPathComponent,"scan.png")
    }

    func testNewFormatWithCaptureDateUsesTheDate() throws {
        let original=folder.appendingPathComponent("IMG_0001.jpg")
        let context=CGContext(data:nil,width:4,height:4,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(original as CFURL,UTType.jpeg.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,context.makeImage()!,[kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeOriginal:"2024:05:12 14:30:05"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(OriginalReplacement.renamedStem(for:original,pattern:NamePattern.standard),"20240512_143005")
        let output=try write("IMG_0001 - Framed.png","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,renamePattern:NamePattern.standard,trash:fakeTrash))
        XCTAssertEqual(replacement.output.lastPathComponent,"20240512_143005.png")
    }

    func testConversionAlreadyNamedRightStaysPut() throws {
        let original=try write("scan.jpg","old"),output=try write("scan.png","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        XCTAssertEqual(replacement.output.lastPathComponent,"scan.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath:original.path))
    }

    func testTakenNameGetsTheNextFreeNumber() throws {
        // Another scan.png was already there, so the conversion was published as "scan 2.png".
        _=try write("scan.png","someone else")
        let original=try write("scan.jpg","old"),output=try write("scan 2.png","new")
        let replacement=try XCTUnwrap(OriginalReplacement.replace(original,with:output,trash:fakeTrash))
        XCTAssertEqual(replacement.output.lastPathComponent,"scan 2.png")
        XCTAssertEqual(try String(contentsOf:folder.appendingPathComponent("scan.png")),"someone else")
    }

    func testConvertingAPhotoReplacesItAndUsesTheCaptureDate() throws {
        let original=folder.appendingPathComponent("IMG_0002.jpg")
        let context=CGContext(data:nil,width:8,height:8,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(original as CFURL,UTType.jpeg.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,context.makeImage()!,[kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeOriginal:"2025:01:02 03:04:05"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var options=OperationOptions();options.replaceOriginals=true;options.renamePattern=NamePattern.standard
        let result=try ConversionEngine.runWithResult(.init(inputs:[original],operation:.convert("png"),options:options),trash:fakeTrash)
        XCTAssertEqual(result.outputs.map(\.lastPathComponent),["20250102_030405.png"])
        XCTAssertEqual(result.replacements.count,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:original.path))
        let leftovers=try FileManager.default.contentsOfDirectory(atPath:folder.path).filter { !$0.hasPrefix(".FakeTrash") }
        XCTAssertEqual(leftovers,["20250102_030405.png"],"No staging or parked files stay behind.")
    }

    func testSensitiveRangesFindCardsAndEmailsButNotPlainNumbers() {
        let text="Card 4111 1111 1111 1111 · mail ana@example.com · order 12"
        let found=ImageEngine.sensitiveRanges(in:text).map { String(text[$0]) }
        XCTAssertTrue(found.contains { $0.contains("4111 1111 1111 1111") },"\(found)")
        XCTAssertTrue(found.contains { $0.contains("ana@example.com") },"\(found)")
        XCTAssertFalse(found.contains("12"))
        XCTAssertTrue(ImageEngine.sensitiveRanges(in:"Ref 4111 1111 1111 1112").isEmpty,"A number that fails the Luhn check is not a card.")
    }

    func testTextFindingsDetectLinksAndEmails() {
        let kinds=Set(TextReaderEngine.detectedItems(in:"Visit https://example.com or write to hi@example.com").map(\.kind))
        XCTAssertEqual(kinds,[.link,.email])
    }
}

extension OriginalReplacementTests {
    func testUndoConflictLeavesBothFilesInPlace() throws {
        let original = try write("photo.jpg", "old")
        let converted = try write("photo.png", "converted")
        let change = try XCTUnwrap(OriginalReplacement.replace(original, with: converted, trash: fakeTrash))
        _ = try write("photo.jpg", "new")
        XCTAssertThrowsError(try OriginalReplacement.undo(change, trash: fakeTrash))
        XCTAssertEqual(try Data(contentsOf: original), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: converted), Data("converted".utf8))
        XCTAssertEqual(try Data(contentsOf: change.trashed), Data("old".utf8))
    }

    func testUndoLeavesEditedSameFormatResultAlone() throws {
        let original = try write("photo.jpg", "old")
        let converted = try write("converted.jpg", "converted")
        let change = try XCTUnwrap(OriginalReplacement.replace(original, with: converted, trash: fakeTrash))
        _ = try write("photo.jpg", "edited after saving")
        XCTAssertThrowsError(try OriginalReplacement.undo(change, trash: fakeTrash))
        XCTAssertEqual(try Data(contentsOf: original), Data("edited after saving".utf8))
    }

    func testMissingOriginalDoesNotMoveOutput() throws {
        let original = try write("a.jpg", "old")
        let output = try write("a.png", "converted")
        let change = try XCTUnwrap(OriginalReplacement.replace(original, with: output, trash: fakeTrash))
        _ = try fakeTrash(change.trashed)
        XCTAssertThrowsError(try OriginalReplacement.undo(change, trash: fakeTrash))
        XCTAssertEqual(try Data(contentsOf: output), Data("converted".utf8))
    }

    func testUndoRollsBackWhenSecondPageCannotMove() throws {
        let original = try write("a.pdf", "old")
        let first = try write("1.png", "first")
        let second = try write("2.png", "second")
        let change = Replacement(original: original, trashed: try fakeTrash(original), output: first, others: [second])
        XCTAssertThrowsError(try OriginalReplacement.undo(change) { url in
            if url == second { throw NarError.failed("Busy") }
            return try fakeTrash(url)
        })
        XCTAssertEqual(try Data(contentsOf: first), Data("first".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("second".utf8))
        try OriginalReplacement.undo(change, trash: fakeTrash)
        XCTAssertEqual(try Data(contentsOf: original), Data("old".utf8))
    }
}
