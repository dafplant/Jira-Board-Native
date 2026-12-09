import Foundation

/// One-time copy of settings and the API token from the old bundle ID (`local.jira-native`),
/// so renaming the bundle ID doesn't reset the app.
enum LegacyMigration {
    private static let oldID = "local.jira-native"
    private static let doneKey = "migratedFromLegacyBundleID"
    private static let tokenAccount = "api-token"

    static func run() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }

        if let old = defaults.persistentDomain(forName: oldID) {
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        if Keychain.read(account: tokenAccount) == nil,
           let token = Keychain.read(account: tokenAccount, service: oldID) {
            Keychain.save(token, account: tokenAccount)
        }
        defaults.set(true, forKey: doneKey)
    }
}
