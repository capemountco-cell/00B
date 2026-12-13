import XCTest
@testable import BenterCore

final class DistanceTests: XCTestCase {
    func testParsing() {
        XCTAssertEqual(Distance.meters(from: "6 furlongs")!, 6 * 201.168, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "5.5f")!, 5.5 * 201.168, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "6 1/2 Furlongs")!, 6.5 * 201.168, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "1 mile")!, 1609.344, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "1 1/16 miles")!, 1.0625 * 1609.344, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "1m 70y")!, 1609.344 + 70 * 0.9144, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "1 mile 70 yards")!, 1609.344 + 70 * 0.9144, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "1200m")!, 1200, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "1,400 metres")!, 1400, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "About 7 furlongs")!, 7 * 201.168, accuracy: 0.01)
        XCTAssertEqual(Distance.meters(from: "7")!, 7 * 201.168, accuracy: 0.01)
        XCTAssertNil(Distance.meters(from: ""))
        XCTAssertNil(Distance.meters(from: "Dirt"))
        XCTAssertNil(Distance.meters(from: "turf"))
    }

    func testPerformanceScale() {
        XCTAssertEqual(PastRun.performance(position: 1, fieldSize: 8), 0.5)
        XCTAssertEqual(PastRun.performance(position: 8, fieldSize: 8), -0.5)
        XCTAssertEqual(PastRun.performance(position: 4.5, fieldSize: 8), 0, accuracy: 1e-12)
    }

    func testHorseKey() {
        XCTAssertEqual(HorseProfile.key("  Quiet Ledger "), HorseProfile.key("quiet-ledger"))
        XCTAssertNil(HorseProfile.key("Runner 3"))
        XCTAssertNil(HorseProfile.key("  "))
        XCTAssertNotNil(HorseProfile.key("Runner Up"))
    }

    func run(_ m: Double, _ p: Double, day: Double = 0) -> PastRun {
        PastRun(date: Date(timeIntervalSince1970: day * 86400), meters: m, performance: p)
    }

    func testNoRunsNoEstimate() {
        XCTAssertNil(DistancePreference.estimate(runs: [], at: 1200))
    }

    func testTackPointsHoldSparseDataFlat() {
        // Two runs: great at 1000 m, poor at 1400 m.
        let few = [run(1000, 0.4), run(1400, -0.4)]
        let short = DistancePreference.estimate(runs: few, at: 1000)!
        let long = DistancePreference.estimate(runs: few, at: 1400)!
        XCTAssertGreaterThan(short, long)
        XCTAssertLessThan(abs(short), 0.25)
        // The same pattern repeated ten times earns a much stronger opinion.
        let many = (0..<10).flatMap { _ in few }
        let strong = DistancePreference.estimate(runs: many, at: 1000)!
        XCTAssertGreaterThan(strong, short)
        XCTAssertLessThanOrEqual(strong, 0.45)
    }

    func testEstimateIsRelativeToTheHorsesOwnAverage() {
        let good = [run(1200, 0.4), run(1200, 0.5), run(1200, 0.3)]
        XCTAssertEqual(DistancePreference.estimate(runs: good, at: 1200)!, 0, accuracy: 0.05)
    }

    func testNoDipInTheMiddle() {
        // Good at both ends, bad in the middle would be a valley; the curve must not have one.
        var runs: [PastRun] = []
        for _ in 0..<6 { runs += [run(1000, 0.4), run(1400, -0.45), run(1800, 0.4)] }
        let xs = stride(from: 900.0, through: 1900.0, by: 50).map { DistancePreference.estimate(runs: runs, at: $0)! }
        for i in 1..<(xs.count - 1) {
            XCTAssertFalse(xs[i] < xs[i - 1] - 1e-9 && xs[i] < xs[i + 1] - 1e-9, "valley at index \(i)")
        }
    }

    func testPeakSitsAtThePreferredTrip() {
        var runs: [PastRun] = []
        for _ in 0..<8 { runs += [run(1000, -0.3), run(1400, 0.4), run(1800, -0.3)] }
        let mid = DistancePreference.estimate(runs: runs, at: 1400)!
        XCTAssertGreaterThan(mid, DistancePreference.estimate(runs: runs, at: 1000)!)
        XCTAssertGreaterThan(mid, DistancePreference.estimate(runs: runs, at: 1800)!)
        XCTAssertGreaterThan(mid, 0.1)
    }
}

final class ResearchTests: XCTestCase {
    func sim(_ count: Int, seed: UInt64, crowdSees: Double = 0.5) -> [Race] {
        var state = seed
        func rnd() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
        var races: [Race] = []
        for n in 0..<count {
            var runners: [Runner] = []
            var strength: [Double] = []
            for i in 0..<8 {
                let speed = 70 + rnd() * 20
                strength.append((speed - 80) / 5.77)
                var r = Runner(number: i + 1, name: "H\(i)")
                r.set(.speedAvg, speed)
                runners.append(r)
            }
            let crowd = Engine.softmax(strength.map { $0 * crowdSees })
            for i in 0..<8 { runners[i].odds = 0.83 / crowd[i] - 1 }
            // Draw a full finishing order by sampling without replacement.
            var left = Array(0..<8), order: [UUID] = []
            for _ in 0..<3 {
                let p = Engine.softmax(left.map { strength[$0] })
                var u = rnd(), pick = left.count - 1
                for (k, pk) in p.enumerated() { if u < pk { pick = k; break }; u -= pk }
                order.append(runners[left[pick]].id)
                left.remove(at: pick)
            }
            races.append(Race(track: "Sim", raceNumber: n, date: Date(timeIntervalSince1970: Double(n) * 3600),
                              runners: runners, finishOrder: order))
        }
        return races
    }

    func testExplosionTriplesTheData() {
        let races = sim(10, seed: 1)
        XCTAssertEqual(Trainer.trainingSet(from: races).count, 10)
        let exploded = Trainer.explodedSet(from: races)
        XCTAssertEqual(exploded.count, 30)
        XCTAssertEqual(exploded.map { $0.z.count }.sorted().first, 6)
        for r in exploded { XCTAssertEqual(r.publicProbs.reduce(0, +), 1, accuracy: 1e-9) }
        XCTAssertEqual(Trainer.explodedSet(from: races, depth: 1).count, 10)
    }

    func testExplosionRecoversTheWeightBetterOnSmallSamples() {
        // True weight on the speed z-score is about 1. Average the error over several small samples.
        let k = Factor.allCases.firstIndex(of: .speedAvg)!
        let prior = Factor.allCases.map { $0.defaultWeight }
        var errWinners = 0.0, errExploded = 0.0
        for seed in 1...12 {
            let races = sim(30, seed: UInt64(seed) * 977)
            let a = Trainer.fitWeights(Trainer.trainingSet(from: races), prior: prior)[k]
            let b = Trainer.fitWeights(Trainer.explodedSet(from: races), prior: prior)[k]
            errWinners += abs(a - 1)
            errExploded += abs(b - 1)
        }
        XCTAssertLessThan(errExploded, errWinners)
    }

    func testEvidenceNeedsEnoughRaces() {
        var s = AppState()
        s.races = sim(10, seed: 5)
        s.refreshEvidence()
        XCTAssertEqual(s.evidence?.tested, 0)
        XCTAssertEqual(s.effectiveKellyFraction, Evidence.floor)
    }

    func testEvidenceRewardsAModelThatBeatsTheCrowd() {
        var s = AppState()
        s.races = sim(1000, seed: 21)
        s.refreshEvidence()
        let e = s.evidence!
        XCTAssertEqual(e.races, 1000)
        XCTAssertEqual(e.tested, 200)
        XCTAssertTrue(e.beatsCrowd)
        XCTAssertLessThan(e.calibrationError, 0.03)
        XCTAssertEqual(e.kellyFraction, 0.5 * 1000.0 / 1200.0, accuracy: 1e-12)
        // Your ceiling still applies, and switching the rule off restores your own number.
        XCTAssertEqual(s.effectiveKellyFraction, 0.25)
        s.params.kellyFraction = 0.5
        XCTAssertEqual(s.effectiveKellyFraction, 0.5 * 1000.0 / 1200.0, accuracy: 1e-12)
        s.params.autoKelly = false
        XCTAssertEqual(s.effectiveKellyFraction, 0.5)
    }

    func testEvidenceStaysSmallWhenTheCrowdAlreadyKnows() {
        // The crowd prices speed perfectly, so there is nothing left for the model to add.
        var s = AppState()
        s.races = sim(300, seed: 33, crowdSees: 1.0)
        s.refreshEvidence()
        XCTAssertEqual(Evidence.fraction(races: 300, beatsCrowd: false), Evidence.floor)
        XCTAssertLessThanOrEqual(s.evidence!.r2Model, s.evidence!.r2Public + 0.01)
    }

    func testSmallStakesBecomeTheTwoDollarMinimum() {
        var s = AppState()
        s.params.minEdge = 0
        let race = SampleData.race()
        s.upsert(race)
        let qs = s.quotes(for: race)
        for q in qs where q.stake > 0 { XCTAssertGreaterThanOrEqual(q.stake, 2) }
    }

    func testSettlingFilesRunsAndFitIgnoresTheFuture() throws {
        var s = AppState()
        var first = SampleData.race()
        first.date = Date(timeIntervalSince1970: 1000)
        s.upsert(first)
        s.settle(raceID: first.id, order: [first.runners[0].id, first.runners[1].id, first.runners[2].id])
        let profile = s.profile(for: "Quiet Ledger")!
        XCTAssertEqual(profile.runs.count, 1)
        XCTAssertEqual(profile.runs[0].performance, 0.5)
        XCTAssertEqual(profile.runs[0].meters, 6 * 201.168, accuracy: 0.01)
        XCTAssertEqual(s.profile(for: "Tall Order")!.runs[0].performance, PastRun.performance(position: 6, fieldSize: 8))
        // Settling the same race again does not duplicate the run.
        s.settle(raceID: first.id, order: [first.runners[0].id])
        XCTAssertEqual(s.profile(for: "Quiet Ledger")!.runs.count, 1)

        // The race itself never sees its own result.
        XCTAssertNil(s.distanceFit(for: first.runners[0], in: s.race(first.id)!))
        // A later race does.
        var later = SampleData.race()
        later.date = Date(timeIntervalSince1970: 5000)
        s.upsert(later)
        XCTAssertNotNil(s.distanceFit(for: later.runners[0], in: later))
        XCTAssertNotNil(s.enriched(later).runners[0].value(.distanceFit))
        // An earlier one does not.
        var earlier = SampleData.race()
        earlier.date = Date(timeIntervalSince1970: 10)
        XCTAssertNil(s.distanceFit(for: earlier.runners[0], in: earlier))
    }

    func testManualRunsAndRemoval() {
        var s = AppState()
        let run = PastRun(date: Date(timeIntervalSince1970: 1), meters: 1200, performance: 0.3)
        s.addRun(horse: "Paper Kite", run: run)
        s.addRun(horse: "paper kite", run: PastRun(date: Date(timeIntervalSince1970: 2), meters: 1600, performance: -0.2))
        XCTAssertEqual(s.profile(for: "PAPER KITE")?.runs.count, 2)
        s.addRun(horse: "Runner 4", run: run)
        XCTAssertNil(s.profile(for: "Runner 4"))
        s.removeRun(horse: "Paper Kite", runID: run.id)
        XCTAssertEqual(s.profile(for: "Paper Kite")?.runs.count, 1)
    }

    func testOldSavedDataStillLoads() throws {
        // State saved before horses, evidence and autoKelly existed.
        var s = AppState()
        s.upsert(SampleData.race())
        var object = try JSONSerialization.jsonObject(with: s.encoded()) as! [String: Any]
        object.removeValue(forKey: "horses")
        object.removeValue(forKey: "evidence")
        var params = object["params"] as! [String: Any]
        params.removeValue(forKey: "autoKelly")
        var weights = params["weights"] as! [String: Any]
        weights.removeValue(forKey: "distanceFit")
        params["weights"] = weights
        object["params"] = params
        let back = try AppState.decode(JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(back.races.count, 1)
        XCTAssertTrue(back.params.sizesByEvidence)
        XCTAssertEqual(back.params.weight(.distanceFit), Factor.distanceFit.defaultWeight)
        XCTAssertEqual(back.quotes(for: back.races[0]).count, 8)
    }
}
