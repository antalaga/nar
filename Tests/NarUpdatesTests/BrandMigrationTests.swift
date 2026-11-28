import XCTest
@testable import NarUpdates

final class BrandMigrationTests:XCTestCase {
    private final class UnusedCredentials:UpdateCredentialStore,@unchecked Sendable {
        var reads=0
        func token(for repository:GitHubRepository) throws->String { reads += 1;throw UpdateCredentialError.missing }
        func save(_ token:String,for repository:GitHubRepository) throws { XCTFail("A rename must not save or replace credentials") }
        func remove(for repository:GitHubRepository) throws { XCTFail("A rename must not delete credentials") }
    }
    func testSavedConnectionIsRenamedWithoutTouchingSecretsOrPreferences() async throws {
        let suite="NarBrandMigrationTests.\(UUID())"
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set("example/legacy",forKey:"LegacyUpdateGitHubRepository")
        defaults.set(true,forKey:"LegacyUpdateGitHubSavedToken")
        defaults.set(true,forKey:"LegacyUpdateGitHubRequiresToken")
        defaults.set(false,forKey:"LegacyUpdateGitHubAutomaticChecks")
        defaults.set("preserved history",forKey:"history")
        let store=UnusedCredentials()
        let updater=await MainActor.run { AppUpdater(credentials:store,defaults:defaults) }
        await MainActor.run { XCTAssertEqual(updater.repository?.slug,"example/nar");XCTAssertTrue(updater.hasSavedToken);XCTAssertTrue(updater.requiresToken) }
        XCTAssertEqual(defaults.string(forKey:"LegacyUpdateGitHubRepository"),"example/nar")
        XCTAssertFalse(defaults.bool(forKey:"LegacyUpdateGitHubAutomaticChecks"));XCTAssertEqual(defaults.string(forKey:"history"),"preserved history");XCTAssertEqual(store.reads,0)
    }
    func testRepositoryRenameUsesOnlyTheExistingCredentialAccount() throws {
        XCTAssertEqual(UpdateBrandMigration.credentialAccount(UpdateBrandMigration.current),UpdateBrandMigration.previous)
        let unrelated=try GitHubRepository("example/other")
        XCTAssertEqual(UpdateBrandMigration.credentialAccount(unrelated),unrelated)
        XCTAssertEqual(UpdateBrandMigration.canonical(unrelated),unrelated)
    }
    func testOldSignedArchiveURLsAreAcceptedOnlyForThisRename() throws {
        let url=URL(string:"https://github.com/example/legacy/releases/download/v0.6.0-24/Nar-0.6.0-24.zip")!
        let current=GitHubUpdateClient(repository:UpdateBrandMigration.current,token:nil)
        XCTAssertEqual(try current.archiveReference(for:url),.release(tag:"v0.6.0-24",filename:"Nar-0.6.0-24.zip"))
        for slug in ["other/nar","example/unrelated"] {
            let unrelated=GitHubUpdateClient(repository:try GitHubRepository(slug),token:nil)
            XCTAssertThrowsError(try unrelated.archiveReference(for:url))
        }
        XCTAssertThrowsError(try current.archiveReference(for:URL(string:"https://github.com/other/legacy/releases/download/v1/a.zip")!))
    }
}
