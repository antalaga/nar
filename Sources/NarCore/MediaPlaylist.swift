import Foundation

/// Media for the wheel's Open action, which plays files in Narplayer.
public enum MediaPlaylist {
    /// True when there is a photo, video or song, alone or inside a chosen folder (subfolders too,
    /// as Narplayer plays them). A folder with no media gives false.
    /// The search stops at the first media file, or after `limit` items so the wheel opens at once.
    public static func containsMedia(_ urls:[URL],limit:Int=5_000)->Bool {
        var seen=0
        return urls.contains { url in
            let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey])
            guard values?.isDirectory == true,values?.isPackage != true else { return isMedia(url) }
            guard let enumerator=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { return false }
            while let next=enumerator.nextObject() as? URL {
                seen += 1
                if seen > limit { return false }
                if isMedia(next) { return true }
            }
            return false
        }
    }
    private static func isMedia(_ url:URL)->Bool { [.image,.video,.audio].contains(FileCategory.detect(url)) }
}
