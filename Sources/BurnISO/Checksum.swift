import Foundation
import CryptoKit

enum ChecksumAlgorithm: String, Sendable {
    case md5 = "MD5"
    case sha1 = "SHA-1"
    case sha256 = "SHA-256"

    /// Guesses the algorithm from the length of a pasted hex checksum (defaults to SHA-256).
    static func detect(from expected: String) -> ChecksumAlgorithm {
        switch normalize(expected).count {
        case 32: return .md5
        case 40: return .sha1
        default: return .sha256
        }
    }

    /// Lowercase hex digits only, so pasted values with spaces, "SHA256:" prefixes or file names still match.
    static func normalize(_ s: String) -> String {
        let lower = s.lowercased()
        // Take the longest run of hex characters (e.g. "abc123…  ubuntu.iso" -> "abc123…").
        let runs = lower.split(whereSeparator: { !$0.isHexDigit })
        return String(runs.max(by: { $0.count < $1.count }) ?? "")
    }
}

enum Checksum {
    static func compute(_ url: URL,
                        algorithm: ChecksumAlgorithm,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            switch algorithm {
            case .md5: return try Checksum.digest(Insecure.MD5.self, url, progress)
            case .sha1: return try Checksum.digest(Insecure.SHA1.self, url, progress)
            case .sha256: return try Checksum.digest(SHA256.self, url, progress)
            }
        }.value
    }

    private static func digest<H: HashFunction>(_ type: H.Type,
                                                 _ url: URL,
                                                 _ progress: @Sendable (Double) -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let total = max((attrs?[.size] as? NSNumber)?.int64Value ?? 1, 1)

        var hasher = H()
        var done: Int64 = 0
        var lastReport = Date.distantPast
        while true {
            try Task.checkCancellation()
            let finished: Bool = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty else { return true }
                hasher.update(data: chunk)
                done += Int64(chunk.count)
                return false
            }
            if finished { break }
            if Date().timeIntervalSince(lastReport) > 0.2 {
                lastReport = Date()
                progress(Double(done) / Double(total))
            }
        }
        progress(1)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
