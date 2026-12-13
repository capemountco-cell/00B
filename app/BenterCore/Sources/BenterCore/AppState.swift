import Foundation

public struct LedgerSummary: Equatable, Sendable {
    public var settled = 0
    public var open = 0
    public var won = 0
    public var staked = 0.0
    public var returned = 0.0
    public var openStake = 0.0
    public var meanDrift: Double?
    public var profit: Double { returned - staked }
    public var roi: Double { staked > 0 ? profit / staked : 0 }
    public var hitRate: Double { settled > 0 ? Double(won) / Double(settled) : 0 }
}

public struct CalibrationBucket: Identifiable, Equatable, Sendable {
    public var lower: Double
    public var upper: Double
    public var count: Int
    public var meanPredicted: Double
    public var winRate: Double
    public var id: Double { lower }
}

public struct EquityPoint: Identifiable, Equatable, Sendable {
    public var index: Int
    public var date: Date
    public var bankroll: Double
    public var id: Int { index }
}

/// How the fitting method did on races it had not seen: trained on the earlier 80%, scored on the latest 20%.
public struct Evidence: Codable, Equatable, Sendable {
    public var races: Int
    public var tested: Int
    public var lossModel: Double
    public var lossPublic: Double
    public var lossUniform: Double
    /// Average gap between predicted and actual win rates on the unseen races (0 is perfect).
    public var calibrationError: Double
    /// Share of full Kelly the evidence supports.
    public var kellyFraction: Double

    public var r2Model: Double { lossUniform > 0 ? 1 - lossModel / lossUniform : 0 }
    public var r2Public: Double { lossUniform > 0 ? 1 - lossPublic / lossUniform : 0 }
    public var beatsCrowd: Bool { tested > 0 && lossModel < lossPublic }

    public static let minimumRaces = 25
    public static let floor = 0.10

    /// Small until unseen races show the model ahead of the odds, then growing slowly with sample size.
    public static func fraction(races: Int, beatsCrowd: Bool) -> Double {
        guard beatsCrowd else { return floor }
        return min(0.5, max(floor, 0.5 * Double(races) / Double(races + 200)))
    }
}

/// Everything the app saves.
public struct AppState: Codable, Equatable, Sendable {
    public var races: [Race] = []
    public var bets: [Bet] = []
    public var params = ModelParams()
    public var startingBankroll: Double = 1000
    public var onboarded = false
    public var updatedAt = Date()
    /// Past runs by horse, keyed by `HorseProfile.key`.
    public var horses: [String: HorseProfile]?
    public var evidence: Evidence?
    /// Multi-race tickets (Pick 3 to Pick 6).
    public var picks: [PickTicket]?

    public init() {}

    // MARK: Money

    public var summary: LedgerSummary {
        var s = LedgerSummary()
        var drifts: [Double] = []
        for b in bets {
            switch b.status {
            case .open: s.open += 1; s.openStake += b.stake
            case .void: break
            case .won, .lost:
                s.settled += 1
                s.staked += b.stake
                s.returned += b.returned
                if b.status == .won { s.won += 1 }
                if let d = b.oddsDrift { drifts.append(d) }
            }
        }
        for t in pickTickets {
            switch t.status {
            case .open: s.open += 1; s.openStake += t.cost
            case .void: break
            case .won, .lost:
                s.settled += 1
                s.staked += t.cost
                s.returned += t.returned
                if t.status == .won { s.won += 1 }
            }
        }
        if !drifts.isEmpty { s.meanDrift = drifts.reduce(0, +) / Double(drifts.count) }
        return s
    }

    /// Settled results applied; open stakes still count as yours.
    public var bankroll: Double { startingBankroll + summary.profit }
    /// What is free to stake right now.
    public var available: Double { bankroll - summary.openStake }

    public var equityCurve: [EquityPoint] {
        var done: [(date: Date, profit: Double)] = bets.filter { $0.status == .won || $0.status == .lost }
            .map { ($0.settledAt ?? $0.placedAt, $0.profit) }
        done += pickTickets.filter { $0.status == .won || $0.status == .lost }.map { ($0.settledAt ?? $0.placedAt, $0.profit) }
        done.sort { $0.date < $1.date }
        var running = startingBankroll
        var pts = [EquityPoint(index: 0, date: done.first?.date ?? updatedAt, bankroll: running)]
        for (i, d) in done.enumerated() {
            running += d.profit
            pts.append(EquityPoint(index: i + 1, date: d.date, bankroll: running))
        }
        return pts
    }

    // MARK: Races

    public func race(_ id: UUID) -> Race? { races.first { $0.id == id } }

    public mutating func upsert(_ race: Race) {
        if let i = races.firstIndex(where: { $0.id == race.id }) { races[i] = race } else { races.insert(race, at: 0) }
        updatedAt = Date()
    }

    /// Removes the race; its unsettled bets go with it, settled ones stay in the ledger.
    public mutating func deleteRace(_ id: UUID) {
        races.removeAll { $0.id == id }
        bets.removeAll { $0.raceID == id && $0.status == .open }
        if picks != nil { picks = pickTickets.filter { !($0.status == .open && $0.raceIDs.contains(id)) } }
        updatedAt = Date()
    }

    /// The Kelly share actually used: your ceiling, cut back to what the evidence supports.
    public var effectiveKellyFraction: Double {
        guard params.sizesByEvidence else { return params.kellyFraction }
        return min(params.kellyFraction, evidence?.kellyFraction ?? Evidence.floor)
    }

    public func quotes(for race: Race) -> [RunnerQuote] {
        var p = params
        p.kellyFraction = effectiveKellyFraction
        return Engine.quotes(race: enriched(race), params: p, bankroll: available)
    }

    // MARK: Horses

    public func profile(for name: String) -> HorseProfile? {
        HorseProfile.key(name).flatMap { horses?[$0] }
    }

    /// Distance fit for a runner in this race, from runs strictly before it.
    public func distanceFit(for runner: Runner, in race: Race) -> Double? {
        guard let meters = Distance.meters(from: race.distance), let profile = profile(for: runner.name) else { return nil }
        let earlier = profile.runs.filter { $0.raceID != race.id && $0.date < race.date }
        return DistancePreference.estimate(runs: earlier, at: meters)
    }

    /// The race with each runner's distance fit filled in from its recorded runs.
    public func enriched(_ race: Race) -> Race {
        guard horses?.isEmpty == false, Distance.meters(from: race.distance) != nil else { return race }
        var out = race
        for i in out.runners.indices {
            out.runners[i].set(.distanceFit, distanceFit(for: out.runners[i], in: race))
        }
        return out
    }

    public mutating func addRun(horse name: String, run: PastRun) {
        guard let key = HorseProfile.key(name) else { return }
        var all = horses ?? [:]
        var profile = all[key] ?? HorseProfile(name: name)
        profile.runs.removeAll { $0.id == run.id || ($0.raceID != nil && $0.raceID == run.raceID) }
        profile.runs.append(run)
        profile.runs.sort { $0.date < $1.date }
        all[key] = profile
        horses = all
        updatedAt = Date()
    }

    public mutating func removeRun(horse name: String, runID: UUID) {
        guard let key = HorseProfile.key(name), var profile = horses?[key] else { return }
        profile.runs.removeAll { $0.id == runID }
        horses?[key] = profile.runs.isEmpty ? nil : profile
        updatedAt = Date()
    }

    /// Files every runner's result from an official race under its horse.
    mutating func recordRuns(from race: Race) {
        guard let meters = Distance.meters(from: race.distance) else { return }
        let field = race.active
        let n = field.count
        guard n >= 2 else { return }
        let placed = Array(race.finishOrder.prefix(3))
        // Unplaced horses share the average of the positions we did not record.
        let unplaced = Double(placed.count + 1 + n) / 2
        for r in field {
            let position = placed.firstIndex(of: r.id).map { Double($0 + 1) } ?? unplaced
            addRun(horse: r.name, run: PastRun(date: race.date, meters: meters,
                                               performance: PastRun.performance(position: position, fieldSize: n),
                                               raceID: race.id))
        }
    }

    // MARK: Evidence

    /// Retrains on the earlier 80% of official races and scores the result on the latest 20%.
    public mutating func refreshEvidence() {
        let races = settledRaces.sorted { $0.date < $1.date }.map(enriched)
        guard races.count >= Evidence.minimumRaces else {
            evidence = Evidence(races: races.count, tested: 0, lossModel: 0, lossPublic: 0, lossUniform: 0,
                                calibrationError: 0, kellyFraction: Evidence.floor)
            return
        }
        let cut = Int((Double(races.count) * 0.8).rounded(.down))
        let fitted = Trainer.fit(races: Array(races[..<cut]), base: ModelParams())
        let test = Array(races[cut...])
        let report = Trainer.report(Trainer.trainingSet(from: test), params: fitted)
        let buckets = AppState.calibration(races: test, params: fitted)
        let total = Double(buckets.map(\.count).reduce(0, +))
        let ece = total > 0 ? buckets.reduce(0.0) { $0 + Double($1.count) / total * abs($1.winRate - $1.meanPredicted) } : 0
        let beats = report.lossModel < report.lossPublic
        evidence = Evidence(races: races.count, tested: test.count, lossModel: report.lossModel, lossPublic: report.lossPublic,
                            lossUniform: report.lossUniform, calibrationError: ece,
                            kellyFraction: Evidence.fraction(races: races.count, beatsCrowd: beats))
    }

    // MARK: Bets

    public enum BetError: Error, Equatable { case raceSettled, badStake, notEnoughBankroll, unknownRunner }

    /// Logs a win, place or show bet at the current board price.
    @discardableResult
    public mutating func placeBet(raceID: UUID, runnerID: UUID, kind: BetKind, stake: Double, now: Date = Date()) throws -> Bet {
        guard let race = race(raceID), let runner = race.runner(runnerID), !runner.scratched else { throw BetError.unknownRunner }
        guard !race.isSettled else { throw BetError.raceSettled }
        guard stake >= 1, stake.isFinite else { throw BetError.badStake }
        guard stake <= available + 1e-9 else { throw BetError.notEnoughBankroll }
        guard let q = quotes(for: race).first(where: { $0.id == runnerID }) else { throw BetError.unknownRunner }
        let prob: Double
        switch kind {
        case .place: prob = q.placeProb
        case .show: prob = q.showProb
        default: prob = q.modelProb
        }
        let bet = Bet(raceID: raceID, raceTitle: race.title, kind: kind, selection: [runnerID],
                      selectionLabel: "#\(runner.number) \(runner.name)", stake: stake, oddsAtBet: q.odds,
                      modelProb: prob, publicProb: q.publicProb, edge: kind == .win ? q.edge : 0, placedAt: now)
        bets.insert(bet, at: 0)
        updatedAt = now
        return bet
    }

    /// Logs an exacta at the probable $2 payout you read off the board.
    @discardableResult
    public mutating func placeExacta(raceID: UUID, first: UUID, second: UUID, stake: Double, probablePayoutPer2: Double,
                                     now: Date = Date()) throws -> Bet {
        guard let race = race(raceID), let a = race.runner(first), let b = race.runner(second), first != second,
              !a.scratched, !b.scratched else { throw BetError.unknownRunner }
        guard !race.isSettled else { throw BetError.raceSettled }
        guard stake >= 1, stake.isFinite, probablePayoutPer2 > 2 else { throw BetError.badStake }
        guard stake <= available + 1e-9 else { throw BetError.notEnoughBankroll }
        let prob = Engine.exactas(race: enriched(race), params: params).first { $0.first == first && $0.second == second }?.prob ?? 0
        let bet = Bet(raceID: raceID, raceTitle: race.title, kind: .exacta, selection: [first, second],
                      selectionLabel: "#\(a.number) over #\(b.number)", stake: stake,
                      oddsAtBet: probablePayoutPer2 / 2 - 1, modelProb: prob, publicProb: 2 / probablePayoutPer2,
                      edge: Engine.edge(prob: prob, payoutPer2: probablePayoutPer2, haircut: params.oddsHaircut), placedAt: now)
        bets.insert(bet, at: 0)
        updatedAt = now
        return bet
    }

    public mutating func cancelBet(_ id: UUID) {
        bets.removeAll { $0.id == id && $0.status == .open }
        updatedAt = Date()
    }

    /// Whether the bet cashes for this finishing order.
    public static func hits(_ bet: Bet, order: [UUID]) -> Bool {
        guard let sel = bet.selection.first else { return false }
        switch bet.kind {
        case .win: return order.first == sel
        case .place: return order.prefix(2).contains(sel)
        case .show: return order.prefix(3).contains(sel)
        case .exacta: return bet.selection.count == 2 && Array(order.prefix(2)) == bet.selection
        }
    }

    /// Makes the race official. `order` is first, second, third. `payoutPer2` gives the posted $2 payout
    /// for each cashing bet; win bets fall back to the runner's final odds.
    public mutating func settle(raceID: UUID, order: [UUID], payoutPer2: [UUID: Double] = [:], now: Date = Date()) {
        guard let ri = races.firstIndex(where: { $0.id == raceID }), !order.isEmpty else { return }
        races[ri].finishOrder = order
        let race = races[ri]
        for i in bets.indices where bets[i].raceID == raceID && bets[i].status == .open {
            let b = bets[i]
            if b.selection.contains(where: { race.runner($0)?.scratched ?? true }) {
                bets[i].status = .void
                bets[i].settledAt = now
                continue
            }
            if b.kind == .win, let sel = b.selection.first, let final = race.runner(sel)?.odds {
                bets[i].closingOdds = final
            }
            if AppState.hits(b, order: order) {
                var per2 = payoutPer2[b.id]
                if per2 == nil, b.kind == .win { per2 = Odds.payoutPer2(bets[i].closingOdds ?? b.oddsAtBet) }
                let pay = per2 ?? Odds.payoutPer2(b.oddsAtBet)
                bets[i].returned = b.stake / 2 * pay
                if b.kind != .win { bets[i].closingOdds = pay / 2 - 1 }
                bets[i].status = .won
            } else {
                bets[i].returned = 0
                bets[i].status = .lost
            }
            bets[i].settledAt = now
        }
        settlePicks(now: now)
        recordRuns(from: race)
        refreshEvidence()
        updatedAt = now
    }

    // MARK: Model checks

    public var settledRaces: [Race] { races.filter(\.isSettled) }

    public var fitReport: FitReport { Trainer.report(Trainer.trainingSet(from: settledRaces.map(enriched)), params: params) }

    /// Predicted win chance against how often those runners actually won.
    public var calibration: [CalibrationBucket] { AppState.calibration(races: settledRaces.map(enriched), params: params) }

    public static func calibration(races: [Race], params: ModelParams) -> [CalibrationBucket] {
        let edges: [Double] = [0, 0.05, 0.1, 0.2, 0.3, 0.5, 1.0001]
        var n = Array(repeating: 0, count: edges.count - 1)
        var sumP = Array(repeating: 0.0, count: edges.count - 1)
        var wins = Array(repeating: 0, count: edges.count - 1)
        for race in races {
            let qs = Engine.quotes(race: race, params: params, bankroll: 0)
            for q in qs {
                guard let b = (0..<n.count).first(where: { q.modelProb >= edges[$0] && q.modelProb < edges[$0 + 1] }) else { continue }
                n[b] += 1
                sumP[b] += q.modelProb
                if race.finishOrder.first == q.id { wins[b] += 1 }
            }
        }
        return (0..<n.count).compactMap { b in
            n[b] == 0 ? nil : CalibrationBucket(lower: edges[b], upper: min(edges[b + 1], 1), count: n[b],
                                                meanPredicted: sumP[b] / Double(n[b]), winRate: Double(wins[b]) / Double(n[b]))
        }
    }

    public mutating func train() -> Bool {
        let before = params
        params = Trainer.train(races: settledRaces.map(enriched), params: params)
        refreshEvidence()
        updatedAt = Date()
        return params != before
    }

    // MARK: Disk

    public static func coder() -> (JSONEncoder, JSONDecoder) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (e, d)
    }

    public func encoded() throws -> Data { try AppState.coder().0.encode(self) }
    public static func decode(_ data: Data) throws -> AppState { try AppState.coder().1.decode(AppState.self, from: data) }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }

    public static func load(from url: URL) -> AppState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }
}
