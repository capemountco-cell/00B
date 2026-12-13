import Foundation

/// One leg of a multi-race bet as the maths sees it.
public struct PickLeg: Equatable, Sendable {
    public var model: [Double]
    public var crowd: [Double]
    public var selected: [Bool]

    public init(model: [Double], crowd: [Double], selected: [Bool]) {
        self.model = model
        self.crowd = crowd
        self.selected = selected
    }
}

public struct PickAnalysis: Equatable, Sendable {
    /// Number of single combinations the ticket covers.
    public var combos: Int
    public var cost: Double
    /// Chance the ticket hits on the model's numbers, treating the races as independent.
    public var modelProb: Double
    /// The same chance on the crowd's win odds.
    public var crowdProb: Double
    /// Expected profit per $1 staked, if the pool is bet in line with the win odds.
    public var edge: Double
    /// Payout for one winning combination that would make the ticket break even on the model.
    public var fairPayout: Double
    /// What a hit would typically pay for one winning combination, estimated from the win odds.
    public var typicalPayout: Double
}

public enum PickMath {
    /// Prices a ticket. A pool's payout for a combination is roughly (1 - take) / (the crowd's chance of it),
    /// lifted by any carryover; summed over the ticket this factorises leg by leg.
    public static func analyse(legs: [PickLeg], base: Double, takeout: Double, carryover: Double = 0, pool: Double = 0) -> PickAnalysis {
        var combos = 1, pm = 1.0, pc = 1.0, ratio = 1.0
        for leg in legs {
            var n = 0, sm = 0.0, sc = 0.0, sr = 0.0
            for i in leg.model.indices where leg.selected[i] {
                n += 1
                sm += leg.model[i]
                sc += leg.crowd[i]
                sr += leg.model[i] / max(leg.crowd[i], 1e-9)
            }
            combos *= n
            pm *= sm
            pc *= sc
            ratio *= sr
        }
        guard combos > 0, !legs.isEmpty else {
            return PickAnalysis(combos: 0, cost: 0, modelProb: 0, crowdProb: 0, edge: 0, fairPayout: 0, typicalPayout: 0)
        }
        let lift = pool > 0 ? 1 + max(carryover, 0) / pool : 1
        let keep = (1 - takeout) * lift
        return PickAnalysis(combos: combos, cost: Double(combos) * base, modelProb: pm, crowdProb: pc,
                            edge: keep * ratio / Double(combos) - 1,
                            fairPayout: pm > 0 ? Double(combos) * base / pm : .infinity,
                            typicalPayout: pm > 0 ? base * keep * ratio / pm : 0)
    }

    /// Spreads a budget across the legs to maximise the chance of hitting: start with the model's top pick in
    /// every leg, then keep adding whichever horse buys the most extra chance for the extra cost.
    public static func suggest(model: [[Double]], base: Double, budget: Double) -> [[Bool]] {
        guard base > 0, !model.isEmpty, model.allSatisfy({ !$0.isEmpty }) else { return model.map { $0.map { _ in false } } }
        let order = model.map { leg in leg.indices.sorted { leg[$0] > leg[$1] } }
        var count = model.map { _ in 1 }
        var sum = model.indices.map { model[$0][order[$0][0]] }
        var combos = 1.0
        while true {
            var best: (leg: Int, score: Double)?
            for l in model.indices where count[l] < model[l].count {
                let p = model[l][order[l][count[l]]]
                guard p > 0, sum[l] > 0 else { continue }
                let newCombos = combos / Double(count[l]) * Double(count[l] + 1)
                guard newCombos * base <= budget + 1e-9 else { continue }
                let score = log((sum[l] + p) / sum[l]) / log(Double(count[l] + 1) / Double(count[l]))
                if best == nil || score > best!.score { best = (l, score) }
            }
            guard let pick = best else { break }
            sum[pick.leg] += model[pick.leg][order[pick.leg][count[pick.leg]]]
            combos = combos / Double(count[pick.leg]) * Double(count[pick.leg] + 1)
            count[pick.leg] += 1
        }
        return model.indices.map { l in
            let chosen = Set(order[l].prefix(count[l]))
            return model[l].indices.map { chosen.contains($0) }
        }
    }
}

/// A logged Pick 3, 4, 5 or 6: one or more horses in each of several races.
public struct PickTicket: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var raceIDs: [UUID]
    public var title: String
    /// Runner ids chosen in each leg, in leg order.
    public var selections: [[UUID]]
    public var selectionLabel: String
    /// Price of one combination.
    public var base: Double
    public var cost: Double
    public var modelProb: Double
    public var crowdProb: Double
    public var edge: Double
    public var placedAt: Date
    public var status: BetStatus
    public var returned: Double
    public var settledAt: Date?

    public var legs: Int { raceIDs.count }
    public var profit: Double { status == .open ? 0 : returned - cost }
}

extension AppState {
    public var pickTickets: [PickTicket] { picks ?? [] }

    /// The legs of a prospective ticket, with model and crowd chances for each active runner.
    public func pickLegs(raceIDs: [UUID], selections: [[UUID]]) -> (legs: [PickLeg], runners: [[RunnerQuote]]) {
        var legs: [PickLeg] = [], all: [[RunnerQuote]] = []
        for (l, id) in raceIDs.enumerated() {
            let qs = race(id).map { quotes(for: $0) } ?? []
            let chosen = Set(l < selections.count ? selections[l] : [])
            legs.append(PickLeg(model: qs.map(\.modelProb), crowd: qs.map(\.publicProb), selected: qs.map { chosen.contains($0.id) }))
            all.append(qs)
        }
        return (legs, all)
    }

    /// Logs a multi-race ticket at its full cost.
    @discardableResult
    public mutating func placePick(raceIDs: [UUID], selections: [[UUID]], base: Double, takeout: Double,
                                   carryover: Double = 0, pool: Double = 0, now: Date = Date()) throws -> PickTicket {
        guard raceIDs.count >= 2, raceIDs.count == selections.count, Set(raceIDs).count == raceIDs.count,
              base > 0, base.isFinite else { throw BetError.badStake }
        var labels: [String] = [], tracks: [String] = [], numbers: [Int] = []
        for (l, id) in raceIDs.enumerated() {
            guard let r = race(id) else { throw BetError.unknownRunner }
            guard !r.isSettled else { throw BetError.raceSettled }
            let picked = selections[l].compactMap { r.runner($0) }.filter { !$0.scratched }
            guard !picked.isEmpty, picked.count == Set(selections[l]).count else { throw BetError.unknownRunner }
            labels.append(picked.map { String($0.number) }.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.joined(separator: ","))
            tracks.append(r.track)
            numbers.append(r.raceNumber)
        }
        let a = PickMath.analyse(legs: pickLegs(raceIDs: raceIDs, selections: selections).legs, base: base,
                                 takeout: takeout, carryover: carryover, pool: pool)
        guard a.combos > 0 else { throw BetError.badStake }
        guard a.cost <= available + 1e-9 else { throw BetError.notEnoughBankroll }
        let track = Set(tracks).count == 1 ? (tracks[0].isEmpty ? "Races" : tracks[0]) : "Mixed tracks"
        let ticket = PickTicket(id: UUID(), raceIDs: raceIDs,
                                title: "Pick \(raceIDs.count) · \(track) R\(numbers.first ?? 0)–R\(numbers.last ?? 0)",
                                selections: selections, selectionLabel: labels.joined(separator: " / "), base: base,
                                cost: a.cost, modelProb: a.modelProb, crowdProb: a.crowdProb, edge: a.edge,
                                placedAt: now, status: .open, returned: 0, settledAt: nil)
        picks = [ticket] + pickTickets
        updatedAt = now
        return ticket
    }

    public mutating func cancelPick(_ id: UUID) {
        picks = pickTickets.filter { !($0.id == id && $0.status == .open) }
        updatedAt = Date()
    }

    public enum PickProgress: Equatable { case running(done: Int), dead, hit }

    /// Where an open ticket stands given the races made official so far.
    public func progress(of ticket: PickTicket) -> PickProgress {
        var done = 0
        for (l, id) in ticket.raceIDs.enumerated() {
            guard let r = race(id), r.isSettled, let winner = r.finishOrder.first else { continue }
            if !ticket.selections[l].contains(winner) { return .dead }
            done += 1
        }
        return done == ticket.legs ? .hit : .running(done: done)
    }

    /// Marks tickets lost as soon as a leg misses. Hits stay open until the posted payout is entered.
    mutating func settlePicks(now: Date) {
        guard var all = picks else { return }
        for i in all.indices where all[i].status == .open {
            if progress(of: all[i]) == .dead {
                all[i].status = .lost
                all[i].returned = 0
                all[i].settledAt = now
            }
        }
        picks = all
    }

    /// Records what a winning ticket actually collected.
    public mutating func collectPick(_ id: UUID, amount: Double, now: Date = Date()) {
        guard var all = picks, let i = all.firstIndex(where: { $0.id == id }), all[i].status == .open,
              progress(of: all[i]) == .hit, amount >= 0, amount.isFinite else { return }
        all[i].status = .won
        all[i].returned = amount
        all[i].settledAt = now
        picks = all
        updatedAt = now
    }
}
