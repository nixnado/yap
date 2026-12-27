import XCTest
@testable import YapCore

/// The key of the watch on its way to a Mac: sealed from device to device, and to no Mac that could not keep it.
final class YapSealedParcelTests: XCTestCase {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
    }

    private struct Wire: YapSyncTransport {
        let answer: @Sendable (YapHTTPRequest) async throws -> YapHTTPResponse
        func send(_ request: YapHTTPRequest, to endpoint: YapSyncEndpoint, timeout: TimeInterval) async throws -> YapHTTPResponse { try await answer(request) }
    }

    private let macKey = YapSealedParcel.PrivateKey(), tokens = YapInMemoryTokenStore(), locked = Flag(), asked = Flag()

    private func mac(isSealed: Bool = true) -> YapPairedMac {
        var mac = YapPairedMac(macName: "Studio", token: "secret", lastHost: "10.0.0.2")
        if isSealed { mac.noteSealedPairing(key: macKey.publicKey.rawRepresentation) }
        return mac
    }

    /// A Mac that has `theirs`, and what goes over the wire on the way there.
    private func client(theirs: Data, seal: YapSealedParcel.PrivateKey? = nil, replays: Bool = false, seen: @escaping @Sendable (YapSealedParcel.Request, Data) -> Void = { _, _ in })
        -> YapSealedParcelClient {
        let phone = YapSyncIdentity.key(in: tokens).publicKey.rawRepresentation, macKey = macKey, locked = locked, asked = asked
        return YapSealedParcelClient(
            transport: Wire { request in
                asked.isOn = true
                XCTAssertEqual(request.path, YapSealedParcel.path)
                let body = try JSONDecoder().decode(YapSealedParcel.Request.self, from: request.body)
                seen(body, try YapSealedParcel.open(body.envelope, .toMac, with: macKey, from: phone, nonce: body.nonce))
                let nonce = replays ? YapperID.randomBytes(16) : body.nonce
                let envelope = try YapSealedParcel.seal(theirs, .toPhone, from: seal ?? macKey, to: phone, nonce: nonce)
                return YapHTTPResponse(status: 200, body: try JSONEncoder().encode(YapSealedParcel.Answer(envelope: envelope)))
            }, versions: YapMacVersionCheck(gate: .lenient), tokens: tokens, isPrivacyLocked: { locked.isOn })
    }

    private func assertRefused(_ client: YapSealedParcelClient, _ mac: YapPairedMac, line: UInt = #line) async {
        do {
            _ = try await client.exchange(Data("mine".utf8), with: mac)
            XCTFail("went through", line: line)
        } catch {}
    }

    func testEachGetsTheOthers() async throws {
        let client = client(theirs: Data("theirs".utf8)) { request, parcel in
            XCTAssertEqual(parcel, Data("mine".utf8))
            XCTAssertNil(request.envelope.ciphertext.range(of: parcel))
            XCTAssertEqual(request.wantsWatch, true)
        }
        let theirs = try await client.exchange(Data("mine".utf8), with: mac(), wantsWatch: true)
        XCTAssertEqual(theirs, Data("theirs".utf8))
    }

    func testItGoesToNoMacThatCannotKeepItAndNotWhileLocked() async {
        await assertRefused(client(theirs: Data()), mac(isSealed: false))
        locked.isOn = true
        await assertRefused(client(theirs: Data()), mac())
        XCTAssertFalse(asked.isOn, "nothing left the iPhone")
    }

    func testAnAnswerOfSomebodyElseOrToAnOldRequestIsNone() async {
        await assertRefused(client(theirs: Data("x".utf8), seal: YapSealedParcel.PrivateKey()), mac())
        await assertRefused(client(theirs: Data("x".utf8), replays: true), mac())
        XCTAssertTrue(asked.isOn)
    }
}
