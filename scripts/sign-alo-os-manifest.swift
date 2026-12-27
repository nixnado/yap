// Signs a release of alo os: the watch manager installs nothing whose list of checksums has no such signature.
//
//   swift scripts/sign-alo-os-manifest.swift ~/projects/alo-os/dist/alo-os-0.2.0/SHA256SUMS
//
// Checks every file the list names, writes SHA256SUMS.sig next to it, and checks that with the key in the app. Upload
// both with the .pbz files. The signature is Ed25519 (RFC 8032) over the exact bytes of SHA256SUMS: 64 bytes, raw.
//
//   swift scripts/sign-alo-os-manifest.swift --new-key      makes the key, once, and prints its public half
//   swift scripts/sign-alo-os-manifest.swift --public-key   prints the public half
//
// The private key is 32 raw bytes in ~/.alo-signing/alo-os-ed25519.key, for its owner alone (0600). It is never
// printed, and never overwritten. Whoever has it can put firmware on every watch. Without it no release can be signed
// that the apps out there take: keep a copy offline.

import CryptoKit
import Foundation

struct Problem: Error { let text: String }

let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".alo-signing", isDirectory: true)
let keyFile = folder.appendingPathComponent("alo-os-ed25519.key")
let appSource = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("ios/YapCore/Sources/YapWatch/AloReleaseKey.swift")

func hex(_ data: some Sequence<UInt8>) -> String { data.map { String(format: "%02x", $0) }.joined() }

func mode(_ url: URL) throws -> mode_t {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { throw Problem(text: "There is no \(url.path). Make one with --new-key.") }
    guard info.st_uid == getuid() else { throw Problem(text: "\(url.path) belongs to somebody else.") }
    return info.st_mode
}

func readKey() throws -> Curve25519.Signing.PrivateKey {
    let found = try mode(keyFile)
    guard found & S_IFMT == S_IFREG, found & 0o777 == 0o600 else { throw Problem(text: "\(keyFile.path) has to be a file with mode 0600.") }
    guard let data = try? Data(contentsOf: keyFile), data.count == 32, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
    else { throw Problem(text: "\(keyFile.path) is no Ed25519 key.") }
    return key
}

func makeKey() throws -> Curve25519.Signing.PrivateKey {
    if mkdir(folder.path, 0o700) != 0, errno != EEXIST { throw Problem(text: "Cannot make \(folder.path).") }
    let found = try mode(folder)
    guard found & S_IFMT == S_IFDIR, found & 0o077 == 0 else { throw Problem(text: "\(folder.path) has to be a folder with mode 0700.") }
    let key = Curve25519.Signing.PrivateKey()
    // Fails when there is one already.
    let file = open(keyFile.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard file >= 0 else { throw Problem(text: "\(keyFile.path) is there already, or cannot be written. Nothing was changed.") }
    defer { close(file) }
    let written = key.rawRepresentation.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
    guard written == 32, fsync(file) == 0 else { throw Problem(text: "\(keyFile.path) could not be written.") }
    return key
}

/// The key that the app checks with, out of its source.
func keyInApp() throws -> Curve25519.Signing.PublicKey {
    let source = try String(contentsOf: appSource, encoding: .utf8)
    guard let found = source.firstMatch(of: #/"([0-9a-f]{64})"/#) else { throw Problem(text: "No key in \(appSource.path).") }
    let digits = Array(found.1), bytes = stride(from: 0, to: 64, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
    return try Curve25519.Signing.PublicKey(rawRepresentation: Data(bytes))
}

/// Every file on the list has to be there and add up. Returns how many there are.
func check(_ sums: Data, in folder: URL) throws -> Int {
    guard let text = String(data: sums, encoding: .utf8) else { throw Problem(text: "The list is not text.") }
    var count = 0
    for line in text.split(separator: "\n") {
        guard let parts = line.wholeMatch(of: #/([0-9a-f]{64}) [ *]([A-Za-z0-9._/-]+)/#), !parts.2.contains(".."), !parts.2.hasPrefix("/")
        else { throw Problem(text: "Not a line of a checksum list: \(line)") }
        guard let file = try? Data(contentsOf: folder.appendingPathComponent(String(parts.2)), options: .mappedIfSafe)
        else { throw Problem(text: "\(parts.2) is on the list and not there.") }
        guard hex(SHA256.hash(data: file)) == parts.1 else { throw Problem(text: "\(parts.2) does not add up.") }
        count += 1
    }
    guard count > 0 else { throw Problem(text: "The list is empty.") }
    return count
}

func sign(_ list: URL) throws {
    guard list.lastPathComponent == "SHA256SUMS" else { throw Problem(text: "Name the SHA256SUMS of a release.") }
    guard let sums = try? Data(contentsOf: list) else { throw Problem(text: "Cannot read \(list.path).") }
    let count = try check(sums, in: list.deletingLastPathComponent())
    let key = try readKey(), inApp = try keyInApp()
    guard key.publicKey.rawRepresentation == inApp.rawRepresentation else { throw Problem(text: "The app checks with another key than this one. Nothing was signed.") }
    let target = list.appendingPathExtension("sig")
    try key.signature(for: sums).write(to: target, options: .atomic)
    let written = try Data(contentsOf: target)
    guard written.count == 64, inApp.isValidSignature(written, for: try Data(contentsOf: list)) else { throw Problem(text: "\(target.path) is not good. Do not publish it.") }
    print("Signed \(count) files: \(target.path)")
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments {
    case ["--new-key"]: print(hex(try makeKey().publicKey.rawRepresentation))
    case ["--public-key"]: print(hex(try readKey().publicKey.rawRepresentation))
    case let one where one.count == 1 && !one[0].hasPrefix("-"): try sign(URL(fileURLWithPath: one[0]))
    default: throw Problem(text: "usage: swift scripts/sign-alo-os-manifest.swift <SHA256SUMS> | --new-key | --public-key")
    }
} catch {
    FileHandle.standardError.write(Data(((error as? Problem)?.text ?? "\(error)").utf8 + [0x0A]))
    exit(1)
}
