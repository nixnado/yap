import CryptoKit
import Foundation

/// Who makes `alo os`. The list of checksums of every release is signed with a key that is on no server, so whoever can
/// change what is there to download still cannot have it installed.
///
/// `SHA256SUMS.sig` is Ed25519 over the exact bytes of `SHA256SUMS`: 64 bytes, as they are.
/// `scripts/sign-alo-os-manifest.swift` makes it, and reads the key it has to fit from this file.
public struct AloReleaseKey: Sendable {
    static let signatureBytes = 64

    private let key: Curve25519.Signing.PublicKey?

    /// - Parameter hex: 32 bytes. With anything else nothing is ever signed.
    init(hex: String) {
        let digits = Array(hex.utf8)
        let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(decoding: digits[$0...$0 + 1], as: UTF8.self), radix: 16) }
        self.init(digits.count == 64 && bytes.count == 32 ? try? Curve25519.Signing.PublicKey(rawRepresentation: Data(bytes)) : nil)
    }

    init(_ key: Curve25519.Signing.PublicKey?) { self.key = key }

    public static let alo = AloReleaseKey(hex: "8f8f188334616b3f16d8b11f3635f04cc9ddfc5d9d3d131fdc9bd238ad9a56ff")

    func hasSigned(_ list: Data, _ signature: Data) -> Bool {
        guard let key, signature.count == Self.signatureBytes, !list.isEmpty else { return false }
        return key.isValidSignature(signature, for: list)
    }
}
