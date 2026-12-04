import Foundation
import Security

/// Opens a raw disk device for writing the way Apple intends for apps: through /usr/libexec/authopen.
///
/// 1. BurnISO asks for admin rights for the specific right "sys.openfile.readwrite.<device>"
///    (macOS shows the password dialog with our own prompt text).
/// 2. authopen is launched as a child of BurnISO, so it inherits BurnISO's Full Disk Access.
///    It receives the authorization through stdin (-extauth), opens the device, and passes the
///    open file descriptor back over a Unix socket (-stdoutpipe).
/// 3. BurnISO writes and verifies through that descriptor itself. No root shell script is needed.
enum DiskAuthorizer {
    static func openForWriting(_ devicePath: String, prompt: String) async throws -> Int32 {
        try await Task.detached(priority: .userInitiated) {
            try openBlocking(devicePath, prompt: prompt)
        }.value
    }

    private static func openBlocking(_ devicePath: String, prompt: String) throws -> Int32 {
        let (authRef, externalForm) = try authorize(right: "sys.openfile.readwrite.\(devicePath)", prompt: prompt)
        defer { AuthorizationFree(authRef, []) }

        var sockets: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else {
            throw BurnError.message("Couldn't create a socket: \(String(cString: strerror(errno)))")
        }
        let ours = sockets[0]
        let theirs = sockets[1]
        defer { close(ours) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/libexec/authopen")
        process.arguments = ["-stdoutpipe", "-extauth", "-o", String(O_RDWR), devicePath]
        let input = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle(fileDescriptor: theirs, closeOnDealloc: false)
        process.standardError = errors

        do {
            try process.run()
        } catch {
            close(theirs)
            throw error
        }
        // Close our copy of authopen's end, so we see EOF if it exits without sending anything.
        close(theirs)

        input.fileHandleForWriting.write(externalForm)
        try? input.fileHandleForWriting.close()

        let received = receiveFileDescriptor(from: ours)
        process.waitUntilExit()
        let errorText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let fd = received, process.terminationStatus == 0 { return fd }
        if let fd = received { close(fd) }
        if errorText.localizedCaseInsensitiveContains("not permitted") {
            throw BurnError.removableAccessDenied
        }
        throw BurnError.message("macOS refused to open \(devicePath) for writing (authopen exit \(process.terminationStatus))" +
                                (errorText.isEmpty ? "." : ": \(errorText)"))
    }

    /// Shows the admin password dialog for `right` and returns the authorization in external form.
    private static func authorize(right: String, prompt: String) throws -> (AuthorizationRef, Data) {
        var authRefOut: AuthorizationRef?
        var status = AuthorizationCreate(nil, nil, [], &authRefOut)
        guard status == errAuthorizationSuccess, let authRef = authRefOut else {
            throw BurnError.message("Couldn't start authorization (\(status)).")
        }

        let rightName = strdup(right)!
        let promptKey = strdup("prompt")!          // kAuthorizationEnvironmentPrompt
        let promptText = strdup(prompt)!
        defer { free(rightName); free(promptKey); free(promptText) }

        var rightItem = AuthorizationItem(name: UnsafePointer(rightName), valueLength: 0, value: nil, flags: 0)
        var promptItem = AuthorizationItem(name: UnsafePointer(promptKey), valueLength: strlen(promptText),
                                           value: UnsafeMutableRawPointer(promptText), flags: 0)
        status = withUnsafeMutablePointer(to: &rightItem) { rightPtr in
            withUnsafeMutablePointer(to: &promptItem) { promptPtr in
                var rights = AuthorizationRights(count: 1, items: rightPtr)
                var environment = AuthorizationEnvironment(count: 1, items: promptPtr)
                return AuthorizationCopyRights(authRef, &rights, &environment,
                                               [.interactionAllowed, .extendRights, .preAuthorize], nil)
            }
        }

        if Int(status) == Int(errAuthorizationCanceled) {
            AuthorizationFree(authRef, [])
            throw CancellationError()
        }
        guard status == errAuthorizationSuccess else {
            AuthorizationFree(authRef, [])
            if Int(status) == Int(errAuthorizationDenied) {
                throw BurnError.message("Administrator authorization was denied. An administrator account's password is needed to write to the drive.")
            }
            throw BurnError.message("Authorization failed (\(status)).")
        }

        var external = AuthorizationExternalForm()
        status = AuthorizationMakeExternalForm(authRef, &external)
        guard status == errAuthorizationSuccess else {
            AuthorizationFree(authRef, [])
            throw BurnError.message("Couldn't prepare the authorization (\(status)).")
        }
        let data = withUnsafeBytes(of: &external) { Data($0) }
        return (authRef, data)
    }

    /// Receives a file descriptor sent with SCM_RIGHTS over a Unix socket.
    private static func receiveFileDescriptor(from socket: Int32) -> Int32? {
        let controlLength = 64
        let control = UnsafeMutableRawPointer.allocate(byteCount: controlLength, alignment: 8)
        defer { control.deallocate() }
        control.initializeMemory(as: UInt8.self, repeating: 0, count: controlLength)

        var payload = [UInt8](repeating: 0, count: 256)
        return payload.withUnsafeMutableBytes { payloadBytes -> Int32? in
            var iov = iovec(iov_base: payloadBytes.baseAddress, iov_len: payloadBytes.count)
            return withUnsafeMutablePointer(to: &iov) { iovPtr -> Int32? in
                var message = msghdr()
                message.msg_iov = iovPtr
                message.msg_iovlen = 1
                message.msg_control = control
                message.msg_controllen = socklen_t(controlLength)

                var count: Int
                repeat { count = recvmsg(socket, &message, 0) } while count < 0 && errno == EINTR
                guard count >= 0,
                      message.msg_controllen >= socklen_t(MemoryLayout<cmsghdr>.size) else { return nil }

                let header = control.load(as: cmsghdr.self)
                guard header.cmsg_level == SOL_SOCKET, header.cmsg_type == SCM_RIGHTS else { return nil }
                // CMSG_DATA: the payload follows the header, aligned to 4 bytes on Darwin.
                let dataOffset = (MemoryLayout<cmsghdr>.size + 3) & ~3
                return control.load(fromByteOffset: dataOffset, as: Int32.self)
            }
        }
    }
}
