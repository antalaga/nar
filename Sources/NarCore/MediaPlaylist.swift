import Foundation

/// Media for the wheel's Open action, which plays files in Narplayer.
public enum MediaPlaylist {
    /// True when there is a photo, video or song (or a folder, which can hold them).
    public static func containsMedia(_ urls:[URL])->Bool {
        urls.contains { url in
            if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true { return true }
            return [.image,.video,.audio].contains(FileCategory.detect(url))
        }
    }
}
