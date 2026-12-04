import Foundation

struct ExternalDisk: Identifiable, Hashable, Sendable {
    let id: String          // e.g. "disk4"
    let name: String        // media name, e.g. "SanDisk Ultra"
    let size: Int64
    let bus: String
    let volumes: [String]

    var devicePath: String { "/dev/\(id)" }
    var rawDevicePath: String { "/dev/r\(id)" }

    var displayName: String {
        var text = "\(name) — \(formatBytes(size)) (\(id))"
        if !volumes.isEmpty { text += " · " + volumes.joined(separator: ", ") }
        return text
    }
}

enum DiskManager {
    static func plist(_ args: [String]) async throws -> [String: Any] {
        let result = try await Shell.run(Tools.diskutil, args)
        guard let dict = try PropertyListSerialization.propertyList(from: result.stdout, options: [], format: nil) as? [String: Any] else {
            throw BurnError.message("Unexpected output from diskutil \(args.first ?? "")")
        }
        return dict
    }

    /// Physical external disks only. Internal drives and disk images are never listed.
    static func listExternalDisks() async throws -> [ExternalDisk] {
        let list = try await plist(["list", "-plist", "external", "physical"])
        let wholeDisks = list["WholeDisks"] as? [String] ?? []
        let all = list["AllDisksAndPartitions"] as? [[String: Any]] ?? []

        var disks: [ExternalDisk] = []
        for id in wholeDisks {
            guard let info = try? await plist(["info", "-plist", id]) else { continue }
            if (info["Internal"] as? Bool) == true { continue }
            if (info["VirtualOrPhysical"] as? String) == "Virtual" { continue }
            if (info["BusProtocol"] as? String) == "Disk Image" { continue }

            let size = (info["TotalSize"] as? NSNumber)?.int64Value
                ?? (info["Size"] as? NSNumber)?.int64Value ?? 0
            let name = (info["MediaName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "External disk"
            let bus = info["BusProtocol"] as? String ?? ""

            var volumes: [String] = []
            if let entry = all.first(where: { ($0["DeviceIdentifier"] as? String) == id }) {
                if let v = entry["VolumeName"] as? String, !v.isEmpty { volumes.append(v) }
                for part in entry["Partitions"] as? [[String: Any]] ?? [] {
                    if let v = part["VolumeName"] as? String, !v.isEmpty { volumes.append(v) }
                }
            }
            disks.append(ExternalDisk(id: id, name: name, size: size, bus: bus, volumes: volumes))
        }
        return disks
    }

    /// Whole-disk identifiers that back the volume containing `url`, so we never offer
    /// to erase the drive the ISO itself lives on.
    static func hostDisks(of url: URL) async -> Set<String> {
        guard let volume = try? url.resourceValues(forKeys: [.volumeURLKey]).volume,
              let info = try? await plist(["info", "-plist", volume.path]) else { return [] }
        var ids: Set<String> = []
        if let parent = info["ParentWholeDisk"] as? String { ids.insert(parent) }
        for store in info["APFSPhysicalStores"] as? [[String: Any]] ?? [] {
            if let s = store["APFSPhysicalStore"] as? String { ids.insert(wholeDisk(of: s)) }
        }
        return ids
    }

    /// "disk4s2" -> "disk4"
    static func wholeDisk(of identifier: String) -> String {
        guard let range = identifier.range(of: #"^disk\d+"#, options: .regularExpression) else { return identifier }
        return String(identifier[range])
    }

    /// Mount point of the data partition on `diskID` (the one named `label`, else the last one),
    /// mounting it if needed.
    static func dataPartitionMountPoint(of diskID: String, label: String) async throws -> String {
        for _ in 0..<30 {
            if let list = try? await plist(["list", "-plist", diskID]),
               let entry = (list["AllDisksAndPartitions"] as? [[String: Any]])?.first,
               let partitions = entry["Partitions"] as? [[String: Any]], !partitions.isEmpty {
                let part = partitions.first(where: { ($0["VolumeName"] as? String) == label }) ?? partitions.last!
                if let partID = part["DeviceIdentifier"] as? String {
                    if let info = try? await plist(["info", "-plist", partID]),
                       let mp = info["MountPoint"] as? String, !mp.isEmpty {
                        return mp
                    }
                    _ = try? await Shell.run(Tools.diskutil, ["mount", partID], check: false)
                }
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw BurnError.message("The USB partition did not mount.")
    }

    /// Unmounts and remounts the disk so later reads come from the drive, not the file cache.
    static func remount(_ diskID: String, label: String) async throws -> String {
        _ = try? await Shell.run(Tools.sync, [], check: false)
        try await Shell.run(Tools.diskutil, ["unmountDisk", "/dev/\(diskID)"])
        _ = try? await Shell.run(Tools.diskutil, ["mountDisk", "/dev/\(diskID)"], check: false)
        return try await dataPartitionMountPoint(of: diskID, label: label)
    }
}
