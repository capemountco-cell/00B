import XCTest
@testable import BenterCore

final class PickTests: XCTestCase {
    func testAnalysisMatchesBruteForce() {
        let legs = [
            PickLeg(model: [0.5, 0.3, 0.2], crowd: [0.4, 0.4, 0.2], selected: [true, true, false]),
            PickLeg(model: [0.6, 0.4], crowd: [0.7, 0.3], selected: [false, true]),
            PickLeg(model: [0.25, 0.25, 0.5], crowd: [0.3, 0.3, 0.4], selected: [true, false, true]),
        ]
        let a = PickMath.analyse(legs: legs, base: 0.5, takeout: 0.15)
        XCTAssertEqual(a.combos, 4)
        XCTAssertEqual(a.cost, 2)
        XCTAssertEqual(a.modelProb, 0.8 * 0.4 * 0.75, accuracy: 1e-12)
        XCTAssertEqual(a.crowdProb, 0.8 * 0.3 * 0.7, accuracy: 1e-12)
        // Brute force: each combination pays 0.5 * 0.85 / crowd chance when it comes in.
        var expectedReturn = 0.0
        for i in [0, 1] { for k in [0, 2] {
            let pm = legs[0].model[i] * legs[1].model[1] * legs[2].model[k]
            let pc = legs[0].crowd[i] * legs[1].crowd[1] * legs[2].crowd[k]
            expectedReturn += pm * 0.5 * 0.85 / pc
        } }
        XCTAssertEqual(a.edge, expectedReturn / 2 - 1, accuracy: 1e-12)
        XCTAssertEqual(a.typicalPayout, expectedReturn / a.modelProb, accuracy: 1e-9)
        XCTAssertEqual(a.fairPayout, 2 / a.modelProb, accuracy: 1e-9)
    }

    func testAgreeingWithTheCrowdLosesTheTake() {
        let leg = PickLeg(model: [0.5, 0.5], crowd: [0.5, 0.5], selected: [true, false])
        let a = PickMath.analyse(legs: [leg, leg], base: 1, takeout: 0.2)
        XCTAssertEqual(a.edge, -0.2, accuracy: 1e-12)
        // A carryover equal to half the new money lifts every payout by half.
        let b = PickMath.analyse(legs: [leg, leg], base: 1, takeout: 0.2, carryover: 50_000, pool: 100_000)
        XCTAssertEqual(b.edge, 0.8 * 1.5 - 1, accuracy: 1e-12)
        let none = PickMath.analyse(legs: [PickLeg(model: [1], crowd: [1], selected: [false])], base: 1, takeout: 0.2)
        XCTAssertEqual(none.combos, 0)
    }

    func testSuggestStaysInBudgetAndSpendsWhereItHelps() {
        // Leg one is wide open; leg two has a standout.
        let model = [[0.3, 0.28, 0.22, 0.2], [0.8, 0.1, 0.1], [0.5, 0.3, 0.2]]
        let single = PickMath.suggest(model: model, base: 0.5, budget: 0.5)
        XCTAssertEqual(single.map { $0.filter { $0 }.count }, [1, 1, 1])
        XCTAssertTrue(single[1][0])
        let spread = PickMath.suggest(model: model, base: 0.5, budget: 4)
        let counts = spread.map { $0.filter { $0 }.count }
        XCTAssertLessThanOrEqual(Double(counts.reduce(1, *)) * 0.5, 4)
        XCTAssertEqual(counts[1], 1, "no need to cover against a standout")
        XCTAssertGreaterThan(counts[0], 1)
        func chance(_ sel: [[Bool]]) -> Double {
            zip(model, sel).map { leg, s in zip(leg, s).filter { $0.1 }.map(\.0).reduce(0, +) }.reduce(1, *)
        }
        XCTAssertGreaterThan(chance(spread), chance(single))
        // No budget for even one combination still returns the single ticket shape.
        XCTAssertEqual(PickMath.suggest(model: model, base: 2, budget: 100).map { $0.filter { $0 }.count }, [4, 3, 3])
    }

    func card(_ n: Int) -> (AppState, [Race]) {
        var s = AppState()
        var races: [Race] = []
        for i in 0..<n {
            var r = SampleData.race()
            r.track = "Aqueduct"
            r.raceNumber = 3 + i
            s.upsert(r)
            races.append(r)
        }
        return (s, races)
    }

    func testPlaceRunHitAndCollect() throws {
        var (s, races) = card(3)
        let sel = races.map { [$0.runners[0].id, $0.runners[1].id] }
        let t = try s.placePick(raceIDs: races.map(\.id), selections: sel, base: 0.5, takeout: 0.15)
        XCTAssertEqual(t.cost, 4)
        XCTAssertEqual(t.title, "Pick 3 · Aqueduct R3–R5")
        XCTAssertEqual(t.selectionLabel, "1,2 / 1,2 / 1,2")
        XCTAssertEqual(s.available, 996)
        XCTAssertEqual(s.summary.open, 1)
        XCTAssertEqual(s.progress(of: t), .running(done: 0))
        s.settle(raceID: races[0].id, order: [races[0].runners[1].id])
        s.settle(raceID: races[1].id, order: [races[1].runners[0].id])
        XCTAssertEqual(s.progress(of: s.pickTickets[0]), .running(done: 2))
        s.collectPick(t.id, amount: 100)
        XCTAssertEqual(s.pickTickets[0].status, .open, "can't collect before the last leg")
        s.settle(raceID: races[2].id, order: [races[2].runners[0].id])
        XCTAssertEqual(s.progress(of: s.pickTickets[0]), .hit)
        XCTAssertEqual(s.pickTickets[0].status, .open)
        s.collectPick(t.id, amount: 86.5)
        XCTAssertEqual(s.pickTickets[0].status, .won)
        XCTAssertEqual(s.bankroll, 1000 + 82.5, accuracy: 1e-9)
        XCTAssertEqual(s.summary.won, 1)
        XCTAssertEqual(s.equityCurve.last!.bankroll, 1082.5, accuracy: 1e-9)
    }

    func testMissedLegKillsTheTicketAtOnce() throws {
        var (s, races) = card(4)
        let t = try s.placePick(raceIDs: races.map(\.id), selections: races.map { [$0.runners[0].id] }, base: 1, takeout: 0.2)
        s.settle(raceID: races[1].id, order: [races[1].runners[5].id])
        XCTAssertEqual(s.pickTickets[0].status, .lost)
        XCTAssertEqual(s.bankroll, 999)
        s.collectPick(t.id, amount: 500)
        XCTAssertEqual(s.pickTickets[0].returned, 0)
    }

    func testGuardsAndCleanup() throws {
        var (s, races) = card(3)
        let ids = races.map(\.id)
        let one = races.map { [$0.runners[0].id] }
        XCTAssertThrowsError(try s.placePick(raceIDs: [ids[0]], selections: [one[0]], base: 1, takeout: 0.2))
        XCTAssertThrowsError(try s.placePick(raceIDs: ids, selections: [one[0], [], one[2]], base: 1, takeout: 0.2))
        XCTAssertThrowsError(try s.placePick(raceIDs: ids, selections: one, base: 5000, takeout: 0.2))
        XCTAssertThrowsError(try s.placePick(raceIDs: [ids[0], ids[0]], selections: [one[0], one[0]], base: 1, takeout: 0.2))
        let t = try s.placePick(raceIDs: ids, selections: one, base: 1, takeout: 0.2)
        let u = try s.placePick(raceIDs: ids, selections: one, base: 2, takeout: 0.2)
        s.cancelPick(t.id)
        XCTAssertEqual(s.pickTickets.map(\.id), [u.id])
        s.deleteRace(ids[2])
        XCTAssertTrue(s.pickTickets.isEmpty)
        // Saved data from before tickets existed still loads.
        var object = try JSONSerialization.jsonObject(with: s.encoded()) as! [String: Any]
        object.removeValue(forKey: "picks")
        XCTAssertTrue(try AppState.decode(JSONSerialization.data(withJSONObject: object)).pickTickets.isEmpty)
    }
}
