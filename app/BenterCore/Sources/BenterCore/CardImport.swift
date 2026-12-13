import Foundation

/// The race card as the server's reader returns it.
public struct ImportedCard: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var number: Int?
        public var name: String?
        public var odds: String?
        public var morning_line: String?
        public var jockey: String?
        public var trainer: String?
        public var scratched: Bool?
        public var speed_last: Double?
        public var speed_avg: Double?
        public var days_off: Double?
        public var jockey_win_pct: Double?
        public var trainer_win_pct: Double?
        public var career_win_pct: Double?
        public var weight: Double?
    }
    public var track: String?
    public var race_number: Int?
    public var distance: String?
    public var surface: String?
    public var runners: [Entry]

    public func race(date: Date = Date()) -> Race {
        var out: [Runner] = []
        for (i, e) in runners.enumerated() {
            let name = (e.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            var r = Runner(number: e.number ?? i + 1, name: name, odds: e.odds.flatMap(Odds.parse),
                           morningLine: e.morning_line.flatMap(Odds.parse), jockey: e.jockey ?? "",
                           trainer: e.trainer ?? "", scratched: e.scratched ?? false)
            r.set(.speedLast, e.speed_last)
            r.set(.speedAvg, e.speed_avg)
            r.set(.daysOff, e.days_off)
            r.set(.jockeyWin, e.jockey_win_pct)
            r.set(.trainerWin, e.trainer_win_pct)
            r.set(.careerWin, e.career_win_pct)
            r.set(.weight, e.weight)
            r.set(.post, Double(e.number ?? i + 1))
            out.append(r)
        }
        return Race(track: track ?? "", raceNumber: race_number ?? 1, date: date, distance: distance ?? "",
                    surface: surface ?? "", runners: out)
    }
}

public enum SampleData {
    /// A made-up eight-horse field for trying the screens. Not a real race.
    public static func race() -> Race {
        func r(_ n: Int, _ name: String, _ odds: Double, _ ml: Double, _ sl: Double, _ sa: Double, _ days: Double,
               _ j: Double, _ t: Double, _ c: Double, _ cls: Double, _ w: Double) -> Runner {
            Runner(number: n, name: name, odds: odds, morningLine: ml, factors: [
                .speedLast: sl, .speedAvg: sa, .daysOff: days, .jockeyWin: j, .trainerWin: t, .careerWin: c,
                .classMove: cls, .post: Double(n), .weight: w,
            ])
        }
        return Race(track: "Example Park", raceNumber: 5, distance: "6 furlongs", surface: "Dirt", runners: [
            r(1, "Quiet Ledger", 3.5, 4, 84, 82, 28, 18, 16, 22, 0, 122),
            r(2, "Harbour Lights", 1.8, 2, 88, 86, 35, 22, 19, 30, 0, 124),
            r(3, "Paper Kite", 8, 6, 86, 81, 21, 14, 21, 18, -1, 120),
            r(4, "Second Opinion", 12, 10, 79, 80, 60, 11, 12, 12, 1, 122),
            r(5, "Marginal Gain", 6, 8, 85, 85, 26, 20, 14, 25, -1, 121),
            r(6, "Tall Order", 15, 15, 77, 76, 14, 9, 10, 8, 0, 118),
            r(7, "Long Division", 20, 20, 74, 77, 90, 12, 9, 10, 1, 122),
            r(8, "Closing Print", 9, 12, 83, 79, 30, 16, 17, 15, 0, 120),
        ], notes: "Sample field with invented horses.")
    }
}
