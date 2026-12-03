import Foundation

/// Compares a release tag with the app's short version. Tags such as `v0.7.20-51` compare as 0.7.20.
public enum UpdateVersion {
    public static func isNewer(_ candidate:String,than current:String)->Bool {
        let remote=parts(candidate),local=parts(current)
        guard !remote.isEmpty,!local.isEmpty else { return false }
        for index in 0..<max(remote.count,local.count) {
            let left=index<remote.count ? remote[index]:0,right=index<local.count ? local[index]:0
            if left != right { return left>right }
        }
        return false
    }
    static func parts(_ raw:String)->[Int] {
        var text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        while text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let dash=text.firstIndex(of:"-") { text=String(text[..<dash]) }
        return text.split(separator:".").compactMap { Int($0) }
    }
}
