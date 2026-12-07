import CryptoKit
import Foundation
import JhotpotCore
import os

/// Names used by builds made before the app was called Jhotpot. They appear only here, so an
/// update can find and move your existing settings, history and Keychain key.
enum LegacyNames {
    static let bundleIdentifier = "dev.clipflow.ClipFlow"
    static let dataFolderName = "ClipFlow"
    static let keychainService = "dev.clipflow.ClipFlow"
    /// Settings files exported by earlier builds can still be imported.
    static let settingsExportFormat = "ClipFlow Settings"
}

/// One-time move from the earlier name to Jhotpot, run at launch before anything is loaded:
/// 1. settings and shortcuts are copied to Jhotpot's settings,
/// 2. the history encryption key is saved under Jhotpot's Keychain name,
/// 3. the history folder is moved to ~/Library/Application Support/Jhotpot.
/// The folder is only moved once the key is safely in place, so history can never be orphaned. If the
/// Keychain refuses (for example "Deny"), nothing is moved and the next launch tries again.
@MainActor
enum LegacyMigration {
    private static let log = Logger(subsystem: "dev.jhotpot.Jhotpot", category: "migration")
    private static let settingsDoneKey = "migratedLegacySettings"

    static func run() {
        migrateSettings()
        migrateHistory()
    }

    private static func migrateSettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: settingsDoneKey) else { return }
        if let old = defaults.persistentDomain(forName: LegacyNames.bundleIdentifier), !old.isEmpty {
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
            defaults.removePersistentDomain(forName: LegacyNames.bundleIdentifier)
            log.info("settings moved: \(old.count, privacy: .public) keys")
        }
        defaults.set(true, forKey: settingsDoneKey)
    }

    private static func migrateHistory() {
        let fm = FileManager.default
        let newFolder = EncryptedStore.defaultDirectory
        let oldFolder = newFolder.deletingLastPathComponent().appendingPathComponent(LegacyNames.dataFolderName, isDirectory: true)
        let oldKeychain = KeychainKeyProvider(service: LegacyNames.keychainService)
        let newKeychain = KeychainKeyProvider()

        guard fm.fileExists(atPath: oldFolder.path) else {
            // No old history: just tidy away an old key, if any.
            if (try? oldKeychain.existingKey()) != nil, (try? newKeychain.existingKey()) != nil { try? oldKeychain.deleteKey() }
            return
        }
        // Only move into an empty (or missing) Jhotpot folder, so nothing new is ever overwritten.
        guard folderIsEmpty(newFolder) else {
            log.error("both history folders exist; leaving the old one in place")
            return
        }
        let oldKey: SymmetricKey
        do {
            guard let key = try oldKeychain.existingKey() else {
                log.error("old history has no key; leaving it in place")
                return
            }
            oldKey = key
        } catch {
            log.error("old key not readable yet; will retry next launch")
            return
        }
        do {
            try newKeychain.replaceKey(with: oldKey)
            if fm.fileExists(atPath: newFolder.path) { try fm.removeItem(at: newFolder) }
            try fm.moveItem(at: oldFolder, to: newFolder)
            try? oldKeychain.deleteKey()
            log.info("history moved")
        } catch {
            log.error("history move failed; will retry next launch")
        }
    }

    /// True if the folder is missing or holds no history items, images or snippets.
    private static func folderIsEmpty(_ folder: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return true }
        for sub in ["items", "blobs"] {
            let contents = (try? fm.contentsOfDirectory(atPath: folder.appendingPathComponent(sub).path)) ?? []
            if contents.contains(where: { !$0.hasPrefix(".") }) { return false }
        }
        let top = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return !top.contains { $0.hasSuffix(".sealed") }
    }
}
