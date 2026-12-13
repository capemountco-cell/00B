import Foundation

/// The handicapping inputs the fundamental model scores. Each is compared
/// with the other runners in the same race, never across races.
public enum Factor: String, Codable, CaseIterable, Identifiable, Sendable {
    case speedLast, speedAvg, daysOff, jockeyWin, trainerWin, careerWin, classMove, post, weight, distanceFit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .speedLast: return "Last speed figure"
        case .speedAvg: return "Average speed, last 3"
        case .daysOff: return "Days since last race"
        case .jockeyWin: return "Jockey win %"
        case .trainerWin: return "Trainer win %"
        case .careerWin: return "Career win %"
        case .classMove: return "Class move"
        case .post: return "Post position"
        case .weight: return "Weight carried (lb)"
        case .distanceFit: return "Suits today's distance"
        }
    }

    /// Worked out from the horse's recorded runs, not typed in.
    public var isComputed: Bool { self == .distanceFit }

    public var hint: String {
        switch self {
        case .speedLast: return "Beyer, Brisnet or Equibase figure from the last start"
        case .speedAvg: return "Mean of the last three figures"
        case .daysOff: return "About four weeks is treated as ideal"
        case .jockeyWin: return "This meet or this year, 0 to 100"
        case .trainerWin: return "This meet or this year, 0 to 100"
        case .careerWin: return "Wins divided by starts, 0 to 100"
        case .classMove: return "-1 dropping, 0 same, +1 moving up"
        case .post: return "Gate number"
        case .weight: return "Pounds, including the jockey"
        case .distanceFit: return "From the horse's past runs at each distance"
        }
    }

    /// Starting weight on the within-race z-score. A prior, replaced once you train on your own results.
    public var defaultWeight: Double {
        switch self {
        case .speedLast: return 0.35
        case .speedAvg: return 0.45
        case .daysOff: return 0.10
        case .jockeyWin: return 0.15
        case .trainerWin: return 0.12
        case .careerWin: return 0.15
        case .classMove: return -0.10
        case .post: return -0.03
        case .weight: return -0.05
        case .distanceFit: return 0.10
        }
    }

    /// Turns the raw entry into the number the model scores.
    public func transform(_ raw: Double) -> Double {
        switch self {
        case .daysOff:
            // Peak near 28 days; both a quick turnaround and a long layoff score lower.
            return -abs(log(max(raw, 1) / 28))
        default:
            return raw
        }
    }
}

public struct Runner: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var number: Int
    public var name: String
    /// Live odds, to 1.
    public var odds: Double?
    /// Morning line, to 1.
    public var morningLine: Double?
    public var jockey: String
    public var trainer: String
    public var scratched: Bool
    public var factors: [String: Double]

    public init(id: UUID = UUID(), number: Int, name: String, odds: Double? = nil, morningLine: Double? = nil,
                jockey: String = "", trainer: String = "", scratched: Bool = false, factors: [Factor: Double] = [:]) {
        self.id = id
        self.number = number
        self.name = name
        self.odds = odds
        self.morningLine = morningLine
        self.jockey = jockey
        self.trainer = trainer
        self.scratched = scratched
        self.factors = Dictionary(uniqueKeysWithValues: factors.map { ($0.key.rawValue, $0.value) })
    }

    public func value(_ f: Factor) -> Double? { factors[f.rawValue] }
    public mutating func set(_ f: Factor, _ v: Double?) { factors[f.rawValue] = v }

    /// Live odds if there are any, otherwise the morning line.
    public var workingOdds: Double? { odds ?? morningLine }
}

public struct Race: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var track: String
    public var raceNumber: Int
    public var date: Date
    public var distance: String
    public var surface: String
    /// Win-pool takeout as a fraction (0.17 is 17%).
    public var takeout: Double
    public var runners: [Runner]
    /// Runner ids in finishing order (first, second, third) once the race is official.
    public var finishOrder: [UUID]
    public var notes: String
    public var brief: String

    public init(id: UUID = UUID(), track: String, raceNumber: Int, date: Date = Date(), distance: String = "",
                surface: String = "", takeout: Double = 0.17, runners: [Runner] = [], finishOrder: [UUID] = [],
                notes: String = "", brief: String = "") {
        self.id = id
        self.track = track
        self.raceNumber = raceNumber
        self.date = date
        self.distance = distance
        self.surface = surface
        self.takeout = takeout
        self.runners = runners
        self.finishOrder = finishOrder
        self.notes = notes
        self.brief = brief
    }

    public var isSettled: Bool { !finishOrder.isEmpty }
    public var active: [Runner] { runners.filter { !$0.scratched } }
    public var title: String { "\(track.isEmpty ? "Race" : track) · R\(raceNumber)" }
    public func runner(_ id: UUID) -> Runner? { runners.first { $0.id == id } }
}

public enum BetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case win, place, show, exacta
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .win: return "Win"
        case .place: return "Place"
        case .show: return "Show"
        case .exacta: return "Exacta"
        }
    }
}

public enum BetStatus: String, Codable, Sendable { case open, won, lost, void }

public struct Bet: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var raceID: UUID
    public var raceTitle: String
    public var kind: BetKind
    /// One runner for win, place and show; first then second for an exacta.
    public var selection: [UUID]
    public var selectionLabel: String
    public var stake: Double
    /// Odds to 1 on the board when the bet was logged.
    public var oddsAtBet: Double
    public var modelProb: Double
    public var publicProb: Double
    /// Expected profit per $1 at the time, after the late-odds haircut.
    public var edge: Double
    public var placedAt: Date
    public var status: BetStatus
    /// Total returned, stake included. Zero for a loser.
    public var returned: Double
    /// Final odds to 1. Pari-mutuel bets pay at these, not at the odds you saw.
    public var closingOdds: Double?
    public var settledAt: Date?

    public init(id: UUID = UUID(), raceID: UUID, raceTitle: String, kind: BetKind, selection: [UUID],
                selectionLabel: String, stake: Double, oddsAtBet: Double, modelProb: Double, publicProb: Double,
                edge: Double, placedAt: Date = Date()) {
        self.id = id
        self.raceID = raceID
        self.raceTitle = raceTitle
        self.kind = kind
        self.selection = selection
        self.selectionLabel = selectionLabel
        self.stake = stake
        self.oddsAtBet = oddsAtBet
        self.modelProb = modelProb
        self.publicProb = publicProb
        self.edge = edge
        self.placedAt = placedAt
        self.status = .open
        self.returned = 0
        self.closingOdds = nil
        self.settledAt = nil
    }

    public var profit: Double { status == .open ? 0 : returned - stake }

    /// How far the price moved after the bet: negative means the odds shortened against you.
    public var oddsDrift: Double? {
        guard let c = closingOdds, oddsAtBet > 0 else { return nil }
        return (c + 1) / (oddsAtBet + 1) - 1
    }
}

public struct ModelParams: Codable, Equatable, Sendable {
    /// Weight on the log of the fundamental probability.
    public var alpha: Double
    /// Weight on the log of the public (odds-implied) probability.
    public var beta: Double
    public var weights: [String: Double]
    /// Share of full Kelly to stake (0.25 is quarter Kelly).
    public var kellyFraction: Double
    /// Smallest expected profit per $1 worth betting.
    public var minEdge: Double
    /// How much the odds are assumed to shorten between now and the bell.
    public var oddsHaircut: Double
    /// Most of the bankroll that can go on a single race.
    public var maxRaceFraction: Double
    /// Exponents that flatten Harville's second and third place estimates.
    public var lambdaSecond: Double
    public var lambdaThird: Double
    public var trainedOnRaces: Int
    public var trainedAt: Date?
    /// When on (or never set), stakes shrink until unseen races show the model beating the crowd.
    public var autoKelly: Bool?

    public var sizesByEvidence: Bool { autoKelly ?? true }

    public init() {
        alpha = 0.30
        beta = 0.80
        weights = Dictionary(uniqueKeysWithValues: Factor.allCases.map { ($0.rawValue, $0.defaultWeight) })
        kellyFraction = 0.25
        minEdge = 0.05
        oddsHaircut = 0.10
        maxRaceFraction = 0.05
        lambdaSecond = 0.81
        lambdaThird = 0.65
        trainedOnRaces = 0
        trainedAt = nil
    }

    public func weight(_ f: Factor) -> Double { weights[f.rawValue] ?? f.defaultWeight }
    public mutating func setWeight(_ f: Factor, _ v: Double) { weights[f.rawValue] = v }
}
