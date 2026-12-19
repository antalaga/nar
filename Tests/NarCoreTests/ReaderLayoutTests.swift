import XCTest
@testable import NarCore

final class ReaderLayoutTests: XCTestCase {
    func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 0.2, _ h: CGFloat = 0.03) -> TextLine {
        TextLine(text: text, box: CGRect(x: x, y: y, width: w, height: h))
    }
    func page(_ lines: [TextLine]) -> TextPage {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return TextPage(sourceName: "page.png", page: nil, image: context.makeImage()!, lines: lines, findings: [])
    }

    func testColumnsAreReadOneAfterTheOther() {
        let columns = page([
            line("Storm Leaves Harbour Quiet", 0.05, 0.05, 0.9, 0.06),
            line("Rain fell over the old harbour all", 0.05, 0.20, 0.4), line("In the afternoon the sun came out", 0.55, 0.20, 0.4),
            line("night, and the boats had drifted", 0.05, 0.24, 0.4), line("and children ran along the pier", 0.55, 0.24, 0.4),
            line("against the wall.", 0.05, 0.28, 0.25), line("for the first time.", 0.55, 0.28, 0.25),
            line("Nobody spoke much in the morning", 0.05, 0.40, 0.4), line("The mayor said the new wall will", 0.55, 0.40, 0.4),
            line("and they carried the nets away.", 0.05, 0.44, 0.38), line("be ready next spring.", 0.55, 0.44, 0.28)
        ])
        XCTAssertEqual(columns.blocks.map(\.text), [
            "Storm Leaves Harbour Quiet",
            "Rain fell over the old harbour all night, and the boats had drifted against the wall.",
            "Nobody spoke much in the morning and they carried the nets away.",
            "In the afternoon the sun came out and children ran along the pier for the first time.",
            "The mayor said the new wall will be ready next spring."
        ])
        XCTAssertEqual(columns.blocks.first?.size, .title)
        XCTAssertEqual(columns.blocks.last?.size, .body)
    }

    func testSidePanelComesBeforeTheList() {
        let screen = page([
            line("Inbox", 0.02, 0.05, 0.08), line("Anna Berger", 0.3, 0.05, 0.15),
            line("Meeting moved to Thursday", 0.3, 0.09, 0.3), line("Drafts", 0.02, 0.12, 0.08),
            line("Hi all, the planning meeting is now on Thursday at 3 pm.", 0.3, 0.13, 0.6),
            line("Sent", 0.02, 0.19, 0.06), line("Archive", 0.02, 0.26, 0.09)
        ])
        XCTAssertEqual(screen.blocks.map(\.text), [
            "Inbox", "Drafts", "Sent", "Archive", "Anna Berger Meeting moved to Thursday",
            "Hi all, the planning meeting is now on Thursday at 3 pm."
        ])
    }

    func testFormRowsStayTogetherAndCopyLineByLine() {
        let form = page([line("Vorname:", 0.1, 0.10), line("EMIR", 0.5, 0.101), line("Familienname:", 0.1, 0.14),
                         line("OZDEL", 0.5, 0.14), line("Ende", 0.1, 0.40)])
        XCTAssertEqual(form.blocks.map(\.text), ["Vorname:\tEMIR", "Familienname:\tOZDEL", "Ende"])
        XCTAssertEqual(form.blocks.map(\.isRow), [true, true, false])
        var report = TextReadReport()
        report.pages = [form]
        XCTAssertEqual(report.layoutText, "Vorname:\tEMIR\nFamilienname:\tOZDEL\n\nEnde")
    }

    func testShortValueOnTheRightJoinsItsLabel() {
        let receipt = page([line("Total", 0.1, 0.5, 0.1), line("15.50", 0.8, 0.5, 0.08),
                            line("Thank you for your visit", 0.1, 0.6, 0.4)])
        XCTAssertEqual(receipt.blocks.map(\.text), ["Total\t15.50", "Thank you for your visit"])
        XCTAssertEqual(receipt.blocks.first?.cells, ["Total", "15.50"])
    }

    func testHeadingIsLargerAndApart() {
        let hours = page([line("Opening hours", 0.1, 0.1, 0.35, 0.05),
                          line("Monday to Friday from nine to six", 0.1, 0.18, 0.5),
                          line("Saturday from ten to two", 0.1, 0.22, 0.36)])
        XCTAssertEqual(hours.blocks.map(\.text), ["Opening hours", "Monday to Friday from nine to six Saturday from ten to two"])
        XCTAssertEqual(hours.blocks.map(\.size), [.heading, .body])
    }

    func testListItemsAndAShortLastLineEndAParagraph() {
        let list = page([line("Before you sell:", 0.1, 0.1, 0.3), line("• Sign out", 0.12, 0.14),
                         line("• Erase the disk", 0.12, 0.18, 0.3)])
        XCTAssertEqual(list.blocks.map(\.text), ["Before you sell:", "• Sign out", "• Erase the disk"])
        let prose = page([line("This is the first line of a long text", 0.1, 0.1, 0.6), line("that ends here.", 0.1, 0.14),
                          line("A new paragraph starts on this line now", 0.1, 0.18, 0.6)])
        XCTAssertEqual(prose.blocks.map(\.text), ["This is the first line of a long text that ends here.",
                                                  "A new paragraph starts on this line now"])
    }

    func testATooTallBoxDoesNotSplitItsParagraph() {
        let text = page([line("The mayor said the new wall will be ready next", 0.5, 0.5, 0.37, 0.025),
                         line("spring. Until then the boats stay in the inner basin,", 0.5, 0.521, 0.40, 0.047),
                         line("close to the fish hall and the ferry.", 0.5, 0.57, 0.27, 0.028)])
        XCTAssertEqual(text.blocks.count, 1, "\(text.blocks.map(\.text))")
        XCTAssertEqual(text.blocks.first?.size, .body)
    }

    func testEachLinePointsToTheParagraphThatShowsIt() {
        let twice = page([line("universität", 0.6, 0.2), line("universität", 0.1, 0.7)])
        let reading = twice.reading
        XCTAssertEqual(reading.paragraphs.count, 1)
        XCTAssertEqual(Set(twice.lines.compactMap { reading.paragraphOfLine[$0.id] }), [reading.paragraphs[0].id])
    }

    func testTextInsideASquareCodeIsDropped() {
        let qr = TextFinding(kind: .code, value: "https://example.com", detail: "QR", box: CGRect(x: 0.5, y: 0.1, width: 0.4, height: 0.4))
        let bars = TextFinding(kind: .code, value: "123", detail: "EAN-13", box: CGRect(x: 0.1, y: 0.7, width: 0.3, height: 0.2))
        let lines = [line("M@#l", 0.6, 0.2, 0.1), line("Scan me", 0.1, 0.2), line("4006381333931", 0.12, 0.8)]
        XCTAssertEqual(TextReaderEngine.outsideCodes(lines, [qr, bars]).map(\.text), ["Scan me", "4006381333931"])
    }
}
