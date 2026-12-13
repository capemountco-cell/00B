import XCTest
@testable import BenterCore

final class OddsTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(Odds.parse("5-2"), 2.5)
        XCTAssertEqual(Odds.parse("9/5"), 1.8)
        XCTAssertEqual(Odds.parse(" even "), 1)
        XCTAssertEqual(Odds.parse("8"), 8)
        XCTAssertEqual(Odds.parse("3.5"), 3.5)
        XCTAssertNil(Odds.parse(""))
        XCTAssertNil(Odds.parse("abc"))
        XCTAssertNil(Odds.parse("0"))
        XCTAssertNil(Odds.parse("5-0"))
    }

    func testFormat() {
        XCTAssertEqual(Odds.format(2.5), "5-2")
        XCTAssertEqual(Odds.format(1.8), "9-5")
        XCTAssertEqual(Odds.format(8), "8-1")
        XCTAssertEqual(Odds.format(0.5), "1-2")
        XCTAssertEqual(Odds.format(3.7), "3.7-1")
        XCTAssertEqual(Odds.payoutPer2(2.5), 7)
    }
}

final class EngineTests: XCTestCase {
    func testPublicProbsRemoveTakeout() {
        // Board with roughly 20% overround.
        let p = Engine.publicProbabilities(odds: [1, 2, 4, 9])
        XCTAssertEqual(p.reduce(0, +), 1, accuracy: 1e-12)
        XCTAssertGreaterThan(p[0], p[1])
        XCTAssertEqual(p[0] / p[1], (1 / 2.0) / (1 / 3.0), accuracy: 1e-12)
    }

    func testZScoresIgnoreMissing() {
        var a = Runner(number: 1, name: "A"); a.set(.speedLast, 90)
        var b = Runner(number: 2, name: "B"); b.set(.speedLast, 80)
        let c = Runner(number: 3, name: "C")
        let z = Engine.zScores(runners: [a, b, c])
        let k = Factor.allCases.firstIndex(of: .speedLast)!
        XCTAssertEqual(z[0][k], 1, accuracy: 1e-9)
        XCTAssertEqual(z[1][k], -1, accuracy: 1e-9)
        XCTAssertEqual(z[2][k], 0)
    }

    func testCombineReducesToPublic() {
        let pub = [0.5, 0.3, 0.2]
        let c = Engine.combine(fundamental: [0.2, 0.3, 0.5], publicProbs: pub, alpha: 0, beta: 1)
        for i in 0..<3 { XCTAssertEqual(c[i], pub[i], accuracy: 1e-9) }
        let m = Engine.combine(fundamental: [0.2, 0.3, 0.5], publicProbs: pub, alpha: 1, beta: 1)
        XCTAssertEqual(m.reduce(0, +), 1, accuracy: 1e-12)
        XCTAssertGreaterThan(m[2], pub[2])
    }

    func testHarvilleSumsAndMatchesClassic() {
        let p = [0.5, 0.3, 0.2]
        // lambda 1 is plain Harville: P(1 then 2) = 0.5 * 0.3 / 0.5
        XCTAssertEqual(Engine.exactaProb(p, first: 0, second: 1, lambdaSecond: 1), 0.3, accuracy: 1e-12)
        var total = 0.0
        for i in 0..<3 { for j in 0..<3 { total += Engine.exactaProb(p, first: i, second: j, lambdaSecond: 0.81) } }
        XCTAssertEqual(total, 1, accuracy: 1e-9)
        let ps = Engine.placeShowProbs(p, lambdaSecond: 0.81, lambdaThird: 0.65)
        XCTAssertEqual(ps.place.reduce(0, +), 2, accuracy: 1e-9)
        XCTAssertEqual(ps.show.reduce(0, +), 3, accuracy: 1e-9)
        XCTAssertGreaterThan(ps.place[0], p[0])
    }

    func testFlatteningHelpsLongshotsRunSecond() {
        let p = [0.6, 0.3, 0.1]
        let plain = Engine.exactaProb(p, first: 0, second: 2, lambdaSecond: 1)
        let flat = Engine.exactaProb(p, first: 0, second: 2, lambdaSecond: 0.81)
        XCTAssertGreaterThan(flat, plain)
    }

    func testKellySingleBetMatchesFormula() {
        // p 0.3 at 4-1: f = (0.3*5 - 1)/4 = 0.125
        let f = Engine.kellyExclusive(probs: [0.3, 0.7], odds: [4, 0.2])
        XCTAssertEqual(f[0], 0.125, accuracy: 1e-9)
        XCTAssertEqual(f[1], 0)
    }

    func testKellyNoEdgeNoBet() {
        let f = Engine.kellyExclusive(probs: [0.5, 0.5], odds: [0.9, 0.9])
        XCTAssertEqual(f, [0, 0])
    }

    func testKellyTwoOverlays() {
        let f = Engine.kellyExclusive(probs: [0.4, 0.3, 0.3], odds: [2, 3, 1])
        XCTAssertGreaterThan(f[0], 0)
        XCTAssertGreaterThan(f[1], 0)
        XCTAssertEqual(f[2], 0)
        XCTAssertLessThan(f.reduce(0, +), 1)
        // Growth must beat staking the first overlay alone.
        func growth(_ f: [Double]) -> Double {
            let p = [0.4, 0.3, 0.3], o = [2.0, 3.0, 1.0]
            let total = f.reduce(0, +)
            return (0..<3).reduce(0) { $0 + p[$1] * log(1 - total + f[$1] * (o[$1] + 1)) }
        }
        XCTAssertGreaterThan(growth(f), growth([0.1, 0, 0]))
    }

    func testQuotesRespectLimits() {
        var params = ModelParams()
        params.minEdge = 0
        let race = SampleData.race()
        let qs = Engine.quotes(race: race, params: params, bankroll: 1000)
        XCTAssertEqual(qs.count, 8)
        XCTAssertEqual(qs.map(\.modelProb).reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(qs.map(\.stake).reduce(0, +), 1000 * params.maxRaceFraction + 1e-9)
        for q in qs where q.stake > 0 { XCTAssertGreaterThan(q.edge, 0) }
    }

    func testScratchAndMissingOdds() {
        var race = SampleData.race()
        race.runners[0].scratched = true
        race.runners[1].odds = nil
        let qs = Engine.quotes(race: race, params: ModelParams(), bankroll: 1000)
        XCTAssertEqual(qs.count, 7)
        let q = qs.first { $0.id == race.runners[1].id }!
        XCTAssertTrue(q.oddsAreEstimated)
        XCTAssertEqual(q.stake, 0)
    }

    func testExactaEdge() {
        XCTAssertEqual(Engine.edge(prob: 0.1, payoutPer2: 30, haircut: 0), 0.5, accuracy: 1e-12)
        XCTAssertLessThan(Engine.edge(prob: 0.1, payoutPer2: 30, haircut: 0.1), 0.5)
    }
}

final class TrainerTests: XCTestCase {
    /// Simulated races where speed truly matters and the crowd only half sees it.
    func makeRaces(_ count: Int, seed: UInt64) -> [Race] {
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
                let s = (speed - 80) / 5.77
                strength.append(1.0 * s)
                var r = Runner(number: i + 1, name: "H\(i)")
                r.set(.speedAvg, speed)
                runners.append(r)
            }
            let trueP = Engine.softmax(strength)
            let crowd = Engine.softmax(strength.map { $0 * 0.5 })
            for i in 0..<8 { runners[i].odds = 0.83 / crowd[i] - 1 }
            var u = rnd(), w = 0
            for i in 0..<8 { if u < trueP[i] { w = i; break }; u -= trueP[i]; w = i }
            races.append(Race(track: "Sim", raceNumber: n, runners: runners, finishOrder: [runners[w].id]))
        }
        return races
    }

    func testTrainingBeatsPublic() {
        let races = makeRaces(400, seed: 7)
        var state = AppState()
        state.races = races
        let before = state.fitReport
        XCTAssertTrue(state.train())
        let after = state.fitReport
        XCTAssertEqual(state.params.trainedOnRaces, 400)
        XCTAssertLessThan(after.lossModel, before.lossModel)
        XCTAssertLessThan(after.lossModel, after.lossPublic)
        XCTAssertGreaterThan(after.r2Model, after.r2Public)
        XCTAssertGreaterThan(state.params.weight(.speedAvg), 0.2)
        // Holds up on races it has not seen.
        let fresh = Trainer.report(Trainer.trainingSet(from: makeRaces(400, seed: 99)), params: state.params)
        XCTAssertLessThan(fresh.lossModel, fresh.lossPublic)
    }

    func testTooFewRacesLeavesParamsAlone() {
        var state = AppState()
        state.races = makeRaces(5, seed: 3)
        XCTAssertFalse(state.train())
        XCTAssertEqual(state.params, ModelParams())
    }

    func testCalibrationCountsEveryRunner() {
        var state = AppState()
        state.races = makeRaces(50, seed: 11)
        let cal = state.calibration
        XCTAssertEqual(cal.map(\.count).reduce(0, +), 400)
        let wins = cal.reduce(0.0) { $0 + $1.winRate * Double($1.count) }
        XCTAssertEqual(wins, 50, accuracy: 1e-6)
    }
}

final class LedgerTests: XCTestCase {
    func fresh() -> (AppState, Race) {
        var s = AppState()
        let race = SampleData.race()
        s.upsert(race)
        return (s, race)
    }

    func testWinBetPaysAtClosingOdds() throws {
        var (s, race) = fresh()
        let pick = race.runners[2]
        let bet = try s.placeBet(raceID: race.id, runnerID: pick.id, kind: .win, stake: 20)
        XCTAssertEqual(bet.oddsAtBet, 8)
        XCTAssertEqual(s.available, 980)
        XCTAssertEqual(s.bankroll, 1000)
        // The price shortens to 6-1 by the off.
        var r = s.race(race.id)!
        r.runners[2].odds = 6
        s.upsert(r)
        s.settle(raceID: race.id, order: [pick.id, race.runners[1].id, race.runners[0].id])
        let done = s.bets[0]
        XCTAssertEqual(done.status, .won)
        XCTAssertEqual(done.returned, 140)
        XCTAssertEqual(done.closingOdds, 6)
        XCTAssertEqual(done.oddsDrift!, 7.0 / 9.0 - 1, accuracy: 1e-12)
        XCTAssertEqual(s.bankroll, 1120)
        XCTAssertEqual(s.summary.roi, 6, accuracy: 1e-12)
        XCTAssertEqual(s.equityCurve.last?.bankroll, 1120)
    }

    func testPlaceShowExactaAndLosers() throws {
        var (s, race) = fresh()
        let a = race.runners[0], b = race.runners[1], c = race.runners[2]
        let place = try s.placeBet(raceID: race.id, runnerID: b.id, kind: .place, stake: 10)
        let show = try s.placeBet(raceID: race.id, runnerID: c.id, kind: .show, stake: 10)
        let loser = try s.placeBet(raceID: race.id, runnerID: race.runners[5].id, kind: .win, stake: 10)
        let ex = try s.placeExacta(raceID: race.id, first: a.id, second: b.id, stake: 4, probablePayoutPer2: 40)
        XCTAssertGreaterThan(ex.modelProb, 0)
        s.settle(raceID: race.id, order: [a.id, b.id, c.id], payoutPer2: [place.id: 3.6, show.id: 2.8, ex.id: 36])
        func bet(_ id: UUID) -> Bet { s.bets.first { $0.id == id }! }
        XCTAssertEqual(bet(place.id).returned, 18, accuracy: 1e-9)
        XCTAssertEqual(bet(show.id).returned, 14, accuracy: 1e-9)
        XCTAssertEqual(bet(ex.id).returned, 72, accuracy: 1e-9)
        XCTAssertEqual(bet(loser.id).status, .lost)
        XCTAssertEqual(s.summary.settled, 4)
        XCTAssertEqual(s.summary.won, 3)
        XCTAssertEqual(s.bankroll, 1000 + 8 + 4 + 68 - 10, accuracy: 1e-9)
    }

    func testGuards() throws {
        var (s, race) = fresh()
        let id = race.runners[0].id
        XCTAssertThrowsError(try s.placeBet(raceID: race.id, runnerID: id, kind: .win, stake: 0))
        XCTAssertThrowsError(try s.placeBet(raceID: race.id, runnerID: id, kind: .win, stake: 5000))
        XCTAssertThrowsError(try s.placeExacta(raceID: race.id, first: id, second: id, stake: 2, probablePayoutPer2: 20))
        s.settle(raceID: race.id, order: [id])
        XCTAssertThrowsError(try s.placeBet(raceID: race.id, runnerID: id, kind: .win, stake: 5))
    }

    func testScratchVoidsAndDeleteKeepsHistory() throws {
        var (s, race) = fresh()
        let bet = try s.placeBet(raceID: race.id, runnerID: race.runners[3].id, kind: .win, stake: 10)
        var r = s.race(race.id)!
        r.runners[3].scratched = true
        s.upsert(r)
        s.settle(raceID: race.id, order: [race.runners[0].id])
        XCTAssertEqual(s.bets.first { $0.id == bet.id }?.status, .void)
        XCTAssertEqual(s.bankroll, 1000)
        s.deleteRace(race.id)
        XCTAssertEqual(s.bets.count, 1)
        XCTAssertTrue(s.races.isEmpty)
    }

    func testSaveLoadRoundTrip() throws {
        var (s, race) = fresh()
        try s.placeBet(raceID: race.id, runnerID: race.runners[0].id, kind: .win, stake: 10)
        s.onboarded = true
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("benter-\(UUID().uuidString)/state.json")
        try s.save(to: url)
        let back = AppState.load(from: url)
        XCTAssertEqual(back?.races.count, 1)
        XCTAssertEqual(back?.bets.first?.stake, 10)
        XCTAssertEqual(back?.onboarded, true)
        XCTAssertEqual(back?.params, s.params)
    }

    func testImportedCard() throws {
        let json = """
        {"track":"Aqueduct","race_number":3,"distance":"1 mile","surface":"Dirt","runners":[
          {"number":1,"name":"First One","odds":"5-2","morning_line":"3-1","jockey":"J. Doe","speed_last":88},
          {"number":2,"name":"  ","odds":"9-5"},
          {"number":3,"name":"Third","odds":"n/a","scratched":true}]}
        """
        let card = try JSONDecoder().decode(ImportedCard.self, from: Data(json.utf8))
        let race = card.race()
        XCTAssertEqual(race.track, "Aqueduct")
        XCTAssertEqual(race.runners.count, 2)
        XCTAssertEqual(race.runners[0].odds, 2.5)
        XCTAssertEqual(race.runners[0].morningLine, 3)
        XCTAssertEqual(race.runners[0].value(.speedLast), 88)
        XCTAssertNil(race.runners[1].odds)
        XCTAssertTrue(race.runners[1].scratched)
    }
}
