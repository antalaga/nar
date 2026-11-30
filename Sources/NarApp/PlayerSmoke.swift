import AppKit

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
        try? Data(log.joined(separator:"\n").utf8).write(to:output)
        NSApp.terminate(nil)
    }
}
