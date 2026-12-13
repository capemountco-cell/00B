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

/// Everything the app saves.
public struct AppState: Codable, Equatable, Sendable {
    public var races: [Race] = []
    public var bets: [Bet] = []
    public var params = ModelParams()
    public var startingBankroll: Double = 1000
    public var onboarded = false
    public var updatedAt = Date()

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
        if !drifts.isEmpty { s.meanDrift = drifts.reduce(0, +) / Double(drifts.count) }
        return s
    }

    /// Settled results applied; open stakes still count as yours.
    public var bankroll: Double { startingBankroll + summary.profit }
    /// What is free to stake right now.
    public var available: Double { bankroll - summary.openStake }

    public var equityCurve: [EquityPoint] {
        let done = bets.filter { $0.status == .won || $0.status == .lost }
            .sorted { ($0.settledAt ?? $0.placedAt) < ($1.settledAt ?? $1.placedAt) }
        var running = startingBankroll
        var pts = [EquityPoint(index: 0, date: done.first?.placedAt ?? updatedAt, bankroll: running)]
        for (i, b) in done.enumerated() {
            running += b.profit
            pts.append(EquityPoint(index: i + 1, date: b.settledAt ?? b.placedAt, bankroll: running))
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
        updatedAt = Date()
    }

    public func quotes(for race: Race) -> [RunnerQuote] {
        Engine.quotes(race: race, params: params, bankroll: available)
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
        let prob = Engine.exactas(race: race, params: params).first { $0.first == first && $0.second == second }?.prob ?? 0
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
        updatedAt = now
    }

    // MARK: Model checks

    public var settledRaces: [Race] { races.filter(\.isSettled) }

    public var fitReport: FitReport { Trainer.report(Trainer.trainingSet(from: settledRaces), params: params) }

    /// Predicted win chance against how often those runners actually won.
    public var calibration: [CalibrationBucket] {
        let edges: [Double] = [0, 0.05, 0.1, 0.2, 0.3, 0.5, 1.0001]
        var n = Array(repeating: 0, count: edges.count - 1)
        var sumP = Array(repeating: 0.0, count: edges.count - 1)
        var wins = Array(repeating: 0, count: edges.count - 1)
        for race in settledRaces {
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
        params = Trainer.train(races: settledRaces, params: params)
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
