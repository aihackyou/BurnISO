import Foundation

/// FAT32 cannot hold files of 4 GiB or larger.
let fat32MaxFileSize: Int64 = 4 * 1024 * 1024 * 1024 - 1

enum ImageKind: Sendable {
    case windows    // copy files to a FAT32 drive (UEFI boot)
    case raw        // byte-for-byte write (Linux & other hybrid ISOs)

    var title: String {
        switch self {
        case .windows: return "Windows installer"
        case .raw: return "Bootable image (raw write)"
        }
    }
}

struct WindowsDetails: Sendable {
    let installImageName: String   // install.wim / install.esd / install.swm
    let installImageSize: Int64
    let architecture: String       // amd64, arm64 or x86 (for autounattend.xml)
    var needsSplit: Bool { installImageSize > fat32MaxFileSize }

    var architectureTitle: String {
        switch architecture {
        case "arm64": return "ARM64"
        case "x86": return "32-bit"
        default: return "x64"
        }
    }
}

struct ImageInfo: Sendable {
    let url: URL
    let size: Int64
    let detectedKind: ImageKind
    let volumeLabel: String?
    let windows: WindowsDetails?
    let hostDisks: Set<String>

    var summary: String {
        var parts = [formatBytes(size), detectedKind.title]
        if let label = volumeLabel { parts.append("“\(label)”") }
        if let w = windows {
            var s = "\(w.architectureTitle) · \(w.installImageName) \(formatBytes(w.installImageSize))"
            if w.needsSplit { s += " — will be split for FAT32" }
            parts.append(s)
        }
        return parts.joined(separator: " · ")
    }
}

struct MountedImage: Sendable {
    let mountPoint: String
    let device: String
}

enum ISOInspector {
    static func attach(_ url: URL) async throws -> MountedImage {
        let result = try await Shell.run(Tools.hdiutil, [
            "attach", "-nobrowse", "-readonly", "-noverify", "-noautofsck", "-plist", url.path
        ])
        guard let plist = try PropertyListSerialization.propertyList(from: result.stdout, options: [], format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw BurnError.message("Could not read hdiutil output.")
        }
        let devices = entities.compactMap { $0["dev-entry"] as? String }
        let wholeDevice = devices.min(by: { $0.count < $1.count }) ?? ""

        guard let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
            if !wholeDevice.isEmpty {
                _ = try? await Shell.run(Tools.hdiutil, ["detach", "-force", wholeDevice], check: false)
            }
            throw BurnError.message("The image has no mountable file system.")
        }
        return MountedImage(mountPoint: mountPoint, device: wholeDevice)
    }

    static func detach(_ image: MountedImage) async {
        let target = image.device.isEmpty ? image.mountPoint : image.device
        let ok = (try? await Shell.run(Tools.hdiutil, ["detach", target], check: false))?.status == 0
        if !ok {
            _ = try? await Shell.run(Tools.hdiutil, ["detach", "-force", target], check: false)
        }
    }

    static func inspect(_ url: URL) async throws -> ImageInfo {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw BurnError.message("The selected file is empty.") }
        let hosts = await DiskManager.hostDisks(of: url)

        // Images macOS can't mount (most Linux hybrid ISOs, .img files) are written raw.
        guard let mounted = try? await attach(url) else {
            return ImageInfo(url: url, size: size, detectedKind: .raw, volumeLabel: nil, windows: nil, hostDisks: hosts)
        }

        let windows = detectWindows(at: mounted.mountPoint)
        let label = URL(fileURLWithPath: mounted.mountPoint).lastPathComponent
        await detach(mounted)

        return ImageInfo(url: url, size: size,
                         detectedKind: windows == nil ? .raw : .windows,
                         volumeLabel: label, windows: windows, hostDisks: hosts)
    }

    /// A Windows installer has sources/boot.wim plus an install image.
    static func detectWindows(at root: String) -> WindowsDetails? {
        let fm = FileManager.default
        let sources = (root as NSString).appendingPathComponent("sources")
        guard fm.fileExists(atPath: (sources as NSString).appendingPathComponent("boot.wim")) else { return nil }

        let efiBoot = (root as NSString).appendingPathComponent("efi/boot")
        let architecture: String
        if fm.fileExists(atPath: (efiBoot as NSString).appendingPathComponent("bootaa64.efi")) {
            architecture = "arm64"
        } else if fm.fileExists(atPath: (efiBoot as NSString).appendingPathComponent("bootx64.efi")) {
            architecture = "amd64"
        } else if fm.fileExists(atPath: (efiBoot as NSString).appendingPathComponent("bootia32.efi")) {
            architecture = "x86"
        } else {
            architecture = "amd64"
        }

        for name in ["install.wim", "install.esd", "install.swm"] {
            let path = (sources as NSString).appendingPathComponent(name)
            if let attrs = try? fm.attributesOfItem(atPath: path) {
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                return WindowsDetails(installImageName: name, installImageSize: size, architecture: architecture)
            }
        }
        return nil
    }
}
