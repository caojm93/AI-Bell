#!/usr/bin/env swift
import Foundation
import CryptoKit

// Only the public key embedded in the release is needed to verify a download.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 4 else { fail("Expected Info.plist, appcast.xml and the update ZIP") }
guard let info = NSDictionary(contentsOfFile: args[1]),
      let keyString = info["SUPublicEDKey"] as? String,
      let keyData = Data(base64Encoded: keyString),
      let version = info["CFBundleShortVersionString"] as? String,
      let build = info["CFBundleVersion"] as? String,
      let identifier = info["CFBundleIdentifier"] as? String else { fail("Missing update configuration") }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
let feed = try Data(contentsOf: URL(fileURLWithPath: args[2]))
let marker = Data("<!-- sparkle-signatures:\n".utf8)
guard let block = feed.range(of: marker, options: .backwards),
      let trailer = String(data: feed[block.upperBound...], encoding: .utf8) else { fail("Unsigned feed") }
let signed = feed[..<block.lowerBound]
let lines = trailer.split(separator: "\n")
guard lines.count == 3, lines[2] == "-->", lines[1] == "length: \(signed.count)",
      lines[0].hasPrefix("edSignature: "),
      let signature = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))),
      key.isValidSignature(signature, for: signed) else { fail("Invalid feed signature") }

let xml = try XMLDocument(data: signed, options: .nodeLoadExternalEntitiesNever)
func value(_ xpath: String) throws -> String {
    let nodes = try xml.nodes(forXPath: xpath)
    guard nodes.count == 1, let text = nodes.first?.stringValue else { fail("Missing or duplicate \(xpath)") }
    return text
}
let archive = try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe)
guard try value("//*[local-name()='bundleIdentifier']") == identifier,
      try value("//item/*[local-name()='version']") == build,
      try value("//item/*[local-name()='shortVersionString']") == version,
      try value("//item/enclosure/@url") == "https://github.com/caojm93/AI-Bell/releases/download/v\(version)/AI-Bell.zip",
      try value("//item/enclosure/@length") == String(archive.count),
      let archiveSignature = Data(base64Encoded: try value("//item/enclosure/@*[local-name()='edSignature']")),
      key.isValidSignature(archiveSignature, for: archive) else { fail("Update metadata or ZIP signature mismatch") }
print("Verified signed appcast and update ZIP for \(identifier) \(version) (\(build))")
