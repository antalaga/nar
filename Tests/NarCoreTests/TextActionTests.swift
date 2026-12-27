import XCTest
@testable import NarCore

final class TextActionTests:XCTestCase {
    func testTranslateMessageNamesTheLanguageAndKeepsTheText() {
        let message=TextAction.translate.message(prompt:TextAction.translate.defaultPrompt,language:"Turkish",text:"Good morning")
        XCTAssertTrue(message.contains("into Turkish"))
        XCTAssertFalse(message.contains("{language}"))
        XCTAssertTrue(message.contains("<text>\nGood morning\n</text>"));XCTAssertTrue(message.hasSuffix("Turkish translation only."))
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
        let simple=TextAction.simplify.message(prompt:TextAction.simplify.defaultPrompt,language:"English",text:"Quantum entanglement",extra:TextAction.simplicityInstruction(3))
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
    func testTranslateAvoidsTheLanguageTheTextIsAlreadyIn() {
        XCTAssertEqual(TextAction.language(of:"Yarın sabah toplantıdan önce raporu gönderir misin?"),"Turkish")
        XCTAssertEqual(TextAction.language(of:"Could you send the report before the meeting tomorrow?"),"English")
        XCTAssertNil(TextAction.language(of:"12345"))
        XCTAssertEqual(TextAction.target(source:"English",preferred:"Turkish",recent:["German"]),"Turkish")
        XCTAssertEqual(TextAction.target(source:"Turkish",preferred:"Turkish",recent:["German"]),"German")
        XCTAssertEqual(TextAction.target(source:"Turkish",preferred:"Turkish",recent:[]),"English")
        XCTAssertEqual(TextAction.target(source:"English",preferred:"English",recent:[]),"English")
        XCTAssertEqual(TextAction.target(source:nil,preferred:"Turkish",recent:["German"]),"Turkish")
        XCTAssertTrue(TextAction.isRightToLeft("«مرحبا» hello"));XCTAssertFalse(TextAction.isRightToLeft("hello مرحبا"))
    }
    func testChangesMarkOnlyTheCorrectedWords()throws {
        let old="She dont has the report.\n\nI will send it tomorow",new="She doesn't have the report.\n\nI will send it tomorrow."
        let changes=try XCTUnwrap(TextChanges(from:old,to:new))
        XCTAssertEqual(changes.parts.map { $0.kept+$0.removed }.joined(),old)
        XCTAssertEqual(changes.parts.map { $0.kept+$0.added }.joined(),new)
        XCTAssertEqual(changes.parts.filter(\.isChange).map(\.added),["doesn't have","tomorrow."])
        XCTAssertEqual(changes.count,2);XCTAssertFalse(changes.isRewrite)
        XCTAssertEqual(TextChanges(from:new,to:new)?.count,0)
        XCTAssertEqual(TextChanges(from:"one two three",to:"four five six")?.isRewrite,true)
        XCTAssertNil(TextChanges(from:"one two three",to:"one",limit:2))
    }
    func testExplainAddsOnlyWhatIsChecked() {
        let plain=TextAction.simplicityInstruction(3,words:100)
        XCTAssertTrue(plain.contains("at most 160 words"));XCTAssertTrue(plain.contains("Do not use an analogy"))
        let all=TextAction.simplicityInstruction(3,words:100,extras:Set(ExplainExtra.allCases))
        XCTAssertTrue(all.contains("Level 3 of 3"));XCTAssertTrue(all.contains("at most 280 words"));XCTAssertFalse(all.contains("Do not use an analogy"))
        for extra in ExplainExtra.allCases { XCTAssertTrue(all.contains(extra.instruction));XCTAssertFalse(plain.contains(extra.instruction)) }
    }
    func testCorrectKeepsTheUsersPromptUnlessAStyleIsChosen() {
        XCTAssertEqual(TextAction.correctPrompt(.asWritten,asWritten:"Mine"),"Mine")
        for style in TextStyle.allCases where style != .asWritten {
            let prompt=TextAction.correctPrompt(style,asWritten:"Mine")
            XCTAssertFalse(prompt.contains("Mine"));XCTAssertTrue(prompt.contains("Correct every mistake"));XCTAssertTrue(prompt.contains("Do not add facts"))
        }
        // The language is named only when the text is long enough to be sure.
        let long=TextAction.correct.message(prompt:"P",language:"English",text:"Yarın sabah toplantıdan önce raporu bana gönderebilir misin acaba?")
        XCTAssertTrue(long.contains("looks like Turkish"))
        XCTAssertFalse(TextAction.correct.message(prompt:"P",language:"English",text:"Tamam").contains("looks like"))
    }
    /// Runs Humanize with prepared answers and gives the requests it sent and the values it showed.
    private func humanize(_ text:String,_ answers:[String]) async throws->(requests:[String],shown:[String]) {
        final class Log:@unchecked Sendable { let lock=NSLock();var requests:[String]=[];func add(_ value:String)->Int { lock.lock();defer { lock.unlock() };requests.append(value);return requests.count-1 } }
        let log=Log();var shown:[String]=[]
        for try await value in Humanizer.write(text,ask:{ request in
            let answer=answers[log.add(request)]
            return AsyncThrowingStream { $0.yield(answer);$0.finish() }
        }) { shown.append(value) }
        return (log.requests,shown)
    }
    func testHumanizeWritesFromNotesWithoutTheOriginalAndThenChecks() async throws {
        let text="Furthermore, the report by Ayşe is due on 14 March and it costs 1,200 euros. See https://nar.example/a."
        let fine=try await humanize(text,["NOTES","Ayşe's report is due on 14 March.","COMPLETE"])
        XCTAssertEqual(fine.requests.count,3)
        XCTAssertTrue(fine.requests[0].contains(text));XCTAssertTrue(fine.requests[1].contains("NOTES"))
        XCTAssertFalse(fine.requests[1].contains("Furthermore, the report"))
        XCTAssertTrue(fine.requests[2].contains(text));XCTAssertTrue(fine.requests[2].contains("not in the draft: 1,200, https://nar.example/a\n"))
        XCTAssertEqual(fine.shown.last,"Ayşe's report is due on 14 March.")
        let repaired=try await humanize(text,["NOTES","Ayşe's report is due on 14 March.","- costs 1,200 euros","Ayşe's report is due on 14 March. It costs 1,200 euros."])
        XCTAssertEqual(repaired.requests.count,4);XCTAssertTrue(repaired.requests[3].contains("- costs 1,200 euros"));XCTAssertFalse(repaired.requests[3].contains("Furthermore, the report"))
        XCTAssertEqual(repaired.shown.last,"Ayşe's report is due on 14 March. It costs 1,200 euros.")
        XCTAssertEqual(Humanizer.repaired("Fine.",draft:"Ayşe's report is due on 14 March."),"Ayşe's report is due on 14 March.")
        do { _=try await humanize(text,["",""]);XCTFail("Empty notes must stop") } catch {}
    }
    func testHumanizeTriesAgainWhenTheTextIsTooClose() async throws {
        let text="The new version is installed on your Mac and it is running now. If a result feels wrong to you, send me both of the texts and I will fix the rules."
        let close="The new version is installed on your Mac and running. If a result feels wrong to you, send me both texts."
        let free="Something reads badly? Show me the two texts, and I'll repair the rules. Your Mac already runs the new version."
        XCTAssertGreaterThan(Humanizer.copied(close,from:text),0.5);XCTAssertLessThan(Humanizer.copied(free,from:text),0.1)
        XCTAssertEqual(Humanizer.sharedPhrases(close,with:text),["The new version is installed on your Mac and","If a result feels wrong to you, send me both"])
        let again=try await humanize(text,["NOTES",close,free,"COMPLETE"])
        XCTAssertEqual(again.requests.count,4);XCTAssertTrue(again.requests[2].contains("  - The new version is installed on your Mac and"));XCTAssertEqual(again.shown.last,free)
        // A second try that is no better does not replace the first.
        let kept=try await humanize(text,["NOTES",close,text,"COMPLETE"])
        XCTAssertEqual(kept.shown.last,close)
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
