import CoreGraphics
import ImageIO
import simd
import XCTest
@testable import YapCore
@testable import YapMesh
@testable import YapSpaces

/// Pins that stick to things: what is kept of a thing, who gets it, and where a pin goes after the next scan.
final class YapSpaceObjectAnchorTests: XCTestCase {
    private let start = YapMeshBench.start
    private let guitar = UUID(), mug = UUID()

    private func anchor(_ id: UUID = UUID(), _ print: String = "print", size: SIMD3<Float>? = nil) -> YapSpaceObjectAnchor {
        .init(id: id, featurePrintData: Data(print.utf8), descriptorVersion: 2, boundingExtentMeters: size, anchorUpdatedAt: start)
    }

    private func pin(_ name: String, at position: SIMD3<Float>, _ anchor: YapSpaceObjectAnchor?) -> YapSpacePin {
        var pin = YapSpacePin(
            author: "ada", title: name, content: .note(name), surface: .table,
            place: .init(position: position, rotation: .init(angle: 0.4, axis: [0, 1, 0]), scale: 1.5), now: start)
        pin.objectAnchor = anchor
        return pin
    }

    private func candidate(_ at: SIMD3<Float>, _ distances: [UUID: Float], size: SIMD3<Float>? = nil, seen: Int = 3) -> YapSpaceObjectCandidate {
        .init(centroid: at, extentMeters: size, distances: distances, visibilityCount: seen)
    }

    // MARK: What is written

    func testAPinFromBeforeIsReadAndWrittenAsItWas() throws {
        let old = pin("Tune it", at: [1, 1, 1], nil), data = try YapSpaces.encode(old)
        XCTAssertNil(data.range(of: Data("objectAnchor".utf8)), "the bytes that others signed have no such word in them")
        let legacy = Data("""
            {"author":"ada","changedAt":1000,"content":{"note":{"_0":"Tune it"}},"createdAt":1000,"hidesFromSnapshots":false,\
            "id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","isRemoved":false,"isViewOnly":true,"keepsInGroup":false,\
            "place":[1,1,1,0,0,0,1,1],"revision":1,"surface":"table","title":""}
            """.utf8)
        let read = try YapSpaces.decode(YapSpacePin.self, legacy)
        XCTAssertNil(read.objectAnchor)
        XCTAssertEqual(read.content, .note("Tune it"))
        XCTAssertTrue(read.isValid)

        let sticky = pin("Tune it", at: [1, 1, 1], anchor(size: [1, 0.4, 0.1]))
        XCTAssertEqual(try YapSpaces.decode(YapSpacePin.self, YapSpaces.encode(sticky)), sticky)
        XCTAssertNil(sticky.forOthers.objectAnchor)
        XCTAssertNil(sticky.removed(now: start).objectAnchor)
        XCTAssertFalse("\(sticky.objectAnchor!)".contains("print"), "nothing of it in a log")
    }

    // MARK: Where a pin goes

    func testAPinGoesWhereItsObjectIsNow() throws {
        let note = pin("Tune it", at: [0, 1, 0], anchor(guitar, size: [1, 0.4, 0.1])), other = pin("Hi", at: [2, 1, 2], nil)
        let later = start + 60
        let outcome = YapSpaceObjectRelocator().relocate(
            [other, note], among: [candidate([9, 9, 9], [guitar: 1.1]), candidate([3, 0.8, -2], [guitar: 0.2], size: [0.9, 0.35, 0.3])], now: later)
        XCTAssertEqual(outcome.followed, [note.id])
        XCTAssertEqual(outcome.pins.map(\.id), [other.id, note.id])
        XCTAssertEqual(outcome.pins[0], other)
        let moved = outcome.pins[1]
        XCTAssertEqual(moved.place.position, [3, 0.8, -2])
        XCTAssertEqual(moved.place.rotation, note.place.rotation)
        XCTAssertEqual(moved.place.scale, 1.5)
        XCTAssertEqual(moved.objectAnchor?.relocationHistoryCount, 1)
        XCTAssertEqual(moved.objectAnchor?.anchorUpdatedAt, later)
        XCTAssertEqual(try XCTUnwrap(moved.objectAnchor?.lastMatchConfidence), 0.9, accuracy: 0.001)
        XCTAssertEqual(moved.objectAnchor?.featurePrintData, note.objectAnchor?.featurePrintData)
    }

    func testAPinStaysRatherThanGoWithTheWrongThing() {
        let note = pin("Mine", at: [0, 1, 0], anchor(mug, size: [0.12, 0.1, 0.08])), rules = YapSpaceObjectRelocator()
        func stays(_ candidates: [YapSpaceObjectCandidate], _ why: String, line: UInt = #line) {
            let outcome = rules.relocate([note], among: candidates, now: start)
            XCTAssertEqual(outcome.pins, [note], why, line: line)
            XCTAssertEqual(outcome.followed, [], why, line: line)
        }
        stays([], "nothing was seen")
        stays([candidate([3, 1, 0], [mug: 0.61])], "it looks different")
        stays([candidate([3, 1, 0], [mug: 0.1], size: [2, 0.9, 0.8])], "a couch, however alike")
        stays([candidate([3, 1, 0], [mug: 0.1], seen: 1)], "seen only once")
        stays([candidate([3, 1, 0], [guitar: 0.1])], "somebody else's")
        stays([candidate([3, 1, 0], [mug: .nan]), candidate([.nan, 1, 0], [mug: 0.1])], "no numbers")
        stays([candidate([3, 1, 0], [mug: 0.20]), candidate([-3, 1, 0], [mug: 0.25])], "two mugs of one set")
        // The same mug, measured twice.
        XCTAssertEqual(rules.relocate([note], among: [candidate([3, 1, 0], [mug: 0.20]), candidate([3.1, 1, 0], [mug: 0.25])], now: start).followed, [note.id])
        // Without a size nothing is said against it.
        XCTAssertEqual(rules.relocate([note], among: [candidate([3, 1, 0], [mug: 0.2])], now: start).followed, [note.id])
    }

    func testTwoThingsThatChangedPlacesKeepTheirPins() {
        let one = pin("Guitar", at: [-2, 1, 0], anchor(guitar)), two = pin("Mug", at: [2, 1, 0], anchor(mug))
        let there = candidate([2, 1, 0], [guitar: 0.2, mug: 0.55]), here = candidate([-2, 1, 0], [guitar: 0.5, mug: 0.3])
        for (pins, candidates) in [([one, two], [here, there]), ([two, one], [there, here])] {
            let outcome = YapSpaceObjectRelocator().relocate(pins, among: candidates, now: start)
            XCTAssertEqual(outcome.followed, [one.id, two.id])
            XCTAssertEqual(outcome.pins.first { $0.id == one.id }?.place.position, [2, 1, 0])
            XCTAssertEqual(outcome.pins.first { $0.id == two.id }?.place.position, [-2, 1, 0])
        }
    }

    func testOneThingIsNotGivenToTwoPins() {
        let one = pin("One", at: [-2, 1, 0], anchor(guitar)), two = pin("Two", at: [2, 1, 0], anchor(mug)), rules = YapSpaceObjectRelocator()
        let clear = rules.relocate([one, two], among: [candidate([0, 1, 3], [guitar: 0.2, mug: 0.4])], now: start)
        XCTAssertEqual(clear.followed, [one.id])
        XCTAssertEqual(clear.pins[1], two)
        let unclear = rules.relocate([one, two], among: [candidate([0, 1, 3], [guitar: 0.2, mug: 0.22])], now: start)
        XCTAssertEqual(unclear.pins, [one, two], "nobody can say whose it is")
    }

    func testTwoNotesOnOneThingGoTogether() {
        let rules = YapSpaceObjectRelocator(), first = pin("Strings", at: [0, 1, 0], anchor(guitar, "same", size: [1, 0.4, 0.1]))
        let seen = anchor(mug, "same", size: [0.9, 0.4, 0.1])
        func distance(_ one: Data, _ other: Data) -> Float? { one == other ? 0.1 : 0.5 }
        XCTAssertEqual(rules.joined(seen, at: [0.5, 1, 0], with: [first], distance: distance).id, guitar)
        XCTAssertEqual(rules.joined(seen, at: [2, 1, 0], with: [first], distance: distance).id, mug, "too far away to be the same one")
        XCTAssertEqual(rules.joined(anchor(mug, "other", size: [0.9, 0.4, 0.1]), at: [0.5, 1, 0], with: [first], distance: distance).id, mug)
        let second = pin("Case", at: [0.5, 1, 0], rules.joined(seen, at: [0.5, 1, 0], with: [first], distance: distance))
        let outcome = rules.relocate([first, second], among: [candidate([3, 1, 0], [guitar: 0.2])], now: start)
        XCTAssertEqual(outcome.followed, [first.id, second.id])
        XCTAssertEqual(outcome.pins[0].place.position, [3, 1, 0])
        XCTAssertEqual(outcome.pins[1].place.position, [3, 1.36, 0], "above the other one, and not in it")
    }

    func testWhatIsInSeveralPicturesIsOneThing() {
        func seen(_ frame: Int, _ x: Float, _ look: UInt8) -> YapSpaceObjectSighting {
            .init(frame: frame, centroid: [x, 0, 0], extentMeters: [0.2, 0.1, 0.1], descriptor: Data([look]))
        }
        let candidates = YapSpaceObjectRelocator().candidates(
            from: [seen(0, 0, 10), seen(0, 0.2, 10), seen(1, 0.02, 11), seen(2, 0.04, 12), seen(2, 0.05, 200), seen(3, 3, 10)], for: [anchor(mug, "\u{0A}")]
        ) { abs(Float($0[0]) - Float($1[0])) / 100 }
        XCTAssertEqual(candidates.map(\.visibilityCount), [3, 1, 1, 1], "two beside each other in one picture are two")
        XCTAssertEqual(candidates[0].centroid.x, 0.02)
        XCTAssertEqual(candidates[0].distances, [mug: 0])
    }

    // MARK: In the engine

    private func room() throws -> (bench: YapSpaceBench, space: YapSpace, dimension: YapDimension, pin: YapSpacePin) {
        let bench = try YapSpaceBench(.init("Ada")), space = try bench.engine.addSpace(name: "Studio")
        let dimension = try bench.engine.addDimension("Mine", access: .personal, in: space.id)
        let pin = try bench.engine.addPin(.note("Tune it"), surface: .wall, place: .init(position: [1, 1, 0]), in: dimension.id)
        return (bench, space, dimension, pin)
    }

    func testAPinSticksUntilItIsTakenOffOrGone() throws {
        let (bench, space, dimension, pin) = try room(), engine = bench.engine
        XCTAssertFalse(try engine.stick(pin.id, to: anchor(), at: [0, 0, 0], in: dimension.id), "it was moved meanwhile")
        XCTAssertTrue(try engine.stick(pin.id, to: anchor(guitar, "secret-print"), at: [1, 1, 0], in: dimension.id))
        let again = bench.again(), kept = try XCTUnwrap(again.pins(in: dimension.id).first)
        XCTAssertEqual(kept.objectAnchor?.id, guitar)
        XCTAssertEqual(kept.revision, pin.revision, "it is the same pin for everybody else")
        XCTAssertNil(bench.files.bytes.range(of: Data("secret-print".utf8)))
        XCTAssertNil(bench.files.bytes.range(of: Data("secret-print".utf8).base64EncodedData()))
        // Another word on it, or another size, is no other place.
        try engine.changePin(pin.id, in: dimension.id) { ($0.title, $0.place) = ("Strings", $0.place.scaled(to: 2)) }
        XCTAssertEqual(try engine.pins(in: dimension.id).first?.objectAnchor?.id, guitar)
        try engine.changePin(pin.id, in: dimension.id) { $0.place = $0.place.moved(by: [0.5, 0, 0]) }
        XCTAssertNil(try engine.pins(in: dimension.id).first?.objectAnchor)
        XCTAssertTrue(try engine.stick(pin.id, to: anchor(), at: [1.5, 1, 0], in: dimension.id))
        XCTAssertEqual(try engine.stickingPins(in: space.id).count, 1)
        try engine.removePin(pin.id, in: dimension.id)
        XCTAssertEqual(try bench.again().stickingPins(in: space.id), [])
        XCTAssertSpaceFailure(.malformed, try engine.stick(pin.id, to: self.anchor(UUID(), ""), at: [1.5, 1, 0], in: dimension.id))
    }

    func testARoomThatIsScannedAgainKeepsEveryPin() throws {
        let (bench, space, dimension, pin) = try room(), engine = bench.engine
        let lost = try engine.addPin(.note("Lost"), surface: .wall, place: .init(position: [0, 1, 0]), in: dimension.id)
        try engine.stick(pin.id, to: anchor(guitar), at: [1, 1, 0], in: dimension.id)
        try engine.stick(lost.id, to: anchor(mug), at: [0, 1, 0], in: dimension.id)
        try engine.changeSpace(space.id, planes: YapSpacePlane.room(width: 6), movesPins: true)
        let put = try XCTUnwrap(engine.pins(in: dimension.id).first { $0.id == lost.id })
        XCTAssertEqual(try engine.follow([candidate([2, 0.5, -1], [guitar: 0.2, mug: 1.2])], in: space.id), [pin.id])
        let pins = try bench.again().pins(in: dimension.id)
        XCTAssertEqual(Set(pins.map(\.id)), [pin.id, lost.id])
        let moved = try XCTUnwrap(pins.first { $0.id == pin.id })
        XCTAssertEqual(moved.place.position, [2, 0.5, -1])
        XCTAssertEqual(moved.objectAnchor?.relocationHistoryCount, 1)
        XCTAssertEqual(YapSpaceWords.object(try XCTUnwrap(moved.objectAnchor)), "Found in the last scan")
        XCTAssertEqual(pins.first { $0.id == lost.id }, put, "where the scan put it, and still looked for in the next one")
        XCTAssertEqual(YapSpaceWords.object(try XCTUnwrap(put.objectAnchor)), "Not found in the last scan")
    }

    func testAThingIsGivenOnlyOnceInAllDimensionsTogether() throws {
        let (bench, space, dimension, pin) = try room(), engine = bench.engine
        let work = try engine.addDimension("Work", access: .personal, in: space.id)
        let other = try engine.addPin(.note("Other"), surface: .wall, place: .init(position: [0, 1, 0]), in: work.id)
        try engine.stick(pin.id, to: anchor(guitar), at: [1, 1, 0], in: dimension.id)
        try engine.stick(other.id, to: anchor(mug), at: [0, 1, 0], in: work.id)
        XCTAssertEqual(try engine.follow([candidate([2, 0.5, -1], [guitar: 0.2, mug: 0.4])], in: space.id), [pin.id])
        XCTAssertEqual(try engine.pins(in: work.id).first?.place.position, [0, 1, 0])
    }

    func testNobodyElseHearsWhatAPinSticksTo() throws {
        let ada = try YapMeshBench.Person("Ada"), ben = try YapMeshBench.Person("Ben"), clock = YapMeshBench.Clock()
        let phone = try YapSpaceBench(ada, knows: [ben], clock: clock), mac = try YapSpaceBench(ben, knows: [ada], clock: clock)
        let space = try phone.engine.addSpace(name: "Studio"), secret = Data("what-it-looks-like".utf8)
        var pins: [UUID] = []
        for access in [YapDimensionAccess.group, .public] {
            let dimension = try phone.engine.addDimension("D", access: access, members: access == .group ? [ben.card] : [], in: space.id)
            let pin = try phone.engine.addPin(.note("Take at 8"), surface: .table, place: .init(position: [1, 1, 0]), in: dimension.id) {
                $0.keepsInGroup = true
                $0.objectAnchor = .init(featurePrintData: secret, descriptorVersion: 2, anchorUpdatedAt: self.start)
            }
            XCTAssertNotNil(try phone.engine.pins(in: dimension.id).first?.objectAnchor)
            pins.append(pin.id)
        }
        let anchors = try phone.engine.stickingPins(in: space.id).compactMap(\.objectAnchor)
        XCTAssertEqual(anchors.count, 2)
        XCTAssertEqual(try phone.engine.follow([candidate([2, 1, 0], [anchors[0].id: 0.1]), candidate([-2, 1, 0], [anchors[1].id: 0.1])], in: space.id).count, 2)
        let catalog = try phone.engine.catalog()
        for parcel in catalog.parcels where parcel.access == .public {
            // Inside it is what was signed, as base64 of JSON.
            let contents = try parcel.open(nil)
            XCTAssertEqual(contents.pins.count, 1)
            for one in contents.pins { XCTAssertNil(one.body.range(of: Data("objectAnchor".utf8))) }
        }
        try mac.visit(phone)
        try mac.engine.keepOffer(space.id)
        let dimensions = try XCTUnwrap(mac.engine.contents().rooms.first).dimensions
        XCTAssertEqual(dimensions.count, 2)
        for dimension in dimensions {
            let got = try XCTUnwrap(mac.engine.pins(in: dimension.id).first)
            XCTAssertTrue(pins.contains(got.id))
            XCTAssertNil(got.objectAnchor)
            XCTAssertEqual(abs(got.place.position.x), 2, "it is where the thing is now")
            XCTAssertFalse(try mac.engine.stick(got.id, to: anchor(), at: got.place.position, in: dimension.id), "only one's own")
        }
        XCTAssertEqual(try mac.engine.stickingPins(in: space.id), [])
    }

    /// Whatever another device writes into a pin, it is not taken for something that was seen here.
    func testAnAnchorFromSomebodyElseIsNotTaken() throws {
        let keys = try YapMeshBench.Person("Ada").keys(now: start), people = YapSpacePeople(keys: keys, contacts: [])
        let state = try YapDimensionState(name: "D", access: .public, members: [], space: "s", people: people, now: start)
        var pin = YapSpacePin(author: people.me, title: "", content: .note("Hi"), surface: .wall, place: .init(), now: start)
        pin.objectAnchor = anchor()
        var contents = try state.parcel().open(nil)
        contents.pins = [try YapSpaceSigned(pin, context: YapSpaces.bytes(state.dimension.id) + Data("s".utf8), keys: keys)]
        let read = try YapDimensionState(YapDimensionParcel(state.dimension, wraps: [], contents: contents, key: nil), people: people)
        XCTAssertEqual(read.pins.count, 1)
        XCTAssertNil(read.pins[pin.id]?.objectAnchor)
    }

    func testNothingHappensUnderPrivacyLock() throws {
        let (bench, space, dimension, pin) = try room(), engine = bench.engine
        try engine.stick(pin.id, to: anchor(guitar), at: [1, 1, 0], in: dimension.id)
        let before = bench.files.bytes
        // Saved by somebody who has told nobody.
        bench.isSavedLocked.isOn = true
        XCTAssertSpaceFailure(.locked, try engine.stickingPins(in: space.id))
        XCTAssertSpaceFailure(.locked, try engine.stick(pin.id, to: self.anchor(), at: [1, 1, 0], in: dimension.id))
        XCTAssertSpaceFailure(.locked, try engine.follow([self.candidate([5, 1, 0], [self.guitar: 0])], in: space.id))
        XCTAssertFalse(engine.isHolding)
        XCTAssertEqual(bench.files.bytes, before)
        bench.isSavedLocked.isOn = false
        XCTAssertEqual(try engine.pins(in: dimension.id).first?.place.position, [1, 1, 0])

        // And while pictures are looked at: whenever it comes on, there is no answer.
        let world = World(), scan = try world.scan([.init(.red, [0, 0, -2])])
        final class Count: @unchecked Sendable { var asked = 0, left = Int.max }
        for allowed in 0..<200 {
            let count = Count()
            count.left = allowed
            let sight = YapSpaceObjectSight(Colours()) { count.asked += 1; return count.asked > count.left }
            let found = sight.anchor(at: [0, 0, -2], inScan: scan, of: world.planes)
            if found != nil {
                XCTAssertGreaterThan(allowed, 2)
                break
            }
            XCTAssertLessThan(allowed, 199)
        }
        let seen = YapSpaceObjectAnchor(featurePrintData: Data([230, 25, 25]), descriptorVersion: 7)
        XCTAssertNil(YapSpaceObjectSight(Colours()) { true }.candidates(inScan: scan, for: [seen]))
        let count = Count()
        count.left = 6
        XCTAssertNil(YapSpaceObjectSight(Colours()) { count.asked += 1; return count.asked > count.left }.candidates(inScan: scan, for: [seen]))
    }

    /// The app side is in no test target, so it is held to this by its text.
    func testTheAppAsksForTheLockAndKeepsNoWords() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let service = try String(contentsOf: root.appendingPathComponent("ios/Yap/Services/YapSpaceObjectAnchorService.swift"), encoding: .utf8)
        XCTAssertTrue(service.contains("{ turn.isOver || gate.isLocked }"))
        XCTAssertEqual(service.components(separatedBy: "guard !isLocked, !gate.isLocked").count - 1, 2)
        XCTAssertEqual(service.components(separatedBy: "guard let self, !self.isLocked, !self.gate.isLocked").count - 1, 2)
        for word in ["VNClassify", "VNRecognize", "FoundationModels", "URLSession"] {
            XCTAssertFalse(service.contains(word), word)
            XCTAssertFalse(try String(contentsOf: root.appendingPathComponent("ios/YapCore/Sources/YapSpaces/YapSpaceObjectSight.swift"), encoding: .utf8).contains(word), word)
        }
    }

    // MARK: With pictures

    /// Tells things apart by their colour, and finds none by itself: that is left to the measurements.
    private struct Colours: YapSpaceObjectFeatureExtractor {
        let descriptorVersion = 7
        func objects(in picture: CGImage) throws -> [YapSpaceObjectMask] { [] }
        func descriptor(of picture: CGImage) throws -> Data {
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(picture.cropping(to: CGRect(x: 118, y: 118, width: 20, height: 20))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Data(pixel.prefix(3))
        }
        func distance(_ one: Data, _ other: Data) -> Float? { zip(one, other).map { abs(Float($0) - Float($1)) / 255 }.max() }
    }

    /// A wall with things in front of it, and a camera that walks along it.
    private struct World {
        enum Look { case red, blue, picture(CGImage) }
        struct Object {
            let look: Look
            let at: SIMD3<Float>
            let side: Float = 0.6
            init(_ look: Look, _ at: SIMD3<Float>) { (self.look, self.at) = (look, at) }
        }

        /// Where a camera that was switched on elsewhere has everything.
        var moved = matrix_identity_float4x4
        var planes: [YapSpacePlane] { [.init(.wall, .init(moved * YapSpaceTransform(position: [0, 0, -3]).matrix), width: 12, height: 6)] }
        func place(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let point = moved * SIMD4(point, 1)
            return [point.x, point.y, point.z]
        }

        func scan(_ objects: [Object], onItsSide: Bool = false) throws -> Data {
            var recorder = YapScanCapture.Recorder()
            for (index, x) in stride(from: Float(-1.5), through: 1.5, by: 0.5).enumerated() {
                let size = (width: 960, height: 720), focal: Float = 700, depthSize = (width: 256, height: 192)
                let context = CGContext(
                    data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                context.setFillColor(CGColor(srgbRed: 0.85, green: 0.82, blue: 0.76, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
                var depth = [Float](repeating: 3, count: depthSize.width * depthSize.height)
                // As somebody holds an iPhone: up is to the right in the picture.
                let turn = simd_quatf(angle: onItsSide ? .pi / 2 : 0, axis: [0, 0, 1])
                for one in objects {
                    let off = turn.inverse.act(one.at - [x, 0, 0]), away = -off.z, side = one.side * focal / away
                    let middle = SIMD2(focal * off.x / away + 480, focal * off.y / away + 360)
                    context.saveGState()
                    context.translateBy(x: CGFloat(middle.x), y: CGFloat(middle.y))
                    context.rotate(by: onItsSide ? -.pi / 2 : 0)
                    let box = CGRect(x: -CGFloat(side) / 2, y: -CGFloat(side) / 2, width: CGFloat(side), height: CGFloat(side))
                    switch one.look {
                    case .red, .blue:
                        if case .red = one.look { context.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)) } else {
                            context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1))
                        }
                        context.fill(box)
                    case .picture(let picture): context.draw(picture, in: box)
                    }
                    context.restoreGState()
                    for row in 0..<depthSize.height { for column in 0..<depthSize.width {
                        let at = SIMD2((Float(column) + 0.5) * 3.75, 720 - (Float(row) + 0.5) * 3.75)
                        if simd_length(at - middle) < side * 0.45 { depth[row * depthSize.width + column] = away }
                    } }
                }
                let jpeg = NSMutableData(), file = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil)!
                CGImageDestinationAddImage(file, context.makeImage()!, nil)
                CGImageDestinationFinalize(file)
                recorder.append(
                    timestamp: Double(index), cameraToWorld: moved * YapSpaceTransform(position: [x, 0, 0], rotation: turn).matrix,
                    intrinsics: .init([focal * 2, 0, 0], [0, focal * 2, 0], [960, 720, 1]), sourceWidth: 1_920, sourceHeight: 1_440,
                    rgbWidth: size.width, rgbHeight: size.height, rgbJPEG: jpeg as Data, depthWidth: depthSize.width, depthHeight: depthSize.height,
                    depthMillimeters: YapScanCapture.packDepthMillimeters(
                        width: depthSize.width, height: depthSize.height, rowStride: depthSize.width, depth: depth),
                    confidence: Data(repeating: 2, count: depth.count), isSmoothedDepth: true, trackingState: "normal", exposureDuration: 0.01, exposureOffset: 0)
            }
            return try XCTUnwrap(recorder.encode(planes: planes, objects: [], voxelSize: 0.01, splatCount: 0))
        }
    }

    func testAThingIsMeasuredAndABareWallIsNone() throws {
        for isOnItsSide in [false, true] {
            let world = World(), scan = try world.scan([.init(.red, [0.4, 0.1, -2])], onItsSide: isOnItsSide)
            let sight = YapSpaceObjectSight(Colours()) { false }
            let found = try XCTUnwrap(sight.anchor(at: [0.4, 0.1, -2], inScan: scan, of: world.planes))
            XCTAssertEqual(found.descriptorVersion, 7)
            let colour = [UInt8](found.featurePrintData)
            XCTAssertGreaterThan(colour[0], 200)
            XCTAssertLessThan(colour[2], 60)
            XCTAssertEqual(try XCTUnwrap(found.boundingExtentMeters).x, 0.54, accuracy: 0.06)
            XCTAssertNil(sight.anchor(at: [-1, 0.1, -3], inScan: scan, of: world.planes), "a bare wall looks like any other")
            XCTAssertNil(sight.anchor(at: [0.4, 0.1, -1], inScan: scan, of: world.planes), "mid-air")
            XCTAssertNil(sight.anchor(at: [0.4, 0.1, -2], inScan: scan, of: YapSpacePlane.room()), "a scan of the room as it was")
        }
        for broken in [Data(), Data("YSCN".utf8), try World().scan([]).prefix(2_000)] {
            XCTAssertNil(YapSpaceObjectSight(Colours()) { false }.anchor(at: .zero, inScan: broken, of: []))
        }
    }

    /// Everything but the camera, with Apple's Vision: a guitar and a ball change places, the room is walked through again
    /// from another corner, and each note is on its own thing.
    func testNotesFollowTheirThingsThroughARealScan() throws {
        let vision = YapSpaceVisionFeatures()
        func thing(_ name: String) throws -> CGImage {
            let url = URL(fileURLWithPath: "/Library/User Pictures/\(name).heic")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw XCTSkip("no pictures of things on this Mac")
            }
            // Round, as the measurements in `World` have it.
            let side = picture.width
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
            context.clip()
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            return context.makeImage()!
        }
        let guitar = try thing("Instruments/Guitar"), ball = try thing("Sports/Basketball"), owl = try thing("Animals/Owl")
        let left = SIMD3<Float>(-0.8, 0.1, -2), right = SIMD3<Float>(0.8, -0.1, -2)

        let before = World(), first = try before.scan([.init(.picture(guitar), left), .init(.picture(ball), right)])
        let bench = try YapSpaceBench(.init("Ada")), engine = bench.engine, sight = YapSpaceObjectSight(vision) { false }
        let space = try engine.addSpace(name: "Studio", planes: before.planes)
        let dimension = try engine.addDimension("Mine", access: .personal, in: space.id)
        var notes: [YapSpacePin] = []
        for (word, place) in [("Tune it", left), ("Pump it up", right)] {
            let note = try engine.addPin(.note(word), surface: .wall, place: .init(position: place), in: dimension.id)
            let anchor = try XCTUnwrap(sight.anchor(at: note.foot, inScan: first, of: before.planes), word)
            XCTAssertTrue(try engine.stick(note.id, to: anchor, at: note.place.position, in: dimension.id))
            notes.append(note)
        }

        let after = World(moved: YapSpaceTransform(position: [2, 0.3, 5], rotation: .init(angle: 1.9, axis: [0, 1, 0])).matrix)
        let second = try after.scan([.init(.picture(ball), left), .init(.picture(guitar), right)], onItsSide: true)
        try engine.changeSpace(space.id, planes: after.planes, movesPins: true)
        let candidates = try XCTUnwrap(sight.candidates(inScan: second, for: engine.stickingPins(in: space.id).compactMap(\.objectAnchor)))
        XCTAssertEqual(Set(try engine.follow(candidates, in: space.id)), Set(notes.map(\.id)))
        let pins = try engine.pins(in: dimension.id)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(pins.first { $0.id == notes[0].id }).place.position, after.place(right)), 0.12)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(pins.first { $0.id == notes[1].id }).place.position, after.place(left)), 0.12)

        // The guitar was given away, and there is an owl now. Its note goes nowhere.
        let third = try before.scan([.init(.picture(ball), left), .init(.picture(owl), right)])
        try engine.changeSpace(space.id, planes: before.planes, movesPins: true)
        let last = try XCTUnwrap(sight.candidates(inScan: third, for: engine.stickingPins(in: space.id).compactMap(\.objectAnchor)))
        XCTAssertEqual(try engine.follow(last, in: space.id), [notes[1].id])
        XCTAssertEqual(try engine.pins(in: dimension.id).count, 2)
    }
}
