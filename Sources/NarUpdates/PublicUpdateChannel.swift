import Foundation

/// The official anonymous channel is fixed in the signed bundle. A remote feed
/// cannot select a repository or ask this app to load a saved GitHub credential.
public struct PublicUpdateChannel:Equatable {
    public let repository:GitHubRepository
    public init?(info:[String:Any]) {
        guard let slug=info["NarPublicUpdateRepository"] as? String,
              let repository=try? GitHubRepository(slug),
              let feed=info["SUFeedURL"] as? String,
              // The slug is lowercased; the bundled feed keeps the configured owner/name spelling.
              feed == repository.websiteURL.appendingPathComponent("releases/latest/download/appcast.xml").absoluteString ||
              feed == "https://github.com/\(slug)/releases/latest/download/appcast.xml" else { return nil }
        self.repository=repository
    }

    /// Migrate the project's two legacy private channels without reading or
    /// deleting their Keychain items. Unrelated custom channels are preserved.
    public func migrate(_ defaults:UserDefaults) {
        let key="LegacyUpdateGitHubRepository",marker="NarPublicChannelMigration"
        // Run once per official channel, so a connection saved later is kept.
        guard defaults.string(forKey:marker) != repository.slug else { return }
        // Written last: an interrupted migration runs again instead of restoring the legacy channel.
        defer { defaults.set(repository.slug,forKey:marker) }
        guard let saved=defaults.string(forKey:key),
              ["example/legacy","example/nar",repository.slug].contains(saved.lowercased()) else { return }
        if saved.lowercased() != repository.slug {
            defaults.set(saved,forKey:"NarPreviousUpdateRepository")
        }
        for name in [key,"LegacyUpdateGitHubRequiresToken","LegacyUpdateGitHubSavedToken"] { defaults.removeObject(forKey:name) }
        if let automatic=defaults.object(forKey:"LegacyUpdateGitHubAutomaticChecks") as? Bool {
            defaults.set(automatic,forKey:"SUEnableAutomaticChecks")
        }
    }
}
