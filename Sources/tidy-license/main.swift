import CryptoKit
import Foundation
import TidyCore

// Seller tool. Never ship this binary or the private key.
//   swift run tidy-license generate-keys <private-key-file>
//   swift run tidy-license issue <private-key-file> "<name>" <email> [days]
//   swift run tidy-license verify <public-key-base64> "<license key>"

func fail(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }
let a = CommandLine.arguments
guard a.count >= 2 else { fail("usage: generate-keys <file> | issue <file> <name> <email> [days] | verify <pub> <key>") }

switch a[1] {
case "generate-keys":
    guard a.count == 3 else { fail("generate-keys <private-key-file>") }
    let path = a[2]
    guard !FileManager.default.fileExists(atPath: path) else { fail("\(path) already exists; refusing to overwrite a key.") }
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.base64EncodedString().write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o600)
    print("Private key saved to \(path). Back it up; keep it secret.")
    print("Public key (put in LicenseStore.publicKeyBase64):")
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "issue":
    guard a.count >= 5, let raw = (try? String(contentsOfFile: a[2], encoding: .utf8)).flatMap({ Data(base64Encoded: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("issue <private-key-file> <name> <email> [days]") }
    let days = a.count > 5 ? Int(a[5]) : nil
    let payload = LicensePayload(name: a[3], email: a[4], expires: days.map { Date().addingTimeInterval(Double($0) * 86_400) })
    print(try LicenseCodec.issue(payload, privateKey: key))
case "verify":
    guard a.count == 4, let raw = Data(base64Encoded: a[2]), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { fail("verify <public-key-base64> <key>") }
    do { let p = try LicenseCodec.verify(a[3], publicKey: pub); print("valid:", p.name, p.email, p.edition, p.expires.map { "\($0)" } ?? "no expiry") }
    catch { fail("invalid: \(error)") }
default: fail("unknown command")
}
