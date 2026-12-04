import Foundation

enum BurnError: LocalizedError {
    case message(String)
    case removableAccessDenied

    var errorDescription: String? {
        switch self {
        case .message(let m):
            return m
        case .removableAccessDenied:
            return "macOS blocked BurnISO from writing to the USB drive. Writing disk images needs Full Disk Access, which macOS never asks for by itself.\n\n1. Click “Open Full Disk Access”.\n2. Turn on BurnISO, or click + and choose BurnISO (it's selected in the Finder window that opens).\n3. Quit and reopen BurnISO, then burn again."
        }
    }
}

enum BurnEvent: Sendable {
    /// A step without measurable progress (formatting, mounting, ejecting…).
    case stage(String)
    /// Byte-level progress for the current step.
    case progress(stage: String, done: Int64, total: Int64, item: String?)
    case log(String)
}

struct BurnEngine: Sendable {
    let image: ImageInfo
    let disk: ExternalDisk
    let kind: ImageKind
    let options: BurnOptions
    let report: @Sendable (BurnEvent) -> Void

    func run() async throws {
        if image.hostDisks.contains(disk.id) {
            throw BurnError.message("The image is stored on \(disk.name). Choose a different target drive.")
        }
        switch kind {
        case .raw:
            try await RawWriter(image: image, disk: disk, options: options, report: report).run()
        case .windows:
            try await WindowsWriter(image: image, disk: disk, options: options, report: report).run()
        }
    }
}

// MARK: - Raw writer: Linux and other hybrid ISOs
//
// The device is opened through authopen (see DiskAuthorizer), the same way Raspberry Pi Imager
// does it. BurnISO then writes and verifies through the returned file descriptor itself.

struct RawWriter: Sendable {
    let image: ImageInfo
    let disk: ExternalDisk
    let options: BurnOptions
    let report: @Sendable (BurnEvent) -> Void

    static let stageWrite = "Writing image"
    static let stageVerify = "Verifying"
    private static let chunkSize = 4 * 1024 * 1024    // a multiple of the 512-byte sector size

    /// Raw-disk I/O must be whole sectors, so a final partial sector is zero-padded.
    private var paddedSize: Int64 { (image.size + 511) / 512 * 512 }

    func run() async throws {
        guard paddedSize <= disk.size else {
            throw BurnError.message("The image (\(formatBytes(image.size))) is larger than the drive (\(formatBytes(disk.size))).")
        }

        // Keep Finder from mounting half-written partitions until we're done.
        let blocker = MountBlocker(bsdName: disk.id)
        defer { blocker?.stop() }

        report(.stage("Unmounting \(disk.name)…"))
        try await Shell.run(Tools.diskutil, ["unmountDisk", "force", disk.devicePath])

        report(.stage("Waiting for administrator approval…"))
        let fd = try await DiskAuthorizer.openForWriting(
            disk.rawDevicePath,
            prompt: "BurnISO needs your password to write to “\(disk.name)”."
        )
        report(.log("Opened \(disk.rawDevicePath) for writing."))

        do {
            try writeImage(to: fd)
            _ = fcntl(fd, F_FULLFSYNC)
            if options.verifyAfterWrite {
                report(.log("Write complete. Reading the drive back to verify…"))
                try verifyImage(on: fd)
                report(.log("Verification passed: the drive matches the image."))
            } else {
                report(.log("Write complete."))
            }
        } catch {
            close(fd)
            throw error
        }
        close(fd)

        if options.ejectWhenDone {
            report(.stage("Ejecting \(disk.name)…"))
            _ = try? await Shell.run(Tools.diskutil, ["eject", disk.devicePath], check: false)
        }
    }

    // MARK: Write

    private func writeImage(to fd: Int32) throws {
        guard lseek(fd, 0, SEEK_SET) == 0 else { throw ioError("seek", 0) }
        let input = try FileHandle(forReadingFrom: image.url)
        defer { try? input.close() }

        let total = paddedSize
        var done: Int64 = 0
        var lastReport = Date.distantPast
        report(.progress(stage: Self.stageWrite, done: 0, total: total, item: nil))

        while done < total {
            try Task.checkCancellation()
            let chunk = try nextChunk(from: input, done: done, total: total)
            try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                var offset = 0
                while offset < raw.count {
                    let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw ioError("write", done + Int64(offset))
                    }
                    offset += n
                }
            }
            done += Int64(chunk.count)
            if Date().timeIntervalSince(lastReport) > 0.25 {
                lastReport = Date()
                report(.progress(stage: Self.stageWrite, done: done, total: total, item: nil))
            }
        }
        report(.progress(stage: Self.stageWrite, done: total, total: total, item: nil))
    }

    // MARK: Verify

    private func verifyImage(on fd: Int32) throws {
        guard lseek(fd, 0, SEEK_SET) == 0 else { throw ioError("seek", 0) }
        let input = try FileHandle(forReadingFrom: image.url)
        defer { try? input.close() }

        let total = paddedSize
        var done: Int64 = 0
        var lastReport = Date.distantPast
        var deviceBuffer = Data(count: Self.chunkSize)
        report(.progress(stage: Self.stageVerify, done: 0, total: total, item: nil))

        while done < total {
            try Task.checkCancellation()
            let expected = try nextChunk(from: input, done: done, total: total)
            let length = expected.count
            try deviceBuffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                var offset = 0
                while offset < length {
                    let n = read(fd, raw.baseAddress! + offset, length - offset)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw ioError("read", done + Int64(offset))
                    }
                    if n == 0 { throw BurnError.message("Verification failed: the drive ended early.") }
                    offset += n
                }
            }
            let matches = deviceBuffer.withUnsafeBytes { dev in
                expected.withUnsafeBytes { exp in memcmp(dev.baseAddress!, exp.baseAddress!, length) == 0 }
            }
            guard matches else {
                throw BurnError.message("Verification failed: the data on the drive doesn't match the image (around \(formatBytes(done))). The USB drive may be faulty or counterfeit. Try another drive.")
            }
            done += Int64(length)
            if Date().timeIntervalSince(lastReport) > 0.25 {
                lastReport = Date()
                report(.progress(stage: Self.stageVerify, done: done, total: total, item: nil))
            }
        }
        report(.progress(stage: Self.stageVerify, done: total, total: total, item: nil))
    }

    // MARK: Helpers

    /// Next chunk of the image, zero-padded at the very end to a whole sector.
    private func nextChunk(from input: FileHandle, done: Int64, total: Int64) throws -> Data {
        let wanted = Int(min(Int64(Self.chunkSize), total - done))
        var chunk: Data = try autoreleasepool { try input.read(upToCount: wanted) ?? Data() }
        if chunk.count < wanted { chunk.append(Data(count: wanted - chunk.count)) }
        return chunk
    }

    private func ioError(_ operation: String, _ offset: Int64) -> BurnError {
        let code = errno
        if code == EPERM { return .removableAccessDenied }
        return .message("Couldn't \(operation) the drive at \(formatBytes(offset)): \(String(cString: strerror(code))). Was it unplugged?")
    }
}

// MARK: - Windows writer: FAT32 + file copy (UEFI boot)

struct WindowsWriter: Sendable {
    let image: ImageInfo
    let disk: ExternalDisk
    let options: BurnOptions
    let report: @Sendable (BurnEvent) -> Void

    static let splitSizeMiB = "3800"
    static let stageWrite = "Writing files"
    static let stageVerify = "Verifying"

    private struct Plan {
        var directories: [String] = []
        var files: [(path: String, size: Int64)] = []
        var copyTotal: Int64 = 0
        var splitWim = false
        var wimSize: Int64 = 0
        var writeTotal: Int64 { copyTotal + (splitWim ? wimSize : 0) }
    }

    func run() async throws {
        guard let win = image.windows else {
            throw BurnError.message("This image doesn't look like a Windows installer (it has no sources/boot.wim or install image). Try “Raw write” mode instead.")
        }

        var wimlib: String?
        if win.needsSplit {
            guard win.installImageName == "install.wim" else {
                throw BurnError.message("\(win.installImageName) is larger than 4 GB and can't be split automatically.")
            }
            guard let tool = Tools.wimlib else {
                throw BurnError.message("This ISO's install.wim is \(formatBytes(win.installImageSize)), which is too big for FAT32, and this copy of BurnISO is missing the wimlib helper that splits it.\n\nReinstall BurnISO from the DMG (developers: build with ./build_app.sh, or brew install wimlib).")
            }
            wimlib = tool
        }

        let label = options.sanitizedLabel
        report(.stage("Formatting \(disk.name) as FAT32 (MBR)…"))
        try await Shell.run(Tools.diskutil, ["eraseDisk", "MS-DOS FAT32", label, "MBR", disk.devicePath])
        var destination = try await DiskManager.dataPartitionMountPoint(of: disk.id, label: label)
        report(.log("Formatted FAT32 “\(label)”, mounted at \(destination)"))
        FileManager.default.createFile(atPath: (destination as NSString).appendingPathComponent(".metadata_never_index"), contents: nil)

        report(.stage("Mounting image…"))
        let mounted = try await ISOInspector.attach(image.url)
        do {
            let plan = try makePlan(source: mounted.mountPoint, win: win, splitWim: wimlib != nil)
            guard plan.writeTotal <= disk.size else {
                throw BurnError.message("The drive is too small: need \(formatBytes(plan.writeTotal)), have \(formatBytes(disk.size)).")
            }

            try await write(plan, from: mounted.mountPoint, to: destination, wimlib: wimlib)

            if options.hasWindowsCustomization {
                try writeAnswerFiles(to: destination, architecture: win.architecture)
            }

            if options.verifyAfterWrite {
                report(.stage("Flushing data, preparing verification…"))
                destination = try await DiskManager.remount(disk.id, label: label)
                try await verify(plan, from: mounted.mountPoint, to: destination, wimlib: wimlib)
                report(.log("Verification passed: all files match the image."))
            }
        } catch {
            await ISOInspector.detach(mounted)
            throw error
        }
        await ISOInspector.detach(mounted)

        report(.stage("Flushing data to the drive…"))
        _ = try? await Shell.run(Tools.sync, [], check: false)
        if options.ejectWhenDone {
            report(.stage("Ejecting \(disk.name)…"))
            _ = try? await Shell.run(Tools.diskutil, ["eject", disk.devicePath], check: false)
        }
    }

    // MARK: Answer files

    static let pantherAnswerFile = "sources/$OEM$/$$/Panther/unattend.xml"
    static let answerFilePaths: Set<String> = ["autounattend.xml", pantherAnswerFile.lowercased()]

    /// Windows Setup only copies a root autounattend.xml into the new installation when it has a
    /// windowsPE section. Without one, the specialize/oobeSystem settings (local account, privacy,
    /// BitLocker) are silently ignored. Setup also copies everything under sources\$OEM$\$$ into
    /// C:\Windows, so putting the file at $OEM$\$$\Panther\unattend.xml lands it exactly where the
    /// later passes look. This is the approach Rufus uses. The root copy is only needed for the
    /// windowsPE settings (the Windows 11 requirements bypass).
    private func writeAnswerFiles(to destination: String, architecture: String) throws {
        let xml = Unattend.xml(options: options, architecture: architecture)
        let fm = FileManager.default

        let panther = (destination as NSString).appendingPathComponent(Self.pantherAnswerFile)
        try fm.createDirectory(atPath: (panther as NSString).deletingLastPathComponent,
                               withIntermediateDirectories: true)
        try xml.write(toFile: panther, atomically: false, encoding: .utf8)
        report(.log("Added \(Self.pantherAnswerFile.replacingOccurrences(of: "/", with: "\\")) with your Windows setup options."))

        if Unattend.hasWindowsPESettings(options) {
            try xml.write(toFile: (destination as NSString).appendingPathComponent("autounattend.xml"),
                          atomically: false, encoding: .utf8)
            report(.log("Added autounattend.xml (setup-time options)."))
        }
    }

    // MARK: Plan

    private func makePlan(source: String, win: WindowsDetails, splitWim: Bool) throws -> Plan {
        guard let enumerator = FileManager.default.enumerator(atPath: source) else {
            throw BurnError.message("Could not read the mounted image.")
        }
        let wimPath = "sources/\(win.installImageName)"
        var plan = Plan()
        plan.splitWim = splitWim
        plan.wimSize = splitWim ? win.installImageSize : 0

        while let relative = enumerator.nextObject() as? String {
            let attrs = enumerator.fileAttributes ?? [:]
            let type = attrs[.type] as? FileAttributeType
            if type == .typeDirectory {
                plan.directories.append(relative)
            } else if type == .typeRegular {
                if splitWim && relative.lowercased() == wimPath { continue }
                // Our own answer files replace any that ship on the ISO.
                if options.hasWindowsCustomization && Self.answerFilePaths.contains(relative.lowercased()) { continue }
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                if size > fat32MaxFileSize {
                    throw BurnError.message("\(relative) is \(formatBytes(size)), too large for FAT32.")
                }
                plan.files.append((relative, size))
                plan.copyTotal += size
            }
        }
        return plan
    }

    // MARK: Write

    private func write(_ plan: Plan, from source: String, to destination: String, wimlib: String?) async throws {
        let fm = FileManager.default
        for dir in plan.directories {
            try fm.createDirectory(atPath: (destination as NSString).appendingPathComponent(dir),
                                   withIntermediateDirectories: true)
        }

        let total = max(plan.writeTotal, 1)
        var done: Int64 = 0
        var lastReport = Date.distantPast
        report(.progress(stage: Self.stageWrite, done: 0, total: total, item: nil))

        for file in plan.files {
            try Task.checkCancellation()
            let src = (source as NSString).appendingPathComponent(file.path)
            let dst = (destination as NSString).appendingPathComponent(file.path)
            try copyFile(src, to: dst) { n in
                done += Int64(n)
                if Date().timeIntervalSince(lastReport) > 0.25 {
                    lastReport = Date()
                    report(.progress(stage: Self.stageWrite, done: done, total: total, item: file.path))
                }
            }
        }
        report(.progress(stage: Self.stageWrite, done: done, total: total, item: nil))
        report(.log("Copied \(plan.files.count) files (\(formatBytes(plan.copyTotal)))."))

        guard plan.splitWim, let wimlib else { return }
        try Task.checkCancellation()
        report(.log("Splitting install.wim into FAT32-sized parts (wimlib-imagex split … \(Self.splitSizeMiB) MiB)…"))

        let srcWim = (source as NSString).appendingPathComponent("sources/install.wim")
        let dstSwm = (destination as NSString).appendingPathComponent("sources/install.swm")
        let copied = done
        let wimSize = plan.wimSize
        let sink = self.report
        let status = try await Shell.stream(wimlib, ["split", srcWim, dstSwm, Self.splitSizeMiB]) { chunk in
            if let pct = WindowsWriter.lastPercent(in: chunk) {
                let bytes = copied + Int64(Double(wimSize) * Double(pct) / 100)
                sink(.progress(stage: WindowsWriter.stageWrite, done: bytes, total: total, item: "sources/install.wim → install.swm"))
            }
            WindowsWriter.forwardLog(chunk, to: sink)
        }
        try Task.checkCancellation()
        guard status == 0 else {
            throw BurnError.message("wimlib-imagex split failed (exit \(status)). See the log for details.")
        }
        report(.progress(stage: Self.stageWrite, done: total, total: total, item: nil))
    }

    // MARK: Verify

    private func verify(_ plan: Plan, from source: String, to destination: String, wimlib: String?) async throws {
        let total = max(plan.writeTotal, 1)
        var done: Int64 = 0
        var lastReport = Date.distantPast
        report(.progress(stage: Self.stageVerify, done: 0, total: total, item: nil))

        for file in plan.files {
            try Task.checkCancellation()
            let src = (source as NSString).appendingPathComponent(file.path)
            let dst = (destination as NSString).appendingPathComponent(file.path)
            try compareFiles(src, dst, displayName: file.path) { n in
                done += Int64(n)
                if Date().timeIntervalSince(lastReport) > 0.25 {
                    lastReport = Date()
                    report(.progress(stage: Self.stageVerify, done: done, total: total, item: file.path))
                }
            }
        }

        guard plan.splitWim, let wimlib else { return }
        // The split parts differ byte-wise from install.wim by design, so check their integrity instead.
        let swm = (destination as NSString).appendingPathComponent("sources/install.swm")
        let swmGlob = (destination as NSString).appendingPathComponent("sources/install*.swm")
        let copied = done
        let wimSize = plan.wimSize
        let sink = self.report
        let status = try await Shell.stream(wimlib, ["verify", swm, "--ref=\(swmGlob)"]) { chunk in
            if let pct = WindowsWriter.lastPercent(in: chunk) {
                let bytes = copied + Int64(Double(wimSize) * Double(pct) / 100)
                sink(.progress(stage: WindowsWriter.stageVerify, done: bytes, total: total, item: "sources/install*.swm"))
            }
            WindowsWriter.forwardLog(chunk, to: sink)
        }
        try Task.checkCancellation()
        guard status == 0 else {
            throw BurnError.message("Verification failed: the split install.swm files are damaged (wimlib exit \(status)). The USB drive may be faulty.")
        }
        report(.progress(stage: Self.stageVerify, done: total, total: total, item: nil))
    }

    // MARK: File helpers

    private func copyFile(_ source: String, to destination: String, onBytes: (Int) -> Void) throws {
        guard let input = FileHandle(forReadingAtPath: source) else {
            throw BurnError.message("Can't read \(source)")
        }
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination, contents: nil),
              let output = FileHandle(forWritingAtPath: destination) else {
            throw BurnError.message("Can't write \(destination)")
        }
        defer { try? output.close() }

        // Let macOS cache and batch the writes (much faster, especially for the thousands of
        // small files at the start of a Windows ISO), but flush big files every 128 MB, so the
        // progress bar and time remaining can't run far ahead of what's really on the stick.
        let flushEvery = 128 * 1024 * 1024
        var unflushed = 0
        while true {
            try Task.checkCancellation()
            let finished: Bool = try autoreleasepool {
                guard let chunk = try input.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty else { return true }
                try output.write(contentsOf: chunk)
                unflushed += chunk.count
                if unflushed >= flushEvery {
                    _ = fsync(output.fileDescriptor)
                    unflushed = 0
                }
                onBytes(chunk.count)
                return false
            }
            if finished { break }
        }
    }

    private func compareFiles(_ a: String, _ b: String, displayName: String, onBytes: (Int) -> Void) throws {
        guard let original = FileHandle(forReadingAtPath: a) else { throw BurnError.message("Can't read \(a)") }
        defer { try? original.close() }
        guard let copy = FileHandle(forReadingAtPath: b) else {
            throw BurnError.message("Verification failed: \(displayName) is missing on the drive.")
        }
        defer { try? copy.close() }
        _ = fcntl(copy.fileDescriptor, F_NOCACHE, 1)

        while true {
            try Task.checkCancellation()
            let finished: Bool = try autoreleasepool {
                let x = try original.read(upToCount: 8 * 1024 * 1024) ?? Data()
                let y = try copy.read(upToCount: 8 * 1024 * 1024) ?? Data()
                guard x == y else {
                    throw BurnError.message("Verification failed: \(displayName) on the drive doesn't match the image. The USB drive may be faulty or counterfeit.")
                }
                if x.isEmpty { return true }
                onBytes(x.count)
                return false
            }
            if finished { break }
        }
    }

    /// Finds the last "NN%" in a chunk of wimlib output.
    static func lastPercent(in text: String) -> Int? {
        guard let idx = text.lastIndex(of: "%") else { return nil }
        var digits = ""
        var i = idx
        while i > text.startIndex {
            i = text.index(before: i)
            if text[i].isNumber { digits.insert(text[i], at: digits.startIndex) } else { break }
        }
        return Int(digits).map { min($0, 100) }
    }

    static func forwardLog(_ chunk: String, to sink: @Sendable (BurnEvent) -> Void) {
        for line in chunk.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        where !line.contains("%") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
            sink(.log(String(line)))
        }
    }
}

// MARK: - Quoting

func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func appleScriptQuote(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}
