import Foundation

/// One runner's numbers for the race screen.
public struct RunnerQuote: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var odds: Double
    /// True when the price is the morning line or a guess, not a live quote.
    public var oddsAreEstimated: Bool
    public var publicProb: Double
    public var fundamentalProb: Double
    public var modelProb: Double
    public var placeProb: Double
    public var showProb: Double
    /// Expected profit per $1 on a win bet, after the late-odds haircut.
    public var edge: Double
    /// Odds to 1 at which a win bet breaks even on the model.
    public var fairOdds: Double
    /// Suggested stake in dollars (zero when there is no bet).
    public var stake: Double
}

public struct ExactaQuote: Identifiable, Equatable, Sendable {
    public var first: UUID
    public var second: UUID
    public var prob: Double
    public var id: String { first.uuidString + second.uuidString }
    /// Fair $2 payout.
    public var fairPayoutPer2: Double { prob > 0 ? 2 / prob : .infinity }
}

public enum Engine {
    // MARK: Probabilities

    /// Odds-implied win chances with the track's take normalised out.
    public static func publicProbabilities(odds: [Double]) -> [Double] {
        let raw = odds.map { 1 / (max($0, 0.01) + 1) }
        return normalise(raw)
    }

    /// Within-race z-scores for each factor. A missing value scores as the race average (zero).
    public static func zScores(runners: [Runner]) -> [[Double]] {
        var out = Array(repeating: Array(repeating: 0.0, count: Factor.allCases.count), count: runners.count)
        for (k, f) in Factor.allCases.enumerated() {
            let vals = runners.map { $0.value(f).map(f.transform) }
            let present = vals.compactMap { $0 }
            guard present.count >= 2 else { continue }
            let mean = present.reduce(0, +) / Double(present.count)
            let variance = present.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(present.count)
            let sd = variance.squareRoot()
            guard sd > 1e-9 else { continue }
            for i in runners.indices {
                if let v = vals[i] { out[i][k] = (v - mean) / sd }
            }
        }
        return out
    }

    /// Multinomial logit over the factor scores (Bolton and Chapman's form).
    public static func fundamentalProbabilities(z: [[Double]], weights: [Double]) -> [Double] {
        softmax(z.map { row in zip(row, weights).reduce(0) { $0 + $1.0 * $1.1 } })
    }

    /// Benter's second step: blend the model with the crowd in log space.
    public static func combine(fundamental: [Double], publicProbs: [Double], alpha: Double, beta: Double) -> [Double] {
        softmax(zip(fundamental, publicProbs).map { alpha * log(max($0, 1e-9)) + beta * log(max($1, 1e-9)) })
    }

    public static func softmax(_ scores: [Double]) -> [Double] {
        guard let m = scores.max() else { return [] }
        return normalise(scores.map { exp($0 - m) })
    }

    public static func normalise(_ xs: [Double]) -> [Double] {
        let s = xs.reduce(0, +)
        guard s > 0 else { return xs.map { _ in xs.isEmpty ? 0 : 1 / Double(xs.count) } }
        return xs.map { $0 / s }
    }

    // MARK: Finishing order (Harville, with Benter's flattening exponents)

    static func powered(_ p: [Double], _ lambda: Double) -> [Double] { p.map { pow(max($0, 1e-12), lambda) } }

    /// Chance that `first` wins and `second` runs second.
    public static func exactaProb(_ p: [Double], first i: Int, second j: Int, lambdaSecond: Double) -> Double {
        guard i != j else { return 0 }
        let q = powered(p, lambdaSecond)
        let denom = q.reduce(0, +) - q[i]
        return denom > 0 ? p[i] * q[j] / denom : 0
    }

    /// For each runner: chance of finishing in the first two, and in the first three.
    public static func placeShowProbs(_ p: [Double], lambdaSecond: Double, lambdaThird: Double) -> (place: [Double], show: [Double]) {
        let n = p.count
        var second = Array(repeating: 0.0, count: n)
        var third = Array(repeating: 0.0, count: n)
        let q2 = powered(p, lambdaSecond)
        let q3 = powered(p, lambdaThird)
        let s2 = q2.reduce(0, +)
        let s3 = q3.reduce(0, +)
        for i in 0..<n {
            let d2 = s2 - q2[i]
            guard d2 > 0 else { continue }
            for j in 0..<n where j != i {
                let pij = p[i] * q2[j] / d2
                second[j] += pij
                let d3 = s3 - q3[i] - q3[j]
                guard d3 > 0, n > 2 else { continue }
                for k in 0..<n where k != i && k != j {
                    third[k] += pij * q3[k] / d3
                }
            }
        }
        let place = (0..<n).map { min(1, p[$0] + second[$0]) }
        let show = (0..<n).map { min(1, p[$0] + second[$0] + third[$0]) }
        return (place, show)
    }

    // MARK: Staking

    /// Full-Kelly bankroll fractions for win bets on runners in one race, where only one can win.
    /// Bets are added best expected return first, while each still beats the reserve rate.
    public static func kellyExclusive(probs: [Double], odds: [Double]) -> [Double] {
        let n = probs.count
        var f = Array(repeating: 0.0, count: n)
        let order = (0..<n).sorted { probs[$0] * (odds[$0] + 1) > probs[$1] * (odds[$1] + 1) }
        var sumP = 0.0, sumInv = 0.0, reserve = 1.0
        var chosen: [Int] = []
        for i in order {
            guard odds[i] > 0 else { continue }
            let ret = probs[i] * (odds[i] + 1)
            guard ret > reserve else { break }
            let newInv = sumInv + 1 / (odds[i] + 1)
            guard newInv < 1 else { break }
            chosen.append(i)
            sumP += probs[i]
            sumInv = newInv
            reserve = (1 - sumP) / (1 - sumInv)
        }
        for i in chosen { f[i] = max(0, probs[i] - reserve / (odds[i] + 1)) }
        return f
    }

    // MARK: The race screen

    public static func weightsVector(_ params: ModelParams) -> [Double] { Factor.allCases.map { params.weight($0) } }

    /// Model, crowd, edge and stake for every runner still in the race.
    public static func quotes(race: Race, params: ModelParams, bankroll: Double) -> [RunnerQuote] {
        let runners = race.active
        guard runners.count >= 2 else { return [] }
        let fallback = Double(runners.count - 1)
        let odds = runners.map { $0.workingOdds ?? fallback }
        let pub = publicProbabilities(odds: odds)
        let fund = fundamentalProbabilities(z: zScores(runners: runners), weights: weightsVector(params))
        let model = combine(fundamental: fund, publicProbs: pub, alpha: params.alpha, beta: params.beta)
        let ps = placeShowProbs(model, lambdaSecond: params.lambdaSecond, lambdaThird: params.lambdaThird)
        let effective = odds.map { $0 * (1 - params.oddsHaircut) }
        let edges = zip(model, effective).map { $0 * ($1 + 1) - 1 }
        // Only runners with a live price and enough edge are candidates for money.
        var kp = model, ko = effective
        for i in runners.indices where runners[i].odds == nil || edges[i] < params.minEdge { ko[i] = 0; kp[i] = 0 }
        var fractions = kellyExclusive(probs: kp, odds: ko).map { $0 * params.kellyFraction }
        let total = fractions.reduce(0, +)
        if total > params.maxRaceFraction, total > 0 {
            fractions = fractions.map { $0 * params.maxRaceFraction / total }
        }
        return runners.indices.map { i in
            let raw = fractions[i] * max(bankroll, 0)
            // Tote minimum: a real but small Kelly stake becomes the $2 minimum bet.
            let dollars = raw >= 2 ? raw.rounded(.down) : (raw >= 0.5 ? 2 : 0)
            return RunnerQuote(id: runners[i].id, odds: odds[i], oddsAreEstimated: runners[i].odds == nil,
                               publicProb: pub[i], fundamentalProb: fund[i], modelProb: model[i],
                               placeProb: ps.place[i], showProb: ps.show[i], edge: edges[i],
                               fairOdds: model[i] > 0 ? 1 / model[i] - 1 : .infinity,
                               stake: dollars >= 2 ? dollars : 0)
        }
    }

    /// Every ordered pair, most likely first.
    public static func exactas(race: Race, params: ModelParams) -> [ExactaQuote] {
        let qs = quotes(race: race, params: params, bankroll: 0)
        let p = qs.map(\.modelProb)
        var out: [ExactaQuote] = []
        for i in qs.indices {
            for j in qs.indices where i != j {
                out.append(ExactaQuote(first: qs[i].id, second: qs[j].id,
                                       prob: exactaProb(p, first: i, second: j, lambdaSecond: params.lambdaSecond)))
            }
        }
        return out.sorted { $0.prob > $1.prob }
    }

    /// Expected profit per $1 on a bet that pays `payoutPer2` for $2 with chance `prob`.
    public static func edge(prob: Double, payoutPer2: Double, haircut: Double) -> Double {
        let odds = (payoutPer2 / 2 - 1) * (1 - haircut)
        return prob * (odds + 1) - 1
    }
}
