import Foundation
import Observation
import SwiftUI
import BenterCore

/// The app's single source of truth: the saved state, plus the server client.
@MainActor
@Observable
final class Store {
    private(set) var state: AppState
    var toast: String?
    var lastBackup: Date?

    @ObservationIgnored let api = API()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    nonisolated static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Benter", isDirectory: true)
    }
    nonisolated static var fileURL: URL { directory.appendingPathComponent("state.json") }

    init() {
        if let screen = Demo.screen {
            state = screen == "onboarding" ? AppState() : Demo.state()
        } else {
            state = AppState.load(from: Store.fileURL) ?? AppState()
        }
    }

    /// Every change to saved data goes through here so it reaches the disk.
    func update(_ change: (inout AppState) -> Void) {
        change(&state)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            self?.flush()
        }
    }

    func flush() {
        if Demo.screen != nil { return }
        try? state.save(to: Store.fileURL)
    }

    func binding<T>(_ keyPath: WritableKeyPath<AppState, T>) -> Binding<T> {
        Binding(get: { self.state[keyPath: keyPath] }, set: { v in self.update { $0[keyPath: keyPath] = v } })
    }

    func say(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if Task.isCancelled { return }
            self?.toast = nil
        }
    }

    // MARK: Server

    func readCard(text: String?, imageBase64: String?) async throws -> Race {
        let card = try await api.parseCard(text: text, imageBase64: imageBase64)
        let race = card.race()
        guard race.runners.count >= 2 else { throw API.Failure(code: "no_card") }
        return race
    }

    func writeBrief(for raceID: UUID) async throws {
        guard let race = state.race(raceID) else { return }
        let quotes = state.quotes(for: race)
        let runners: [[String: Any]] = race.active.compactMap { r in
            guard let q = quotes.first(where: { $0.id == r.id }) else { return nil }
            var row: [String: Any] = [
                "number": r.number, "name": r.name, "odds": Odds.format(q.odds),
                "odds_are_morning_line_or_guess": q.oddsAreEstimated,
                "public_prob": (q.publicProb * 1000).rounded() / 1000,
                "model_prob": (q.modelProb * 1000).rounded() / 1000,
                "edge_per_dollar": (q.edge * 1000).rounded() / 1000,
                "suggested_stake": q.stake,
            ]
            var inputs: [String: Double] = [:]
            for f in Factor.allCases { if let v = r.value(f) { inputs[f.title] = v } }
            row["inputs"] = inputs
            return row
        }
        let payload: [String: Any] = [
            "track": race.track, "race_number": race.raceNumber, "distance": race.distance, "surface": race.surface,
            "min_edge": state.params.minEdge, "late_odds_haircut": state.params.oddsHaircut,
            "model_trained_on_races": state.params.trainedOnRaces, "runners": runners,
        ]
        let text = try await api.brief(race: payload)
        update { s in
            if var r = s.race(raceID) { r.brief = text; s.upsert(r) }
        }
    }

    func backUp() async throws {
        let data = try state.encoded()
        let object = try JSONSerialization.jsonObject(with: data)
        try await api.push(state: object)
        lastBackup = Date()
    }

    /// Replaces what is on this device with the cloud copy. Returns false when there is none.
    func restore() async throws -> Bool {
        guard let object = try await api.pull() else { return false }
        let data = try JSONSerialization.data(withJSONObject: object)
        var restored = try AppState.decode(data)
        restored.onboarded = true
        update { $0 = restored }
        return true
    }

    func eraseEverything() {
        update { s in
            let bankroll = s.startingBankroll
            s = AppState()
            s.startingBankroll = bankroll
            s.onboarded = true
        }
    }
}

/// Launching with "-demo <screen>" shows made-up data without touching what's saved.
/// Used to take screenshots in CI.
enum Demo {
    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func state() -> AppState {
        var s = AppState()
        s.onboarded = true
        s.params.minEdge = 0.03
        let winners = [1, 4, 0, 2, 1, 6, 4, 1]
        for (n, w) in winners.enumerated() {
            var race = SampleData.race()
            race.raceNumber = n + 1
            for i in race.runners.indices { race.runners[i].odds = (race.runners[i].odds ?? 5) * (0.8 + 0.07 * Double((i * 3 + n * 5) % 7)) }
            s.upsert(race)
            let pick = race.runners[[4, 4, 0, 2, 7, 6, 4, 2][n]]
            _ = try? s.placeBet(raceID: race.id, runnerID: pick.id, kind: .win, stake: Double(12 + n * 2))
            s.settle(raceID: race.id, order: [race.runners[w].id, race.runners[(w + 2) % 8].id, race.runners[(w + 5) % 8].id])
        }
        for (i, meters) in [1000.0, 1200, 1200, 1400, 1600].enumerated() {
            s.addRun(horse: "Marginal Gain", run: PastRun(date: Date().addingTimeInterval(Double(i - 9) * 30 * 86400), meters: meters,
                                                          performance: [-0.2, 0.3, 0.4, 0.1, -0.3][i]))
        }
        var live = SampleData.race()
        live.track = "Aqueduct"
        live.raceNumber = 7
        live.runners[4].odds = 9
        live.notes = ""
        s.upsert(live)
        if screen == "pick" {
            for n in 1...4 {
                var race = SampleData.race()
                race.track = "Aqueduct"
                race.raceNumber = 7 + n
                race.notes = ""
                for i in race.runners.indices { race.runners[i].odds = (race.runners[i].odds ?? 5) * (0.7 + 0.11 * Double((i * 5 + n * 3) % 7)) }
                s.upsert(race)
            }
            return s
        }
        _ = try? s.placeBet(raceID: live.id, runnerID: live.runners[4].id, kind: .win, stake: 18)
        return s
    }
}
