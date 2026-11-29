import AppKit
import WebKit
import NarCore

/// Renders a web page to a PDF with a hidden web view.
@MainActor final class PagePDFRenderer:NSObject,WKNavigationDelegate {
    private let view=WKWebView(frame:NSRect(x:0,y:0,width:1100,height:1400))
    private var finished:CheckedContinuation<Void,Error>?
    static func render(_ url:URL) async throws -> (data:Data,title:String) {
        let renderer=PagePDFRenderer()
        return try await renderer.run(url)
    }
    private func run(_ url:URL) async throws -> (data:Data,title:String) {
        view.navigationDelegate=self
        try await withCheckedThrowingContinuation { continuation in finished=continuation;view.load(URLRequest(url:url,timeoutInterval:30)) }
        // Pages often load images and text after the first load; give them a moment.
        try await Task.sleep(nanoseconds:1_500_000_000)
        let data=try await view.pdf(configuration:WKPDFConfiguration())
        return (data,view.title ?? url.host ?? "Page")
    }
    nonisolated func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { Task { @MainActor in finished?.resume();finished=nil } }
    nonisolated func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { Task { @MainActor in finished?.resume(throwing:error);finished=nil } }
    nonisolated func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { Task { @MainActor in finished?.resume(throwing:error);finished=nil } }
}

extension AppState {
    var webDestination:URL {
        UserDefaults.standard.string(forKey:"webDownloadDestination").map { URL(fileURLWithPath:$0,isDirectory:true) } ?? FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0]
    }
    /// Saves the page at the link as a PDF in the download folder.
    func savePageAsPDF(_ url:URL) {
        guard !working else { return }
        beginJob("Saving the page…")
        let folder=webDestination
        Task { @MainActor [self] in
            defer { finishJob() }
            do {
                let page=try await PagePDFRenderer.render(url)
                let name=page.title.components(separatedBy:CharacterSet(charactersIn:"/:\\\\?%*|\"<>")).joined(separator:"-").trimmingCharacters(in:.whitespaces)
                let base=folder.appendingPathComponent(String((name.isEmpty ? "Page":name).prefix(120)))
                let output=OutputFiles.unique(for:base,extension:"pdf",directory:folder)
                try page.data.write(to:output,options:.withoutOverwriting)
                reportSuccess(.action("Page saved as PDF.",files:[output]))
            } catch { self.error=error.localizedDescription }
        }
    }
    /// Saves the video's subtitles as SRT files, in the languages of this Mac.
    func downloadSubtitles(_ url:URL) {
        guard !working else { return }
        beginJob("Finding the subtitles…")
        let folder=webDestination,token=self.token
        let languages=Array(Set(Locale.preferredLanguages.compactMap { Locale(identifier:$0).language.languageCode?.identifier }+["en"]))
        Task { @MainActor [self] in
            defer { finishJob() }
            do {
                let files=try await WebDownloadEngine.downloadSubtitles(url,languages:languages,destination:folder,token:token)
                reportSuccess(.action(files.count == 1 ? "Subtitles saved.":"\(files.count) subtitle files saved.",files:files))
            } catch { if !token.isCancelled { self.error=error.localizedDescription } }
        }
    }
}
