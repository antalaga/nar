import XCTest
@testable import NarCore

final class TextActionTests:XCTestCase {
    func testTranslateMessageNamesTheLanguageAndKeepsTheText() {
        let message=TextAction.message(prompt:TextAction.translate.defaultPrompt,language:"Turkish",text:"Good morning")
        XCTAssertTrue(message.contains("into Turkish"))
        XCTAssertFalse(message.contains("{language}"))
        XCTAssertTrue(message.hasSuffix("Good morning\n\"\"\""))
    }
    func testEveryActionHasAPromptTitleAndSymbol() {
        XCTAssertEqual(TextAction.allCases.count,4)
        for action in TextAction.allCases {
            XCTAssertFalse(action.defaultPrompt.isEmpty);XCTAssertFalse(action.title.isEmpty);XCTAssertFalse(action.symbol.isEmpty)
        }
        XCTAssertTrue(TextAction.translate.defaultPrompt.contains("{language}"))
    }
    func testLanguagesAreUniqueAndIncludeTheSystemLanguage() {
        XCTAssertEqual(Set(TextAction.languages).count,TextAction.languages.count)
        XCTAssertTrue(TextAction.languages.contains(TextAction.systemLanguage))
    }
    func testSimplicityLevelGoesIntoTheExplainRequest() {
        let simple=TextAction.message(prompt:TextAction.simplify.defaultPrompt,language:"English",text:"Quantum entanglement",extra:TextAction.simplicityInstruction(3))
        XCTAssertTrue(simple.contains("Level 3 of 3"))
        XCTAssertTrue(simple.contains("adult"))
        XCTAssertTrue(TextAction.simplicityInstruction(2,words:100).contains("at most 110 words"))
        XCTAssertEqual(TextAction.simplicityWordLimit(1,words:100),80)
        XCTAssertEqual(TextAction.simplicityWordLimit(3,words:100),160)
        XCTAssertEqual(TextAction.simplicityWordLimit(1,words:5),40)
        XCTAssertEqual(TextAction.simplicityWordLimit(3,words:5000),320)
        XCTAssertEqual(TextAction.defaultSimplicity,1)
        XCTAssertEqual(TextAction.simplicityNames.count,TextAction.simplicityLevels.count)
        XCTAssertNotEqual(TextAction.simplicityInstruction(1),TextAction.simplicityInstruction(3))
        XCTAssertEqual(TextAction.simplicityInstruction(99),TextAction.simplicityInstruction(3))
        XCTAssertEqual(TextAction.simplicityInstruction(-3),TextAction.simplicityInstruction(1))
        XCTAssertTrue(TextAction.simplicityLevels.contains(TextAction.defaultSimplicity))
    }
    func testNamePresetsAllRenderAndStartWithTheStandard() {
        let time=CaptureTime(year:2024,month:5,day:12,hour:14,minute:30,second:5)
        XCTAssertEqual(NamePattern.presets.first?.pattern,NamePattern.standard)
        XCTAssertEqual(Set(NamePattern.presets.map(\.pattern)).count,NamePattern.presets.count)
        for preset in NamePattern.presets { XCTAssertNotNil(NamePattern.render(preset.pattern,time:time,name:"IMG_1234"),preset.title) }
        XCTAssertEqual(NamePattern.render("{year}-{month}-{day} {name}",time:time,name:"IMG_1234"),"2024-05-12 IMG_1234")
        XCTAssertEqual(NamePattern.render("{year}-{month}-{day} {hour}.{minute}.{second}",time:time,name:"x"),"2024-05-12 14.30.05")
    }
}
