import XCTest
@testable import WatchCore

/// The labels of a motion recording: what a set detector learns from.
final class RecordingTests: XCTestCase {
    func workout() -> ActiveWorkout {
        let bench = [SetRow(w: 40, r: 10, sec: nil, done: false, warmup: true, at: nil),
                     SetRow(w: 80, r: 8, sec: nil, done: false, warmup: false, at: nil, sid: "a1"),
                     SetRow(w: 80, r: 8, sec: nil, done: false, warmup: false, at: nil, sid: "a2")]
        let row = [SetRow(w: 30, r: 12, sec: nil, done: false, warmup: false, at: nil,
                          sides: Sides(L: SideRow(w: 32, r: 11, done: false), R: SideRow(w: 30, r: 12, done: false)))]
        return ActiveWorkout(id: "w1", name: "Push", unit: "kg", cur: 0, restSec: 90, rest: nil,
                             entries: [Entry(id: "0025", name: "Bench Press", mode: "reps", restSec: nil, last: nil, sets: bench),
                                       Entry(id: "0293", name: "One-Arm Row", mode: "reps", restSec: nil, last: nil, sets: row, unit: "lb")],
                             start: 0)
    }

    func testTheNameIsTheOnePhoneAndServerTake() {
        let name = Recording.name(at: Date(timeIntervalSince1970: 1_760_724_900), timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(name, "opengym-20251017-181500")
    }

    func testAStartCarriesTheTargetAndCountsLikeTheScreen() {
        let l = Recording.setStart(workout(), entry: 0, set: 1, side: nil, at: 5000, off: 0)
        XCTAssertEqual(l["type"] as? String, "setStart")
        XCTAssertEqual(l["exId"] as? String, "0025")
        XCTAssertEqual(l["set"] as? Int, 1)      // the warm-up is not one of them
        XCTAssertEqual(l["sets"] as? Int, 2)
        XCTAssertEqual(l["w"] as? Double, 80)
        XCTAssertEqual(l["reps"] as? Double, 8)
        XCTAssertNil(l["side"])
        XCTAssertNil(l["sec"])
    }

    func testAStartOfOneSideHasThatSidesNumbersAndTheExercisesOwnUnit() {
        let l = Recording.setStart(workout(), entry: 1, set: 0, side: "L", at: 5000, off: 0)
        XCTAssertEqual(l["w"] as? Double, 32)
        XCTAssertEqual(l["reps"] as? Double, 11)
        XCTAssertEqual(l["side"] as? String, "L")
        XCTAssertEqual(l["unit"] as? String, "lb")
    }

    func testADoneHasWhatWasLoggedAtTheTimeKeptOnTheSet() throws {
        var s = SessionState()
        s.workout = workout()
        let (next, event) = SessionCore.tick(s, entry: 0, set: 1, w: 82.5, r: 6, at: 9000, id: "e1", off: 1500)
        let l = try XCTUnwrap(Recording.setEnd(XCTUnwrap(event), in: workout(), started: true))
        XCTAssertEqual(l["type"] as? String, "setEnd")
        XCTAssertEqual(l["w"] as? Double, 82.5)
        XCTAssertEqual(l["reps"] as? Double, 6)
        XCTAssertEqual(l["started"] as? Bool, true)
        XCTAssertEqual(l["at"] as? Double, next.workout?.entries[0].sets[1].at)
        XCTAssertEqual(l["at"] as? Double, 7500)
    }

    func testACountKeepsWhatDoneLoggedAndTheSetItBelongsTo() throws {
        var s = SessionState()
        s.workout = workout()
        let (_, event) = SessionCore.tick(s, entry: 1, set: 0, side: "L", w: 32, r: 11, at: 9000, id: "e1", off: 0)
        let end = try XCTUnwrap(Recording.setEnd(XCTUnwrap(event), in: workout(), started: true))
        let l = Recording.setReps(end, counted: 9)
        XCTAssertEqual(l["type"] as? String, "setReps")
        XCTAssertEqual(l["reps"] as? Double, 9)
        XCTAssertEqual(l["logged"] as? Double, 11)
        XCTAssertEqual(l["at"] as? Double, end["at"] as? Double)
        XCTAssertEqual(l["side"] as? String, "L")
        XCTAssertEqual(l["exId"] as? String, "0293")
        XCTAssertNil(l["started"])
    }

    func testEachSetAndSideHasItsOwnKey() {
        let w = workout()
        let keys = [Recording.key(w, entry: 0, set: 0, side: nil), Recording.key(w, entry: 0, set: 1, side: nil),
                    Recording.key(w, entry: 1, set: 0, side: "L"), Recording.key(w, entry: 1, set: 0, side: "R")]
        XCTAssertFalse(keys.contains(nil))
        XCTAssertEqual(Set(keys).count, 4)
        XCTAssertNil(Recording.key(w, entry: 0, set: 9, side: nil))
    }
}
