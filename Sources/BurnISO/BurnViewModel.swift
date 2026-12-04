import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UserNotifications

@MainActor
final class BurnViewModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case auto, windows, raw
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return "Automatic"
            case .windows: return "Windows installer"
            case .raw: return "Raw write (dd)"
            }
        }
    }

    enum Outcome { case success, cancelled, failed }

    // Image
    @Published var imageURL: URL?
    @Published var imageInfo: ImageInfo?
    @Published var inspecting = false

    // Checksum
    @Published var expectedChecksum = ""
    @Published var computedChecksum: String?
    @Published var computedAlgorithm: ChecksumAlgorithm?
    @Published var isHashing = false
    @Published var hashFraction: Double = 0
    private var hashTask: Task<Void, Never>?

    // Target
    @Published private(set) var allDisks: [ExternalDisk] = []
    @Published var selectedDiskID: String?
    @Published var mode: Mode = .auto

    // Options (persisted)
    @Published var options = BurnOptions.load() {
        didSet { if options != oldValue { options.save() } }
    }

    // Burn state
    @Published var isBurning = false
    @Published var stageTitle = "Ready"
    @Published var tracker: ProgressTracker?
    @Published var currentItem = ""
    @Published var burnStartedAt: Date?
    @Published var outcome: Outcome?
    @Published var logLines: [String] = []
    @Published var errorMessage: String?
    @Published var errorNeedsPrivacySettings = false
    @Published var hasFullDiskAccess = Permissions.hasFullDiskAccess
    @Published var showWelcome = Welcome.shouldShowOnLaunch
    @Published var showConfirm = false

    private var burnTask: Task<Void, Never>?
    private var refreshing = false
    private var sleepActivity: NSObjectProtocol?

    // MARK: Derived state

    var disks: [ExternalDisk] {
        options.showLargeDrives ? allDisks : allDisks.filter { $0.size <= BurnOptions.largeDriveThreshold }
    }
    var hiddenLargeDriveCount: Int { allDisks.count - disks.count }

    var selectedDisk: ExternalDisk? { disks.first { $0.id == selectedDiskID } }

    var effectiveKind: ImageKind? {
        guard let info = imageInfo else { return nil }
        switch mode {
        case .auto: return info.detectedKind
        case .windows: return .windows
        case .raw: return .raw
        }
    }

    /// Raw writes need Full Disk Access; Windows mode doesn't.
    var needsFullDiskAccess: Bool { effectiveKind == .raw && !hasFullDiskAccess }

    var windowsOptionsApply: Bool { effectiveKind == .windows && imageInfo?.windows != nil }

    var canBurn: Bool {
        guard !isBurning, !inspecting, imageInfo != nil, selectedDisk != nil, let kind = effectiveKind else { return false }
        if kind == .windows && imageInfo?.windows == nil { return false }
        return true
    }

    /// nil = nothing to compare yet.
    var checksumMatches: Bool? {
        guard let computed = computedChecksum else { return nil }
        let expected = ChecksumAlgorithm.normalize(expectedChecksum)
        guard !expected.isEmpty else { return nil }
        return expected == computed
    }

    var modeExplanation: String {
        guard let info = imageInfo, let kind = effectiveKind else {
            return "Choose an image. Windows installers are detected automatically; everything else is written byte for byte."
        }
        switch kind {
        case .windows:
            guard let w = info.windows else {
                return "⚠️ This image isn't a Windows installer, so Windows mode can't be used."
            }
            var text = "Formats the drive as FAT32 (MBR) and copies the installer files. Boots on UEFI PCs, Secure Boot included."
            if w.needsSplit {
                text += Tools.wimlib == nil
                    ? " ⚠️ \(w.installImageName) is over 4 GB and this copy of BurnISO is missing its wimlib helper. Reinstall BurnISO from the DMG."
                    : " \(w.installImageName) is over 4 GB, so it will be split into install.swm parts. Windows Setup reads these natively."
            }
            return text
        case .raw:
            return "Writes the image byte for byte to the whole drive. Use this for Linux and other hybrid ISOs. Your administrator password is needed."
        }
    }

    var confirmationText: String {
        guard let disk = selectedDisk, let kind = effectiveKind else { return "" }
        var text = "Everything on “\(disk.name)” (\(disk.id), \(formatBytes(disk.size)))"
        if !disk.volumes.isEmpty { text += ", including \(disk.volumes.joined(separator: ", "))," }
        text += " will be permanently erased.\n\nMode: \(kind.title)"
        if options.verifyAfterWrite { text += "\nVerification: on (takes about as long again)" }
        if kind == .windows && options.hasWindowsCustomization { text += "\nWindows setup customizations: on" }
        if checksumMatches == false {
            text += "\n\n⚠️ The image's checksum does NOT match the one you entered. The download may be corrupt or tampered with."
        }
        if disk.size > 128_000_000_000 {
            text += "\n\n⚠️ This drive is larger than 128 GB. Make sure it isn't a backup or data drive."
        }
        return text
    }

    // MARK: Image

    func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["iso", "img"].compactMap { UTType(filenameExtension: $0) } + [.diskImage]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a bootable .iso or .img"
        if panel.runModal() == .OK, let url = panel.url {
            loadImage(url)
        }
    }

    func loadImage(_ url: URL) {
        guard !isBurning else { return }
        cancelHashing()
        imageURL = url
        imageInfo = nil
        computedChecksum = nil
        computedAlgorithm = nil
        inspecting = true
        outcome = nil
        Task {
            do {
                let info = try await ISOInspector.inspect(url)
                guard imageURL == url else { return }
                imageInfo = info
                mode = .auto
                await refreshDisks()
            } catch {
                errorMessage = error.localizedDescription
                imageURL = nil
            }
            inspecting = false
        }
    }

    // MARK: Checksum

    func computeChecksum() {
        guard let url = imageURL, !isHashing else { return }
        let algorithm = ChecksumAlgorithm.detect(from: expectedChecksum)
        isHashing = true
        hashFraction = 0
        computedChecksum = nil
        computedAlgorithm = algorithm
        hashTask = Task { [self] in
            do {
                let hash = try await Checksum.compute(url, algorithm: algorithm) { [weak self] f in
                    Task { @MainActor in self?.hashFraction = f }
                }
                if imageURL == url { computedChecksum = hash }
            } catch is CancellationError {
            } catch {
                errorMessage = "Couldn't calculate the checksum: \(error.localizedDescription)"
            }
            isHashing = false
            hashTask = nil
        }
    }

    func cancelHashing() {
        hashTask?.cancel()
        hashTask = nil
        isHashing = false
    }

    // MARK: Disks

    func refreshDisks() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        guard let all = try? await DiskManager.listExternalDisks() else { return }
        let hosts = imageInfo?.hostDisks ?? []
        let filtered = all.filter { !hosts.contains($0.id) }
        if filtered != allDisks { allDisks = filtered }
        if let sel = selectedDiskID, !disks.contains(where: { $0.id == sel }) {
            selectedDiskID = nil
        }
    }

    // MARK: Burn

    func startBurn() {
        guard canBurn, let info = imageInfo, let disk = selectedDisk, let kind = effectiveKind else { return }

        isBurning = true
        outcome = nil
        logLines = []
        tracker = nil
        currentItem = ""
        stageTitle = "Starting…"
        burnStartedAt = Date()
        log("Image:  \(info.url.path)")
        log("Target: \(disk.displayName)")
        log("Mode:   \(kind.title)\(options.verifyAfterWrite ? " + verify" : "")")

        sleepActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Writing a bootable USB drive"
        )
        if options.notifyWhenDone { requestNotificationPermission() }

        let engine = BurnEngine(image: info, disk: disk, kind: kind, options: options) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }

        burnTask = Task {
            do {
                try await engine.run()
                finish(.success,
                       title: options.ejectWhenDone ? "Done. \(disk.name) is ready and has been ejected." : "Done. \(disk.name) is ready.")
                log("Finished in \(formatDuration(Date().timeIntervalSince(burnStartedAt ?? Date()))).")
                NSSound(named: "Glass")?.play()
                notify("Bootable USB ready", "\(info.url.lastPathComponent) was written to \(disk.name).")
            } catch is CancellationError {
                finish(.cancelled, title: "Cancelled")
                log("Cancelled. The drive is probably incomplete. Burn it again or erase it in Disk Utility.")
            } catch {
                finish(.failed, title: "Failed")
                log("Error: \(error.localizedDescription)")
                if case BurnError.removableAccessDenied = error { errorNeedsPrivacySettings = true }
                errorMessage = error.localizedDescription
                notify("BurnISO failed", error.localizedDescription)
            }
            await refreshDisks()
        }
    }

    func openPrivacySettings() {
        Permissions.openFullDiskAccessSettings()
    }

    /// Re-checked whenever BurnISO comes back to the front (e.g. after visiting System Settings).
    func refreshPermissions() {
        let granted = Permissions.hasFullDiskAccess
        if granted != hasFullDiskAccess { hasFullDiskAccess = granted }
    }

    func cancel() {
        burnTask?.cancel()
        stageTitle = "Cancelling…"
    }

    private func finish(_ result: Outcome, title: String) {
        outcome = result
        stageTitle = title
        isBurning = false
        burnTask = nil
        currentItem = ""
        NSApp.dockTile.badgeLabel = nil
        if let activity = sleepActivity {
            ProcessInfo.processInfo.endActivity(activity)
            sleepActivity = nil
        }
    }

    // MARK: Events

    private func handle(_ event: BurnEvent) {
        guard isBurning else { return }
        switch event {
        case .stage(let text):
            stageTitle = text
            tracker = nil
            currentItem = ""
            NSApp.dockTile.badgeLabel = nil
            log(text)
        case let .progress(stage, done, total, item):
            var t = tracker ?? ProgressTracker()
            t.update(stage: stage, done: done, total: total)
            tracker = t
            stageTitle = stage
            if let item { currentItem = item }
            NSApp.dockTile.badgeLabel = "\(t.percent)%"
        case .log(let text):
            log(text)
        }
    }

    private func log(_ line: String) {
        logLines.append(line)
        if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
    }

    // MARK: Notifications

    private var notificationsAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    private func requestNotificationPermission() {
        guard notificationsAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(_ title: String, _ body: String) {
        guard options.notifyWhenDone, notificationsAvailable, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }
}
