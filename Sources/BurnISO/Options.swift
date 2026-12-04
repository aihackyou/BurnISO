import Foundation

/// User options, persisted in UserDefaults.
struct BurnOptions: Codable, Equatable, Sendable {
    // General
    var verifyAfterWrite = true
    var ejectWhenDone = true
    var notifyWhenDone = true
    var showLargeDrives = false

    // Windows installer
    var volumeLabel = "WINUSB"
    var bypassRequirements = false
    var createLocalAccount = false
    var localAccountName = ""
    var skipPrivacyQuestions = false
    var disableBitLocker = false

    static let largeDriveThreshold: Int64 = 256_000_000_000

    /// FAT32 labels: max 11 characters, uppercase letters, digits, - and _.
    var sanitizedLabel: String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = String(volumeLabel.uppercased().filter { allowed.contains($0) }.prefix(11))
        return cleaned.isEmpty ? "WINUSB" : cleaned
    }

    /// Windows user names can't contain " / \ [ ] : ; | = , + * ? < > @ and are limited to 20 characters.
    var sanitizedAccountName: String {
        let forbidden = Set("\"/\\[]:;|=,+*?<>@%")
        return String(localAccountName.filter { !forbidden.contains($0) && !$0.isNewline }
            .trimmingCharacters(in: .whitespaces)
            .prefix(20))
    }

    var wantsLocalAccount: Bool { createLocalAccount && !sanitizedAccountName.isEmpty }

    /// True when an autounattend.xml answer file needs to be written.
    var hasWindowsCustomization: Bool {
        bypassRequirements || wantsLocalAccount || skipPrivacyQuestions || disableBitLocker
    }

    // MARK: Persistence

    private static let key = "BurnOptions.v1"

    static func load() -> BurnOptions {
        guard let data = UserDefaults.standard.data(forKey: key),
              let options = try? JSONDecoder().decode(BurnOptions.self, from: data) else {
            return BurnOptions()
        }
        return options
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
