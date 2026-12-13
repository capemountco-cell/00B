import Foundation

public enum Distance {
    public static let furlong = 201.168
    public static let mile = 1609.344

    /// Reads "6 furlongs", "5.5f", "1 mile", "1 1/16 miles", "1m 70y", "1200m" or "1400 metres" as metres.
    public static func meters(from text: String) -> Double? {
        var t = text.lowercased().replacingOccurrences(of: "about", with: " ")
        t = t.replacingOccurrences(of: ",", with: "")
        guard let unitRange = t.range(of: "furlong") ?? t.range(of: "mile") ?? t.range(of: "metre") ?? t.range(of: "meter")
                ?? t.range(of: "yard") ?? t.rangeOfCharacter(from: CharacterSet(charactersIn: "fmy")) else {
            // A bare number: small ones are furlongs, big ones metres.
            guard let v = quantity(t) else { return nil }
            return v >= 100 ? v : (v > 0 ? v * furlong : nil)
        }
        guard let value = quantity(String(t[..<unitRange.lowerBound])), value > 0 else { return nil }
        let unit = String(t[unitRange.lowerBound...])
        var total: Double
        if unit.hasPrefix("f") {
            total = value * furlong
        } else if unit.hasPrefix("y") {
            total = value * 0.9144
        } else if unit.hasPrefix("mile") || (unit.hasPrefix("m") && !unit.hasPrefix("met") && value < 10) {
            total = value * mile
            // "1m 70y" or "1 mile 70 yards"
            let rest = unit.drop { $0.isLetter || $0 == " " }
            if let yards = quantity(String(rest.prefix { $0.isNumber || $0 == "." })), rest.contains("y") { total += yards * 0.9144 }
        } else {
            total = value
        }
        return total > 0 && total.isFinite ? total : nil
    }

    /// "1 1/16", "5.5", "6 1/2", "7/8".
    static func quantity(_ text: String) -> Double? {
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty, parts.count <= 2 else { return nil }
        var total = 0.0
        for part in parts {
            if part.contains("/") {
                let f = part.split(separator: "/")
                guard f.count == 2, let a = Double(f[0]), let b = Double(f[1]), b > 0 else { return nil }
                total += a / b
            } else {
                guard let v = Double(part) else { return nil }
                total += v
            }
        }
        return total
    }

    public static func label(_ meters: Double) -> String {
        let f = meters / furlong
        if f < 8 { return String(format: "%.1f f", f).replacingOccurrences(of: ".0 f", with: " f") }
        return String(format: "%.2f mi", meters / mile)
    }
}

/// One past run of a horse: how far, and how well it finished on a scale of +0.5 (won) to -0.5 (last).
public struct PastRun: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var meters: Double
    public var performance: Double
    /// Set when the run came from a race settled in the app.
    public var raceID: UUID?

    public init(id: UUID = UUID(), date: Date, meters: Double, performance: Double, raceID: UUID? = nil) {
        self.id = id
        self.date = date
        self.meters = meters
        self.performance = performance
        self.raceID = raceID
    }

    /// +0.5 for first, -0.5 for last, evenly spaced between.
    public static func performance(position: Double, fieldSize: Int) -> Double {
        guard fieldSize > 1 else { return 0 }
        return 0.5 - (min(max(position, 1), Double(fieldSize)) - 1) / Double(fieldSize - 1)
    }
}

public struct HorseProfile: Codable, Equatable, Sendable {
    public var name: String
    public var runs: [PastRun]

    public init(name: String, runs: [PastRun] = []) {
        self.name = name
        self.runs = runs
    }

    /// Profiles are matched on the name with case, spaces and punctuation ignored.
    public static func key(_ name: String) -> String? {
        let k = name.lowercased().filter { $0.isLetter || $0.isNumber }
        if k.isEmpty { return nil }
        // "Runner 3" is a placeholder, not a horse.
        if k.hasPrefix("runner"), k.dropFirst(6).allSatisfy(\.isNumber) { return nil }
        return k
    }
}

/// Benter, Miel and Turnbough's distance-preference estimate: a parabola of performance against
/// distance, held flat by three made-up "tack points" until the horse has enough runs to bend it,
/// and never allowed a dip in the middle.
public enum DistancePreference {
    /// Expected effect of running `meters` today, relative to the horse's own average. Nil with no runs.
    public static func estimate(runs: [PastRun], at meters: Double) -> Double? {
        guard !runs.isEmpty, meters > 0 else { return nil }
        let mean = runs.map(\.performance).reduce(0, +) / Double(runs.count)
        let lo = runs.map(\.meters).min() ?? meters
        let hi = runs.map(\.meters).max() ?? meters
        let margin = max(100, (hi - lo) * 0.1)
        let d0 = lo - margin, d1 = hi + margin
        let span = d1 - d0
        // Real runs, centred on the horse's average, plus three tack points on the axis.
        var pts = runs.map { (s: ($0.meters - d0) / span, p: $0.performance - mean) }
        pts.append((0, 0)); pts.append((0.5, 0)); pts.append((1, 0))

        var s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0, t0 = 0.0, t1 = 0.0, t2 = 0.0
        for pt in pts {
            let s = pt.s, q = s * s
            s1 += s; s2 += q; s3 += q * s; s4 += q * q
            t0 += pt.p; t1 += pt.p * s; t2 += pt.p * q
        }
        let m = Double(pts.count)
        guard var g = solve3([[m, s1, s2], [s1, s2, s3], [s2, s3, s4]], [t0, t1, t2]) else { return 0 }

        // Bezier control points; lift the middle one if the curve dips inside the range.
        let b0 = g[0], b2 = g[0] + g[1] + g[2]
        let b1 = max(g[0] + g[1] / 2, min(b0, b2))
        if b1 != g[0] + g[1] / 2 {
            g[2] = b0 + b2 - 2 * b1
            g[1] = -2 * b0 + 2 * b1
            g[0] = pts.map { $0.p - g[1] * $0.s - g[2] * $0.s * $0.s }.reduce(0, +) / m
        }
        let s = min(1, max(0, (meters - d0) / span))
        return g[0] + g[1] * s + g[2] * s * s
    }

    static func solve3(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var m = a, v = b
        for col in 0..<3 {
            guard let pivot = (col..<3).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }), abs(m[pivot][col]) > 1e-12 else { return nil }
            m.swapAt(col, pivot); v.swapAt(col, pivot)
            for row in 0..<3 where row != col {
                let f = m[row][col] / m[col][col]
                for k in 0..<3 { m[row][k] -= f * m[col][k] }
                v[row] -= f * v[col]
            }
        }
        return (0..<3).map { v[$0] / m[$0][$0] }
    }
}
