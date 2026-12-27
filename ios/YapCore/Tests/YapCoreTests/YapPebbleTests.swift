import XCTest

@testable import YapCore

final class YapPebbleTests: XCTestCase {
    private let key = String(repeating: "ab", count: 32)

    private final class Mac: YapSyncTransport, @unchecked Sendable {
        var answer = YapHTTPResponse(status: 200, headers: [:], body: Data())
        var asked: [YapHTTPRequest] = []
        func send(_ request: YapHTTPRequest, to endpoint: YapSyncEndpoint, timeout: TimeInterval) async throws -> YapHTTPResponse {
            asked.append(request)
            return answer
        }
    }

    private let paired = YapPairedMac(macName: "Studio", token: "t", lastHost: "10.0.0.2", port: 1)

    func testOnlyASetupLineIsHandedOnAndOnlyToPebble() throws {
        let line = "alo1:100.64.0.1,Studio.local:48391:\(key)"
        let setup = try XCTUnwrap(YapPebbleSetup(line))
        let url = try XCTUnwrap(setup.url)
        XCTAssertTrue(url.absoluteString.hasPrefix("pebblejs://close#alo1%3A100%2E64"))
        XCTAssertEqual(url.fragment(percentEncoded: false), line)
        XCTAssertFalse("\(setup)".contains(key))
        for bad in ["", "alo1:h:1:short", "alo1:h/x:1:\(key)", "alo1:h:1:\(key)#x", "alo1:h:1:\(key)\n", "alo2:h:1:\(key)"] {
            XCTAssertNil(YapPebbleSetup(bad), bad)
        }
    }

    func testThePairLinkCarriesNothing() throws {
        XCTAssertTrue(YapPebbleSetup.isPairLink(try XCTUnwrap(URL(string: "yap://pebble/pair?return_to=https://example.com"))))
        for other in ["yap://pebble", "yap://pebble/other", "https://pebble/pair"] {
            XCTAssertFalse(YapPebbleSetup.isPairLink(try XCTUnwrap(URL(string: other))))
        }
    }

    func testNothingIsAskedOrKeptUnderPrivacyLock() async throws {
        let mac = Mac(), api = YapRemoteMacAPI(transport: mac)
        mac.answer.body = Data(#"{"setup":"alo1:h:1:\#(key)"}"#.utf8)
        func fails(_ isLocked: @escaping @Sendable () -> Bool) async -> YapComputeFailure? {
            do { _ = try await api.pebbleSetup(from: paired, isPrivacyLocked: isLocked) } catch { return error as? YapComputeFailure }
            return nil
        }
        let locked = await fails { true }
        XCTAssertEqual(locked, .privacyLocked)
        XCTAssertTrue(mac.asked.isEmpty)
        let lockedMeanwhile = await fails { !mac.asked.isEmpty }
        XCTAssertEqual(lockedMeanwhile, .privacyLocked)
        let open = await fails { false }
        XCTAssertNil(open)
        mac.answer = YapHTTPResponse(status: 423, headers: [:], body: Data(#"{"error":"locked"}"#.utf8))
        let macLocked = await fails { false }
        XCTAssertEqual(macLocked, .privacyLocked)
        mac.answer = YapHTTPResponse(status: 404, headers: [:], body: Data())
        let old = await fails { false }
        XCTAssertEqual(old, .unsupported)
    }

    func testWatchesAreReadAndChanged() async throws {
        let mac = Mac(), api = YapRemoteMacAPI(transport: mac)
        mac.answer.body = Data(#"{"watches":[{"id":"1","name":"Pebble Round 2","app":"face"}],"style":2}"#.utf8)
        let found = try await api.pebbles(on: paired, change: YapPebbleChange(style: 2), isPrivacyLocked: { false })
        XCTAssertEqual(found.watches.first?.isFace, true)
        XCTAssertEqual(YapPebbleInkStyle(rawValue: found.style), .night)
        XCTAssertEqual(mac.asked.map(\.method), ["POST"])
        XCTAssertEqual(mac.asked.first.map { String(decoding: $0.body, as: UTF8.self) }, #"{"style":2}"#)
    }
}
