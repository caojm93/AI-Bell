// Developer tool only. A dedicated signing identity owns its own Keychain entry.
// Only the verified Sparkle generator receives the seed, through an anonymous pipe.
import CryptoKit
import Foundation
import Security

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

typealias SigningKey = Curve25519.Signing.PrivateKey
let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "cn.growhub.aibell.release",
    kSecAttrAccount as String: "sparkle-ed25519"
]

let args = CommandLine.arguments
if args.count == 2, args[1] == "--initialize" {
    let key = SigningKey()
    var attributes = query
    attributes[kSecAttrLabel as String] = "AI Bell · Sparkle release signing key"
    attributes[kSecValueData as String] = key.rawRepresentation
    let status = SecItemAdd(attributes as CFDictionary, nil)
    guard status == errSecSuccess else { fail("Cannot create signing key (\(status)). Existing keys are never replaced.") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}

guard args.count == 4,
      let info = NSDictionary(contentsOfFile: args[1]),
      info["CFBundleIdentifier"] as? String == "cn.growhub.aibell",
      let version = info["CFBundleShortVersionString"] as? String,
      let expected = info["SUPublicEDKey"] as? String else {
    fail("Expected built Info.plist, generate_appcast and archive directory")
}
let generator = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
let digest = SHA256.hash(data: try Data(contentsOf: generator)).map { String(format: "%02x", $0) }.joined()
// Sparkle 2.11.0, from the checksum-verified SwiftPM artifact.
guard digest == "3338899b79b5f6794614e97ef776e7321ab550ffaf2e53fd483057bc8090ecd4" else {
    fail("Unexpected generate_appcast executable. Check the pinned Sparkle release.")
}

var lookup = query
lookup[kSecReturnData as String] = true
var result: CFTypeRef?
let status = SecItemCopyMatching(lookup as CFDictionary, &result)
guard status == errSecSuccess, let seed = result as? Data else {
    fail("Cannot access the AI Bell release key (\(status)). Use the original signing Mac.")
}
let key = try SigningKey(rawRepresentation: seed)
guard key.publicKey.rawRepresentation.base64EncodedString() == expected else {
    fail("Signing key does not match SUPublicEDKey")
}
let pipe = Pipe()
let process = Process()
process.executableURL = generator
process.arguments = [
    "--ed-key-file", "-", "--maximum-deltas", "0", "--embed-release-notes",
    "--download-url-prefix", "https://github.com/caojm93/AI-Bell/releases/download/v\(version)/", args[3]
]
process.standardInput = pipe
try process.run()
try pipe.fileHandleForWriting.write(contentsOf: seed.base64EncodedData())
try pipe.fileHandleForWriting.close()
process.waitUntilExit()
guard process.terminationStatus == 0 else { fail("Sparkle could not generate the feed") }
