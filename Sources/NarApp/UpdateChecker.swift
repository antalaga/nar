import Foundation
import Combine
import NarCore

/// Asks GitHub once a day for the latest release. It never downloads or installs anything.
@MainActor final class UpdateChecker:ObservableObject {
    struct Release:Equatable { let version:String; let url:URL }
    enum Result { case update(Release),current(String),failed(String) }
    static let shared=UpdateChecker()
    @Published private(set) var available:Release?
    @Published private(set) var checking=false
    var onNewVersion:((Release)->Void)?
    static let automaticKey="automaticUpdateCheck"
    private let lastCheckKey="lastUpdateCheck"
    let skippedKey="skippedUpdateVersion"
    var currentVersion:String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Development" }

    /// Nar can stay open for weeks, so it looks each hour if a day has passed. A sleeping Mac catches up when it wakes.
    private var timer:Timer?

    /// Checks at most once a day. A skipped version still shows the menu-bar dot.
    func start() {
        if timer == nil {
            let timer=Timer(timeInterval:3_600,repeats:true) { _ in Task { @MainActor in UpdateChecker.shared.start() } }
            timer.tolerance=600;RunLoop.main.add(timer,forMode:.common);self.timer=timer
        }
        guard UserDefaults.standard.object(forKey:Self.automaticKey) as? Bool ?? true else { return }
        if let last=UserDefaults.standard.object(forKey:lastCheckKey) as? Date,Date().timeIntervalSince(last)<86_400 { return }
        Task {
            if case .update(let release)=await check() {
                let skipped=UserDefaults.standard.string(forKey:skippedKey)
                if release.version != skipped { onNewVersion?(release) }
            }
        }
    }

    /// A manual check ignores the daily limit and the skipped version.
    func check() async -> Result {
        guard !checking else { return .failed("Nar is already checking for updates.") }
        checking=true;defer{checking=false}
        do {
            let release=try await fetch()
            // Only an answer counts. Without a connection Nar tries again in an hour.
            UserDefaults.standard.set(Date(),forKey:lastCheckKey)
            if UpdateVersion.isNewer(release.version,than:currentVersion) {
                available=release
                return .update(release)
            }
            available=nil
            return .current(currentVersion)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func fetch() async throws -> Release {
        guard let address=URL(string:"https://api.github.com/repos/antalaga/nar/releases/latest") else { throw UpdateError.failed("The update address is not valid.") }
        var request=URLRequest(url:address);request.timeoutInterval=15
        request.setValue("Nar/\(currentVersion)",forHTTPHeaderField:"User-Agent")
        let (data,response)=try await NetworkSession.ephemeral.data(for:request)
        guard let http=response as? HTTPURLResponse else { throw UpdateError.failed("GitHub did not answer.") }
        if http.statusCode == 404 { throw UpdateError.failed("There is no release on GitHub yet.") }
        guard http.statusCode == 200 else { throw UpdateError.failed("GitHub answered \(http.statusCode).") }
        guard let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let tag=object["tag_name"] as? String,
              let page=object["html_url"] as? String,let url=URL(string:page) else { throw UpdateError.failed("GitHub sent an update Nar could not read.") }
        var version=tag
        while version.hasPrefix("v") || version.hasPrefix("V") { version.removeFirst() }
        guard !version.isEmpty else { throw UpdateError.failed("GitHub sent an update Nar could not read.") }
        return Release(version:version,url:url)
    }
}

enum UpdateError:LocalizedError { case failed(String)
    var errorDescription:String? { switch self { case .failed(let message):return message } }
}
