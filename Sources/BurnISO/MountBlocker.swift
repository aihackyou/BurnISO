import Foundation
import DiskArbitration

/// Stops macOS from auto-mounting partitions of the target disk while it is being written
/// and verified. Without it, Finder can mount a partition from the half-written image
/// and modify it (e.g. .fseventsd), which would break verification.
final class MountBlocker: @unchecked Sendable {
    private let session: DASession
    fileprivate let bsdName: String

    init?(bsdName: String) {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return nil }
        self.session = session
        self.bsdName = bsdName

        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskMountApprovalCallback(session, nil, { disk, context in
            guard let context, let cName = DADiskGetBSDName(disk) else { return nil }
            let blocker = Unmanaged<MountBlocker>.fromOpaque(context).takeUnretainedValue()
            let name = String(cString: cName)
            guard name == blocker.bsdName || name.hasPrefix(blocker.bsdName + "s") else { return nil }
            let dissenter = DADissenterCreate(kCFAllocatorDefault,
                                              DAReturn(truncatingIfNeeded: kDAReturnNotPermitted),
                                              "BurnISO is writing to this disk" as CFString)
            return Unmanaged.passRetained(dissenter)
        }, context)

        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    func stop() {
        DASessionUnscheduleFromRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }
}
