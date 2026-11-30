import AppKit
import NarCore

/// A self-test for the player: --player-smoke OUT FILE...
/// It walks the items with →, ← and checks that each opens in the right view and plays.
@MainActor enum PlayerProbe {
    static let active=CommandLine.arguments.contains("--player-smoke")
    static weak var model:PlayerModel?
    static func run(output:URL) async {
        var log:[String]=[]
        func sleep(_ s:Double) async { try? await Task.sleep(nanoseconds:UInt64(s*1_000_000_000)) }
        for _ in 0..<100 { if model != nil { break };await sleep(0.1) }
        guard let model else { try? Data("no player".utf8).write(to:output);NSApp.terminate(nil);return }
        // The test changes the owner's player settings; it puts them back at the end.
        let saved=(UserDefaults.standard.object(forKey:"playerVisual"),UserDefaults.standard.object(forKey:"playerFilter"),UserDefaults.standard.object(forKey:"playerShuffle"))
        func state() async -> String {
            for _ in 0..<150 { if !model.preparing,(model.image != nil || model.player != nil || model.failure != nil) { break };await sleep(0.1) }
            await sleep(1.2)
            let kind=model.item?.kind.rawValue ?? "none"
            let shown=model.image != nil ? "image":model.player != nil ? "player":"nothing"
            let moving=model.player.map { $0.rate != 0 && model.time>0.2 } ?? false
            return "\(model.counter) kind=\(kind) shown=\(shown) playing=\(moving) failure=\(model.failure ?? "-")"
        }
        log.append("start  "+(await state()))
        for _ in 0..<3 { model.next();log.append("→      "+(await state())) }
        model.previous();log.append("←      "+(await state()))
        model.shuffle=true;model.next();log.append("shuffle→ "+(await state()))
        model.previous();log.append("shuffle← "+(await state()))
        model.shuffle=false
        // ↑ ↑ ↓: the jump grows, then starts again at 5 s when the direction changes.
        let before=model.time
        model.jump(forward:true);let first=model.jumpNote ?? "-"
        model.jump(forward:true);let second=model.jumpNote ?? "-"
        model.jump(forward:false);let back=model.jumpNote ?? "-"
        await sleep(0.5)
        log.append("jumps  \(first) \(second) \(back) time \(Int(before))→\(Int(model.time))")
        // A click cycles the song views: picture, five waves, black, and back to the start.
        let start=model.visual;var seen:[Int]=[]
        for _ in 0..<PlayerModel.visuals { model.nextVisual();seen.append(model.visual);await sleep(0.2) }
        log.append("views  \(start) → \(seen.map(String.init).joined(separator:",")) peaks=\(model.peaks.count)")
        for filter in PlayFilter.allCases { model.filter=filter;log.append("filter \(filter.rawValue) "+(await state())) }
        model.filter = .all
        log.append("choices "+model.navigator.filters.map(\.rawValue).joined(separator:","))
        for query in ["tone","SAMPLE","clip mkv","nothing-like-this"] {
            model.search=query;log.append("search \(query) → \(model.listed.map { model.navigator.items[$0].url.lastPathComponent })")
        }
        model.search=""
        for (key,value) in [("playerVisual",saved.0),("playerFilter",saved.1),("playerShuffle",saved.2)] {
            if let value { UserDefaults.standard.set(value,forKey:key) } else { UserDefaults.standard.removeObject(forKey:key) }
        }
        try? Data(log.joined(separator:"\n").utf8).write(to:output)
        NSApp.terminate(nil)
    }
}
