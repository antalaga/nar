import Foundation

/// Turns the long output of outside tools into one plain sentence.
public enum ErrorText {
    /// `file` names the one file that failed, when it is known.
    public static func plain(_ error: Error, file: URL? = nil) -> String {
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if ConversionEngine.isDiskFull(error) { return "The disk is full. Make some space, then try again." }
        guard isTechnical(text) else { return text }
        let name = file.map { "“\($0.lastPathComponent)”" } ?? "This file"
        func has(_ parts: String...) -> Bool { parts.contains { text.range(of: $0, options: .caseInsensitive) != nil } }
        if has("Permission denied") { return "Nar has no permission to read or save here." }
        if has("Unknown encoder", "Encoder not found") {
            let encoder = text.range(of: #"(?<=Unknown encoder ')[^']+"#, options: .regularExpression).map { String(text[$0]) } ?? ""
            let format = ["libvorbis": "OGG", "libopus": "Opus", "libmp3lame": "MP3", "libwebp": "WebP", "libaom-av1": "AVIF", "libvpx-vp9": "WebM"][encoder]
            return "The FFmpeg on this Mac cannot save \(format ?? "this format"). Choose another format."
        }
        if has("No such file or directory") { return "\(name) is not there anymore." }
        if has("Invalid data found", "moov atom not found", "header parsing failed", "could not find codec parameters", "Error opening input", "Header missing", "invalid as first byte") {
            return "\(name) is damaged, or it is not the type its name says."
        }
        if has("matches no streams", "does not contain any stream") { return "\(name) has no picture or sound that Nar can use." }
        if has("Decoder not found", "no decoder") { return "\(name) uses a format that Nar cannot read." }
        return "Nar could not read or save \(file == nil ? "this file" : name)."
    }

    /// Nar's own messages are short sentences. Tools write several lines, addresses and codes.
    static func isTechnical(_ text: String) -> Bool {
        text.count > 220 || text.split(whereSeparator: \.isNewline).count > 2
            || text.range(of: #"@ 0x[0-9a-f]+|exited with code|^Error |Unknown encoder|Invalid data found|/var/folders/"#, options: .regularExpression) != nil
    }
}
