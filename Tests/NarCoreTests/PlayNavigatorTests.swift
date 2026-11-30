import XCTest
@testable import NarCore

final class PlayNavigatorTests:XCTestCase {
    // 1 photo, 2 photo, 3 song, 4 video, 5 video, 6 audio, 7 photo, 8 audio
    let items:[PlayItem]=[.photo,.photo,.audio,.video,.video,.audio,.photo,.audio].enumerated().map { PlayItem(url:URL(fileURLWithPath:"/m/\($0.offset+1)"),kind:$0.element) }
    func number(_ n:PlayNavigator)->Int { (n.current ?? -1)+1 }

    func testInOrderFollowsTheListAndWraps() {
        var n=PlayNavigator(items:items)
        XCTAssertEqual(number(n),1)
        n.next();n.next();XCTAssertEqual(number(n),3)
        n.next();XCTAssertEqual(number(n),4)
        n.previous();XCTAssertEqual(number(n),3)
        for _ in 0..<5 { n.next() };XCTAssertEqual(number(n),8)
        n.next();XCTAssertEqual(number(n),1,"Repeat wraps to the start.")
        n.repeats=false;n.previous();XCTAssertEqual(number(n),1,"Without repeat ← stops at the start.")
    }

    func testShuffleWalksBackAlongWhatWasShown() {
        // The random picks: 5, then 2, then 8, then 3.
        let picks=Picks([4,1,4,0])
        var n=PlayNavigator(items:items,shuffle:true,random:{ picks.next(below:$0) })
        let start=number(n);n.next();let second=number(n);n.next();let third=number(n)
        n.previous();XCTAssertEqual(number(n),second)
        n.previous();XCTAssertEqual(number(n),start)
        n.next();XCTAssertEqual(number(n),second,"→ follows the same path forward again.")
        n.next();XCTAssertEqual(number(n),third)
        n.next();XCTAssertFalse([start,second,third].contains(number(n)),"A new item comes only after the path ends.")
    }

    func testShuffleShowsEachItemOnceARound() {
        var n=PlayNavigator(items:items,shuffle:true)
        var shown=[number(n)]
        for _ in 0..<7 { n.next();shown.append(number(n)) }
        XCTAssertEqual(Set(shown).count,8,"\(shown)")
    }

    func testFilterSkipsTheOtherKinds() {
        var n=PlayNavigator(items:items)
        n.setFilter(.photos);var seen=[number(n)]
        for _ in 0..<3 { n.next();seen.append(number(n)) }
        XCTAssertEqual(seen,[1,2,7,1])
        n.setFilter(.audio);seen=[number(n)]
        for _ in 0..<3 { n.next();seen.append(number(n)) }
        XCTAssertEqual(seen,[3,6,8,3])
        n.setFilter(.videos);seen=[number(n)]
        for _ in 0..<2 { n.next();seen.append(number(n)) }
        XCTAssertEqual(seen,[4,5,4])
    }

    final class Picks:@unchecked Sendable {
        private var values:[Int];init(_ values:[Int]) { self.values=values }
        func next(below count:Int)->Int { values.isEmpty ? 0:min(count-1,values.removeFirst()) }
    }
    func testFiltersShowOnlyKindsThatAreThere() {
        XCTAssertEqual(PlayNavigator(items:items).filters,[.all,.photos,.audio,.videos])
        let songsAndPhotos=items.filter { $0.kind != .video }
        XCTAssertEqual(PlayNavigator(items:songsAndPhotos).filters,[.all,.photos,.audio])
        XCTAssertEqual(PlayNavigator(items:items.filter { $0.kind == .audio }).filters,[])
    }
    func testSearchIgnoresCaseAndAccentsAndNeedsEveryWord() {
        XCTAssertTrue(PlaySearch.matches("istanbul",["İstanbul – uzun dosya adı"]))
        XCTAssertTrue(PlaySearch.matches("ADI uzun",["İstanbul – uzun dosya adı"]))
        XCTAssertTrue(PlaySearch.matches("paniagua ziryab",["Eduardo Paniagua - Ziryáb","Musica Andalusi"]))
        XCTAssertFalse(PlaySearch.matches("paniagua flamenco",["Eduardo Paniagua - Ziryáb"]))
        XCTAssertTrue(PlaySearch.matches("  ",["anything"]))
        XCTAssertEqual(PlaySearch.pathFields(URL(fileURLWithPath:"/Music/Andalusi/Ibn Baya/03 Song.mp3")),["03 Song.mp3","Andalusi","Ibn Baya"])
    }
}
