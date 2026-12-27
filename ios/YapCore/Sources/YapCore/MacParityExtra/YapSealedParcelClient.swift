import Foundation

/// The iPhone's end of `YapSealedParcel`.
public struct YapSealedParcelClient: Sendable {
    private let client: YapMacParityClient
    private let tokens: YapSyncTokenStoring

    /// - Parameter transport: one that sends nothing but sealed.
    init(
        transport: YapSyncTransport, versions: YapMacVersionCheck, tokens: YapSyncTokenStoring, isPrivacyLocked: @escaping @Sendable () -> Bool
    ) {
        client = YapMacParityClient(transport: transport, versions: versions, isPrivacyLocked: isPrivacyLocked)
        self.tokens = tokens
    }

    #if canImport(Network) && canImport(Security)
    /// The app's own: whatever is known of a Mac, this sends nothing in the clear.
    public init(isPrivacyLocked: @escaping @Sendable () -> Bool) {
        self.init(
            transport: YapPhoneSyncE2EETransport.standard.requiringEncryption, versions: .standard, tokens: YapKeychainTokenStore(),
            isPrivacyLocked: isPrivacyLocked)
    }
    #endif

    /// Gives `parcel` to the Mac and brings back the Mac's own. Throws for a Mac whose pairing cannot carry a secret,
    /// and for one from before there was this.
    ///
    /// - Parameter wantsWatch: has the Mac let go of the watch, should it have it.
    public func exchange(_ parcel: Data, with mac: YapPairedMac, wantsWatch: Bool = false) async throws -> Data {
        guard YapperHandoffClient.canHandOff(to: mac), let theirs = mac.macE2EEPubKey else { throw YapMacParityExtraFailure.notAllowed }
        let mine = YapSyncIdentity.key(in: tokens), nonce = YapperID.randomBytes(YapSealedParcel.nonceBytes)
        let request = YapSealedParcel.Request(
            nonce: nonce, envelope: try YapSealedParcel.seal(parcel, .toMac, from: mine, to: theirs, nonce: nonce), wantsWatch: wantsWatch ? true : nil)
        let answer: YapSealedParcel.Answer = try await client.post(.watchKey, request, to: mac)
        do { return try YapSealedParcel.open(answer.envelope, .toPhone, with: mine, from: theirs, nonce: nonce) } catch {
            throw YapMacParityExtraFailure.badResponse
        }
    }
}
