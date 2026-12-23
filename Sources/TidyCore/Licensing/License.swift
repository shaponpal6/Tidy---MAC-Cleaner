import CryptoKit
import Foundation

/// What a license says. Signed by the seller's private key; the app holds only
/// the public key, so a license cannot be forged without that private key.
public struct LicensePayload: Codable, Sendable, Equatable {
    public var name: String
    public var email: String
    public var edition: String       // "pro"
    public var issued: Date
    /// nil = does not expire.
    public var expires: Date?
    public init(name: String, email: String, edition: String = "pro", issued: Date = Date(), expires: Date? = nil) {
        self.name = name; self.email = email; self.edition = edition; self.issued = issued; self.expires = expires
    }
}

public enum LicenseError: Error, Equatable, CustomStringConvertible {
    case malformed, badSignature, expired
    public var description: String {
        switch self {
        case .malformed: "This does not look like a Tidy license key.".tr
        case .badSignature: "This license key is not valid.".tr
        case .expired: "This license has expired.".tr
        }
    }
}

/// Key format: `TIDY-` + base64url(payload JSON) + `.` + base64url(signature).
public enum LicenseCodec {
    public static let prefix = "TIDY-"

    static func b64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func unb64(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    /// Used by the seller's tool only; the app never holds a private key.
    public static func issue(_ payload: LicensePayload, privateKey: Curve25519.Signing.PrivateKey) throws -> String {
        let body = try encoder.encode(payload)
        let sig = try privateKey.signature(for: body)
        return prefix + b64(body) + "." + b64(sig)
    }

    public static func verify(_ key: String, publicKey: Curve25519.Signing.PublicKey, now: Date = Date()) throws -> LicensePayload {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix) else { throw LicenseError.malformed }
        let parts = trimmed.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let body = unb64(String(parts[0])), let sig = unb64(String(parts[1])) else { throw LicenseError.malformed }
        guard publicKey.isValidSignature(sig, for: body) else { throw LicenseError.badSignature }
        guard let payload = try? decoder.decode(LicensePayload.self, from: body) else { throw LicenseError.malformed }
        if let expires = payload.expires, expires < now { throw LicenseError.expired }
        return payload
    }
}

public enum LicenseState: Equatable, Sendable {
    case licensed(LicensePayload)
    case trial(daysLeft: Int)
    case trialEnded
}

/// Stores the key and the trial start in Application Support/Tidy.
public struct LicenseStore: Sendable {
    /// The seller's PUBLIC key (raw, base64). The private half lives only with
    /// the seller (see Scripts/license-tool). Replace before shipping.
    public static let publicKeyBase64 = "i1EL5KLiOTXN5U4E99yovRVBVSlNdC3Qq1oRRC5VtYA="
    public static let trialDays = 14

    let keyFile: URL
    let trialFile: URL
    let publicKey: Curve25519.Signing.PublicKey?
    /// A second copy of the trial start in the app's preferences, so removing
    /// Tidy's folder alone does not start a new trial. nil in sandboxes.
    let preferencesSuite: String?
    static let trialKey = "trialStarted"

    public init(env: TidyEnvironment, publicKeyBase64: String = LicenseStore.publicKeyBase64,
                preferencesSuite: String? = nil) {
        self.preferencesSuite = preferencesSuite ?? (env.isLive ? "app.tidy.state" : nil)
        keyFile = env.supportDirectory.appendingPathComponent("license.txt")
        trialFile = env.supportDirectory.appendingPathComponent("trial-start.txt")
        publicKey = Data(base64Encoded: publicKeyBase64).flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
    }

    public func state(now: Date = Date()) -> LicenseState {
        if let publicKey, let key = try? String(contentsOf: keyFile, encoding: .utf8),
           let payload = try? LicenseCodec.verify(key, publicKey: publicKey, now: now) {
            return .licensed(payload)
        }
        let start = trialStart(now: now)
        let used = Calendar.current.dateComponents([.day], from: start, to: now).day ?? 0
        let left = Self.trialDays - max(0, used)
        return left > 0 ? .trial(daysLeft: left) : .trialEnded
    }

    @discardableResult
    public func activate(_ key: String, now: Date = Date()) throws -> LicensePayload {
        guard let publicKey else { throw LicenseError.badSignature }
        let payload = try LicenseCodec.verify(key, publicKey: publicKey, now: now)
        try FileManager.default.createDirectory(at: keyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try key.trimmingCharacters(in: .whitespacesAndNewlines).write(to: keyFile, atomically: true, encoding: .utf8)
        return payload
    }

    public func deactivate() { try? FileManager.default.removeItem(at: keyFile) }

    /// The first run starts the trial. This is a courtesy trial, not strong
    /// protection: a determined person can still reset it. The earliest of the
    /// two saved dates counts.
    func trialStart(now: Date) -> Date {
        let format = ISO8601DateFormatter()
        let fromFile = (try? String(contentsOf: trialFile, encoding: .utf8))
            .flatMap { format.date(from: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let preferences = preferencesSuite.flatMap { UserDefaults(suiteName: $0) }
        let fromPreferences = preferences?.string(forKey: Self.trialKey).flatMap { format.date(from: $0) }
        let start = [fromFile, fromPreferences].compactMap { $0 }.min() ?? now
        let text = format.string(from: start)
        if fromFile != start {
            try? FileManager.default.createDirectory(at: trialFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: trialFile, atomically: true, encoding: .utf8)
        }
        if fromPreferences != start { preferences?.set(text, forKey: Self.trialKey) }
        return start
    }
}

/// Set by the app from the license state. When locked, every removal is
/// refused (Practice mode, scans and Restore stay free). The check lives in
/// `Cleaner` and `AdminRunner`, the only code that removes things, so no
/// screen can forget it.
public enum CleanGate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var locked = false
    public static let reason = "Free trial ended. Activate a license to clean. Scanning stays free."

    public static var isLocked: Bool { lock.lock(); defer { lock.unlock() }; return locked }
    public static func set(locked value: Bool) { lock.lock(); locked = value; lock.unlock() }
}
