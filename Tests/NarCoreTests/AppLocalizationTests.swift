import XCTest
@testable import NarCore

final class AppLocalizationTests:XCTestCase {
    func testNarIsEnglishOnly() {
        XCTAssertEqual(AppLocalization.supportedLanguages,["en"])
        for language in [nil,"en","fr","tr"] as [String?] { XCTAssertEqual(AppLocalization.normalizedLanguage(language),"en") }
        XCTAssertTrue(AppLocalization.catalog(for:"en").isEmpty)
    }
    func testTextPassesThroughUnchanged() {
        for source in ["Library","3 files","Convert to JPG · Nar","png","Ctrl+Shift","Original size: Türkçe {0} $1 \\ image.png"] {
            XCTAssertEqual(AppLocalization.text(source,language:"en"),source)
        }
    }
    func testUppercaseAndSearch() {
        XCTAssertEqual(AppLocalization.uppercased("Shift",language:"en"),"SHIFT")
        XCTAssertTrue(AppLocalization.matches("Crop Image",query:"crop",language:"en"))
        XCTAssertTrue(AppLocalization.matches("Crop Image",query:" ",language:"en"))
        XCTAssertFalse(AppLocalization.matches("Crop Image",query:"ankara",language:"en"))
        // Finder hands over decomposed names: é arrives as e + U+0301.
        XCTAssertTrue(AppLocalization.matches("e\u{301}te\u{301}.pdf",query:"été",language:"en"))
    }
}
