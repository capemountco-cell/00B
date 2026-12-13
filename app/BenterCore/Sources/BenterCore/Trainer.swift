import Foundation

/// One settled race reduced to what the fit needs.
public struct TrainingRace: Sendable {
    public var z: [[Double]]
    public var publicProbs: [Double]
    public var winner: Int
}

public struct FitReport: Equatable, Sendable {
    public var races: Int
    /// Mean log loss per race; lower is better.
    public var lossModel: Double
    public var lossPublic: Double
    public var lossUniform: Double
    /// Benter's pseudo R squared: 1 - loss / uniform loss.
    public var r2Model: Double { lossUniform > 0 ? 1 - lossModel / lossUniform : 0 }
    public var r2Public: Double { lossUniform > 0 ? 1 - lossPublic / lossUniform : 0 }
}

public enum Trainer {
    public static let minimumRaces = 20

    public static func trainingSet(from races: [Race]) -> [TrainingRace] {
        races.compactMap { race in
            let runners = race.active
            guard runners.count >= 2, let first = race.finishOrder.first,
                  let w = runners.firstIndex(where: { $0.id == first }) else { return nil }
            let fallback = Double(runners.count - 1)
            return TrainingRace(z: Engine.zScores(runners: runners),
                                publicProbs: Engine.publicProbabilities(odds: runners.map { $0.workingOdds ?? fallback }),
                                winner: w)
        }
    }

    /// Bolton and Chapman's rank-order "explosion": second place is treated as the winner of a race
    /// among everyone but the winner, and third likewise. Up to `depth` choice sets per race.
    public static func explodedSet(from races: [Race], depth: Int = 3) -> [TrainingRace] {
        var out: [TrainingRace] = []
        for race in races {
            let runners = race.active
            guard runners.count >= 2 else { continue }
            let z = Engine.zScores(runners: runners)
            let fallback = Double(runners.count - 1)
            let pub = Engine.publicProbabilities(odds: runners.map { $0.workingOdds ?? fallback })
            var remaining = Array(runners.indices)
            for id in race.finishOrder.prefix(depth) {
                guard remaining.count >= 2, let idx = runners.firstIndex(where: { $0.id == id }),
                      let pos = remaining.firstIndex(of: idx) else { break }
                out.append(TrainingRace(z: remaining.map { z[$0] },
                                        publicProbs: Engine.normalise(remaining.map { pub[$0] }), winner: pos))
                remaining.remove(at: pos)
            }
        }
        return out
    }

    /// Gradient ascent with backtracking on a concave objective.
    static func maximise(_ x0: [Double], iterations: Int = 400, _ f: ([Double]) -> (value: Double, grad: [Double])) -> [Double] {
        var x = x0
        var cur = f(x)
        var step = 1.0
        for _ in 0..<iterations {
            let g2 = cur.grad.reduce(0) { $0 + $1 * $1 }
            if g2 < 1e-14 { break }
            var moved = false
            while step > 1e-10 {
                let cand = zip(x, cur.grad).map { $0 + step * $1 }
                let next = f(cand)
                if next.value >= cur.value + 1e-4 * step * g2 {
                    x = cand; cur = next; step *= 1.6; moved = true
                    break
                }
                step *= 0.5
            }
            if !moved { break }
        }
        return x
    }

    /// Step one: factor weights by conditional logit, pulled toward `prior` so a small sample can't run wild.
    public static func fitWeights(_ data: [TrainingRace], prior: [Double], ridge: Double = 2.0) -> [Double] {
        guard !data.isEmpty else { return prior }
        let n = Double(data.count)
        return maximise(prior) { w in
            var value = 0.0
            var grad = Array(repeating: 0.0, count: w.count)
            for r in data {
                let p = Engine.fundamentalProbabilities(z: r.z, weights: w)
                value += log(max(p[r.winner], 1e-12))
                for k in w.indices {
                    var expected = 0.0
                    for i in p.indices { expected += p[i] * r.z[i][k] }
                    grad[k] += r.z[r.winner][k] - expected
                }
            }
            value /= n
            for k in w.indices {
                let d = w[k] - prior[k]
                value -= ridge / n * 0.5 * d * d
                grad[k] = grad[k] / n - ridge / n * d
            }
            return (value, grad)
        }
    }

    /// Step two: how much to trust the model against the crowd.
    public static func fitBlend(_ data: [TrainingRace], weights: [Double], prior: (alpha: Double, beta: Double) = (0.3, 0.8),
                                ridge: Double = 2.0) -> (alpha: Double, beta: Double) {
        guard !data.isEmpty else { return prior }
        let n = Double(data.count)
        let rows = data.map { r -> (lf: [Double], lp: [Double], w: Int) in
            let f = Engine.fundamentalProbabilities(z: r.z, weights: weights)
            return (f.map { log(max($0, 1e-9)) }, r.publicProbs.map { log(max($0, 1e-9)) }, r.winner)
        }
        let x = maximise([prior.alpha, prior.beta]) { ab in
            var value = 0.0, ga = 0.0, gb = 0.0
            for r in rows {
                let p = Engine.softmax(zip(r.lf, r.lp).map { ab[0] * $0 + ab[1] * $1 })
                value += log(max(p[r.w], 1e-12))
                var ef = 0.0, ep = 0.0
                for i in p.indices { ef += p[i] * r.lf[i]; ep += p[i] * r.lp[i] }
                ga += r.lf[r.w] - ef
                gb += r.lp[r.w] - ep
            }
            let da = ab[0] - prior.alpha, db = ab[1] - prior.beta
            value = value / n - ridge / n * 0.5 * (da * da + db * db)
            return (value, [ga / n - ridge / n * da, gb / n - ridge / n * db])
        }
        return (max(0, x[0]), max(0, x[1]))
    }

    public static func report(_ data: [TrainingRace], params: ModelParams) -> FitReport {
        guard !data.isEmpty else { return FitReport(races: 0, lossModel: 0, lossPublic: 0, lossUniform: 0) }
        let w = Engine.weightsVector(params)
        var lm = 0.0, lp = 0.0, lu = 0.0
        for r in data {
            let f = Engine.fundamentalProbabilities(z: r.z, weights: w)
            let c = Engine.combine(fundamental: f, publicProbs: r.publicProbs, alpha: params.alpha, beta: params.beta)
            lm -= log(max(c[r.winner], 1e-12))
            lp -= log(max(r.publicProbs[r.winner], 1e-12))
            lu += log(Double(r.z.count))
        }
        let n = Double(data.count)
        return FitReport(races: data.count, lossModel: lm / n, lossPublic: lp / n, lossUniform: lu / n)
    }

    /// Refits weights (using first, second and third) and the blend (winners only), whatever the sample size.
    public static func fit(races: [Race], base: ModelParams) -> ModelParams {
        let winners = trainingSet(from: races)
        guard !winners.isEmpty else { return base }
        var out = base
        let prior = Factor.allCases.map { $0.defaultWeight }
        let w = fitWeights(explodedSet(from: races), prior: prior)
        for (k, f) in Factor.allCases.enumerated() { out.setWeight(f, w[k]) }
        let ab = fitBlend(winners, weights: w)
        out.alpha = ab.alpha
        out.beta = ab.beta
        return out
    }

    /// Refits from settled races once there are enough, and returns the updated parameters.
    public static func train(races: [Race], params: ModelParams) -> ModelParams {
        let count = trainingSet(from: races).count
        guard count >= minimumRaces else { return params }
        var out = fit(races: races, base: params)
        out.trainedOnRaces = count
        out.trainedAt = Date()
        return out
    }
}
