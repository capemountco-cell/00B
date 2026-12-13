import SwiftUI
import BenterCore

struct RaceDetailView: View {
    enum Board: Hashable { case win, placeShow, exacta }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let raceID: UUID

    @State private var board: Board = .win
    @State private var editing: Runner?
    @State private var exacta: ExactaQuote?
    @State private var settling = false
    @State private var confirmingDelete = false
    @State private var briefing = false
    @State private var editingDetails = false

    var body: some View {
        if let race = store.state.race(raceID) {
            content(race)
        } else {
            Page { BodyText("This race was removed.") }
        }
    }

    private func content(_ race: Race) -> some View {
        let quotes = store.state.quotes(for: race)
        return Page {
            PageHeader(eyebrow: "\(race.track.isEmpty ? "Race" : race.track) · Race \(race.raceNumber)",
                       title: headline(race, quotes),
                       subtitle: [race.distance, race.surface].filter { !$0.isEmpty }.joined(separator: " · "))
            if race.isSettled { resultPanel(race) } else { boardSummary(race, quotes) }
            ChipRow(options: [(Board.win, "Win"), (Board.placeShow, "Place & show"), (Board.exacta, "Exacta")],
                    selection: $board)
            switch board {
            case .win, .placeShow:
                ForEach(race.runners.sorted { $0.number < $1.number }) { runner in
                    Button { editing = runner } label: {
                        RunnerCard(runner: runner, quote: quotes.first { $0.id == runner.id },
                                   showPlace: board == .placeShow, minEdge: store.state.params.minEdge,
                                   finish: race.finishOrder.firstIndex(of: runner.id).map { $0 + 1 })
                    }
                    .buttonStyle(.plain)
                }
                if !race.isSettled {
                    Button { addRunner(race) } label: { Label("Add a runner", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                }
            case .exacta:
                exactaList(race)
            }
            briefPanel(race)
            if !race.isSettled {
                Button("Make official") { settling = true }
                    .buttonStyle(PillButtonStyle())
                    .disabled(race.active.count < 2)
            }
            if !race.isSettled {
                Button("Edit race details") { editingDetails = true }
                    .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
            }
            Button("Delete race") { confirmingDelete = true }
                .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
        }
        .inlineTitle()
        .sheet(isPresented: $editingDetails) { RaceInfoSheet(raceID: raceID) }
        .onAppear {
            if Demo.screen == "runner", editing == nil { editing = race.runners.first { $0.name == "Marginal Gain" } }
        }
        .sheet(item: $editing) { runner in RunnerSheet(raceID: raceID, runner: runner) }
        .sheet(item: $exacta) { quote in ExactaSheet(raceID: raceID, quote: quote) }
        .sheet(isPresented: $settling) { SettleSheet(raceID: raceID) }
        .confirmationDialog("Delete this race?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete race", role: .destructive) {
                dismiss()
                store.update { $0.deleteRace(raceID) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Open bets on it are removed. Settled bets stay in your ledger.")
        }
    }

    private func headline(_ race: Race, _ quotes: [RunnerQuote]) -> String {
        if race.isSettled { return "Official" }
        let bets = quotes.filter { $0.stake > 0 }.count
        if bets == 0 { return "No bet yet" }
        return bets == 1 ? "One bet clears the bar" : "\(bets) bets clear the bar"
    }

    private func boardSummary(_ race: Race, _ quotes: [RunnerQuote]) -> some View {
        let priced = race.active.compactMap(\.odds)
        let book = priced.map { 1 / ($0 + 1) }.reduce(0, +)
        let total = quotes.map(\.stake).reduce(0, +)
        return HStack(spacing: 12) {
            StatTile(label: "Board adds to", value: priced.count == race.active.count && !priced.isEmpty ? Fmt.pct(book) : "—")
            StatTile(label: "Suggested", value: Fmt.money(total), tint: total > 0 ? Palette.good : .white)
        }
    }

    private func resultPanel(_ race: Race) -> some View {
        let bets = store.state.bets.filter { $0.raceID == race.id && $0.status != .open }
        let profit = bets.map(\.profit).reduce(0, +)
        return GlassPanel {
            SectionLabel("Result")
            ForEach(Array(race.finishOrder.enumerated()), id: \.offset) { index, id in
                if let r = race.runner(id) {
                    HStack {
                        Text(["1st", "2nd", "3rd"][min(index, 2)]).foregroundStyle(Palette.faint).frame(width: 44, alignment: .leading)
                        Text("#\(r.number) \(r.name)").foregroundStyle(.white)
                        Spacer()
                        if let o = r.odds { Text(Odds.format(o)).foregroundStyle(Palette.dim).monospacedDigit() }
                    }
                    .font(.system(size: 17, weight: .medium))
                }
            }
            if !bets.isEmpty {
                Divider().overlay(Palette.hairline)
                HStack {
                    Text("Your bets").foregroundStyle(Palette.dim)
                    Spacer()
                    Text(Fmt.signedMoney(profit)).foregroundStyle(profit >= 0 ? Palette.good : Palette.bad).monospacedDigit()
                }
                .font(.system(size: 17, weight: .semibold))
            }
        }
    }

    private func exactaList(_ race: Race) -> some View {
        let combos = Array(Engine.exactas(race: store.state.enriched(race), params: store.state.params).prefix(12))
        return VStack(alignment: .leading, spacing: 12) {
            BodyText("Fair payouts for the likeliest finishes. Tap one, enter the probable payout from your app, and see if it's an overlay.")
            ForEach(combos) { combo in
                if let a = race.runner(combo.first), let b = race.runner(combo.second) {
                    Button { if !race.isSettled { exacta = combo } } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("#\(a.number) over #\(b.number)")
                                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                                Text("\(a.name) / \(b.name)")
                                    .font(.system(size: 14)).foregroundStyle(Palette.dim).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(Fmt.money(combo.fairPayoutPer2))
                                    .font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                                Text("fair $2 · \(Fmt.pct(combo.prob, digits: 1))")
                                    .font(.system(size: 13)).foregroundStyle(Palette.faint)
                            }
                        }
                        .padding(16)
                        .frame(minHeight: 68)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.panel))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func briefPanel(_ race: Race) -> some View {
        GlassPanel {
            SectionLabel("Analyst brief")
            if race.brief.isEmpty {
                BodyText("A short read on where the model and the crowd disagree, and what could make the model wrong.")
            } else {
                Text(race.brief)
                    .font(.system(size: 16)).foregroundStyle(Color.white.opacity(0.85)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Button {
                briefing = true
                Task {
                    do { try await store.writeBrief(for: raceID) } catch { store.say(error.localizedDescription) }
                    briefing = false
                }
            } label: {
                if briefing {
                    HStack(spacing: 10) { ProgressView(); Text("Writing") }
                } else {
                    Label(race.brief.isEmpty ? "Write a brief" : "Rewrite", systemImage: "sparkles")
                }
            }
            .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
            .disabled(briefing || race.active.count < 2)
        }
    }

    private func addRunner(_ race: Race) {
        let next = (race.runners.map(\.number).max() ?? 0) + 1
        var runner = Runner(number: next, name: "Runner \(next)")
        runner.set(.post, Double(next))
        store.update { s in
            if var r = s.race(raceID) { r.runners.append(runner); s.upsert(r) }
        }
        editing = runner
    }
}

struct RunnerCard: View {
    let runner: Runner
    let quote: RunnerQuote?
    let showPlace: Bool
    let minEdge: Double
    let finish: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("\(runner.number)")
                    .font(.system(size: 17, weight: .bold)).monospacedDigit()
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(runner.scratched ? Color.white.opacity(0.3) : Color.white))
                VStack(alignment: .leading, spacing: 3) {
                    Text(runner.name)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(runner.scratched ? Palette.faint : .white)
                        .strikethrough(runner.scratched)
                        .lineLimit(1)
                    if runner.scratched {
                        Text("Scratched").font(.system(size: 14)).foregroundStyle(Palette.faint)
                    } else if !runner.jockey.isEmpty {
                        Text(runner.jockey).font(.system(size: 14)).foregroundStyle(Palette.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let finish { Badge(text: ["1st", "2nd", "3rd"][min(finish - 1, 2)], tint: Palette.amber) }
                if let quote, !runner.scratched {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Odds.format(quote.odds))
                            .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(quote.oddsAreEstimated ? Palette.dim : .white)
                        if quote.oddsAreEstimated {
                            Text(runner.morningLine == nil ? "no odds" : "morning line")
                                .font(.system(size: 12)).foregroundStyle(Palette.faint)
                        }
                    }
                }
            }
            if let quote, !runner.scratched {
                HStack(spacing: 0) {
                    if showPlace {
                        metric("Place", Fmt.pct(quote.placeProb), .white)
                        metric("Show", Fmt.pct(quote.showProb), .white)
                        metric("Fair place $2", Fmt.money(2 / max(quote.placeProb, 0.001)), Palette.dim)
                    } else {
                        metric("Crowd", Fmt.pct(quote.publicProb), Palette.dim)
                        metric("Model", Fmt.pct(quote.modelProb), .white)
                        metric("Edge", Fmt.signedPct(quote.edge),
                               quote.edge >= minEdge ? Palette.good : (quote.edge < 0 ? Palette.bad : Palette.dim))
                    }
                }
                if !showPlace {
                    ProbabilityBar(crowd: quote.publicProb, model: quote.modelProb)
                    if quote.stake > 0 {
                        HStack {
                            Image(systemName: "arrow.up.right.circle.fill")
                            Text("Kelly says \(Fmt.money(quote.stake)) to win")
                            Spacer()
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.good)
                    }
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder((quote?.stake ?? 0) > 0 && !showPlace ? Palette.good.opacity(0.45) : Palette.hairline))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens runner details")
    }

    private func metric(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(1.2).foregroundStyle(Palette.faint)
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Two thin bars: the crowd's chance in grey, the model's in white.
struct ProbabilityBar: View {
    let crowd: Double
    let model: Double
    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / max(0.6, max(crowd, model))
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(Color.white.opacity(0.28)).frame(width: max(4, crowd * scale), height: 4)
                Capsule().fill(Color.white).frame(width: max(4, model * scale), height: 4)
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// Track, race number, distance and surface. Distance matters: it drives each horse's distance fit.
struct RaceInfoSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let raceID: UUID

    @State private var track = ""
    @State private var distance = ""
    @State private var surface = "Dirt"
    @State private var raceNumber = 1

    var body: some View {
        NavigationStack {
            Page(glow: 0.3) {
                PageHeader(eyebrow: "Race", title: "Details")
                GlassPanel {
                    Field(label: "Track", prompt: "Aqueduct", text: $track).wordsKeyboard()
                    Field(label: "Distance", prompt: "6 furlongs", text: $distance)
                    Text(Distance.meters(from: distance).map { "Read as \(Int($0.rounded())) metres" }
                         ?? "Write it like 6 furlongs, 1 1/16 miles or 1200m")
                        .font(.system(size: 14)).foregroundStyle(Palette.faint)
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel("Surface")
                        ChipRow(options: [("Dirt", "Dirt"), ("Turf", "Turf"), ("Synthetic", "Synthetic")], selection: $surface)
                    }
                    Stepper(value: $raceNumber, in: 1...20) {
                        Text("Race \(raceNumber)").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                    }
                    .frame(minHeight: 44)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.update { s in
                            guard var r = s.race(raceID) else { return }
                            r.track = track.trimmingCharacters(in: .whitespaces)
                            r.distance = distance.trimmingCharacters(in: .whitespaces)
                            r.surface = surface
                            r.raceNumber = raceNumber
                            s.upsert(r)
                        }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .inlineTitle()
        }
        .sheetSizing()
        .preferredColorScheme(.dark)
        .onAppear {
            guard let r = store.state.race(raceID) else { return }
            track = r.track
            distance = r.distance
            surface = ["Dirt", "Turf", "Synthetic"].first { $0.lowercased() == r.surface.lowercased() } ?? "Dirt"
            raceNumber = min(max(r.raceNumber, 1), 20)
        }
    }
}
