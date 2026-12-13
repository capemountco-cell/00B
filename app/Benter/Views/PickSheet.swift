import SwiftUI
import BenterCore

/// Builds a Pick 3 to Pick 6. Benter chooses the horses for the budget; the ticket can be copied
/// straight into a betting app.
struct PickSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var kind = 5
    @State private var startID: UUID?
    @State private var base = 0.5
    @State private var budget = ""
    @State private var takeout = 0.15
    @State private var carryover = ""
    @State private var pool = ""
    @State private var chosen: [UUID: Set<UUID>] = [:]
    @State private var auto = true

    private var open: [Race] {
        store.state.races.filter { !$0.isSettled && $0.active.count >= 2 }
            .sorted { ($0.track, $0.raceNumber) < ($1.track, $1.raceNumber) }
    }

    /// Consecutive open races at one track, starting from the chosen first leg.
    private var legs: [Race] {
        let all = open
        guard !all.isEmpty else { return [] }
        var start = all.firstIndex { $0.id == startID } ?? 0
        if startID == nil {
            for i in all.indices where all[i...].prefix(while: { $0.track == all[i].track }).count >= kind {
                start = i
                break
            }
        }
        let track = all[start].track
        return Array(all[start...].prefix(while: { $0.track == track }).prefix(kind))
    }

    private var ready: Bool { legs.count == kind }
    private var selections: [[UUID]] { legs.map { Array(chosen[$0.id] ?? []) } }

    private var analysis: PickAnalysis? {
        guard ready else { return nil }
        let l = store.state.pickLegs(raceIDs: legs.map(\.id), selections: selections).legs
        return PickMath.analyse(legs: l, base: base, takeout: takeout, carryover: Double(carryover) ?? 0, pool: Double(pool) ?? 0)
    }

    private var baseLabel: String { base < 1 ? "\(Int((base * 100).rounded()))¢" : Fmt.money(base) }

    private var ticketText: String {
        let races = legs
        var lines = ["Pick \(kind) · \(races.first?.track ?? "") · \(baseLabel) base"]
        for race in races {
            let picked = chosen[race.id] ?? []
            let numbers = race.active.filter { picked.contains($0.id) }.map(\.number).sorted().map(String.init)
            lines.append("Race \(race.raceNumber): \(numbers.joined(separator: ", "))")
        }
        if let a = analysis { lines.append("Cost \(Fmt.money(a.cost))") }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            Page(glow: 0.3) {
                PageHeader(eyebrow: "Multi-race", title: "Pick \(kind)",
                           subtitle: "Benter spreads your budget across the legs. Copy the ticket into your betting app.")
                GlassPanel {
                    ChipRow(options: [(3, "Pick 3"), (4, "Pick 4"), (5, "Pick 5"), (6, "Pick 6")], selection: $kind)
                    if open.count > 1 {
                        HStack {
                            Text("First leg").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                            Spacer()
                            Picker("First leg", selection: $startID) {
                                Text("Automatic").tag(UUID?.none)
                                ForEach(open) { r in Text("\(r.track.isEmpty ? "Race" : r.track) R\(r.raceNumber)").tag(UUID?.some(r.id)) }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .tint(.white)
                        }
                        .frame(minHeight: 48)
                    }
                    SectionLabel("Price per combination")
                    ChipRow(options: [(0.2, "20¢"), (0.5, "50¢"), (1.0, "$1"), (2.0, "$2")], selection: $base)
                    Field(label: "Budget for this ticket", prompt: "50", text: $budget).decimalKeyboard()
                }
                if let a = analysis {
                    verdict(a)
                    ForEach(Array(legs.enumerated()), id: \.element.id) { index, race in legPanel(index, race) }
                    if !auto {
                        Button("Let Benter pick again") { auto = true }
                            .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                    }
                    GlassPanel {
                        SectionLabel("Pool")
                        ChipRow(options: [(0.15, "15% take"), (0.20, "20% take"), (0.25, "25% take")], selection: $takeout)
                        Field(label: "Carryover, if any", prompt: "0", text: $carryover).decimalKeyboard()
                        Field(label: "Expected new money in the pool", prompt: "0", text: $pool).decimalKeyboard()
                        BodyText("The track posts its take and any carryover. A carryover is money left by earlier losers, and it is the main reason a Pick 6 can be worth playing.")
                    }
                    BodyText("Estimates. Races are treated as independent, and the payout is inferred from the win odds, which is rougher the earlier you look. Consolation payouts and scratch rules are not counted.")
                } else {
                    GlassPanel {
                        Text("Add \(kind) races in a row").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        BodyText("A Pick \(kind) needs \(kind) open races at the same track. You have \(legs.count) from this starting point. Add the rest from the Races tab, or choose a shorter bet above.")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(analysis.map { "Log ticket · \(Fmt.money($0.cost))" } ?? "Log ticket") { log() }
                    .buttonStyle(PillButtonStyle())
                    .disabled((analysis?.combos ?? 0) == 0)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .inlineTitle()
        }
        .sheetSizing()
        .preferredColorScheme(.dark)
        .onAppear {
            if budget.isEmpty {
                budget = String(Int(max(2, (store.state.params.maxRaceFraction * store.state.available).rounded())))
            }
        }
        .task(id: "\(kind)|\(base)|\(budget)|\(startID?.uuidString ?? "")|\(auto)") {
            if auto { suggest() }
        }
    }

    private func verdict(_ a: PickAnalysis) -> some View {
        let good = a.combos > 0 && a.edge >= store.state.params.minEdge
        return GlassPanel {
            HStack(alignment: .firstTextBaseline) {
                Text(a.combos == 0 ? "Pick a horse in every leg" : (good ? "Bet it" : "Pass"))
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(a.combos == 0 ? .white : (good ? Palette.good : Palette.amber))
                Spacer()
                if a.combos > 0 { Badge(text: Fmt.signedPct(a.edge), tint: good ? Palette.good : Palette.dim) }
            }
            if a.combos > 0 {
                BodyText(good
                         ? "On the model's numbers this ticket returns about \(Fmt.signedPct(a.edge)) per dollar. It will still miss most days."
                         : "On the model's numbers this ticket returns about \(Fmt.signedPct(a.edge)) per dollar, below your \(Fmt.pct(store.state.params.minEdge)) minimum. Skip it unless there is a carryover.")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    StatTile(label: "Cost", value: Fmt.money(a.cost))
                    StatTile(label: "Combinations", value: "\(a.combos)")
                    StatTile(label: "Hit chance", value: Fmt.pct(a.modelProb, digits: a.modelProb < 0.1 ? 1 : 0))
                    StatTile(label: "Crowd says", value: Fmt.pct(a.crowdProb, digits: a.crowdProb < 0.1 ? 1 : 0))
                    StatTile(label: "Likely payout", value: Fmt.money(a.typicalPayout.rounded()))
                    StatTile(label: "Break-even payout", value: Fmt.money(a.fairPayout.rounded()))
                }
                Text(ticketText)
                    .font(.system(size: 16, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.04)))
                    .textSelection(.enabled)
                Button {
                    Clipboard.copy(ticketText)
                    store.say("Ticket copied")
                } label: { Label("Copy ticket", systemImage: "doc.on.doc") }
                    .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
            }
        }
    }

    private func legPanel(_ index: Int, _ race: Race) -> some View {
        let quotes = store.state.quotes(for: race).sorted { $0.modelProb > $1.modelProb }
        let picked = chosen[race.id] ?? []
        let cover = quotes.filter { picked.contains($0.id) }.map(\.modelProb).reduce(0, +)
        let names = race.active.filter { picked.contains($0.id) }.sorted { $0.number < $1.number }
            .map { "#\($0.number) \($0.name)" }.joined(separator: ", ")
        return GlassPanel {
            HStack {
                SectionLabel("Leg \(index + 1) · Race \(race.raceNumber)")
                Spacer()
                Badge(text: "\(Fmt.pct(cover)) covered", tint: picked.isEmpty ? Palette.bad : .white)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quotes) { q in
                        Chip(label: "#\(race.runner(q.id)?.number ?? 0) · \(Fmt.pct(q.modelProb))", active: picked.contains(q.id)) {
                            toggle(race.id, q.id)
                        }
                    }
                }
            }
            Text(names.isEmpty ? "No horse chosen" : names)
                .font(.system(size: 14)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggle(_ race: UUID, _ runner: UUID) {
        auto = false
        var set = chosen[race] ?? []
        if set.contains(runner) { set.remove(runner) } else { set.insert(runner) }
        chosen[race] = set
    }

    private func suggest() {
        let races = legs
        guard races.count == kind else { return }
        let quotes = races.map { store.state.quotes(for: $0) }
        let picks = PickMath.suggest(model: quotes.map { $0.map(\.modelProb) }, base: base, budget: Double(budget) ?? 0)
        var next: [UUID: Set<UUID>] = [:]
        for (l, race) in races.enumerated() {
            next[race.id] = Set(zip(quotes[l], picks[l]).filter { $0.1 }.map { $0.0.id })
        }
        chosen = next
    }

    private func log() {
        let ids = legs.map(\.id)
        let picks = selections
        var failure: AppState.BetError?
        var placed = false
        store.update { s in
            do {
                try s.placePick(raceIDs: ids, selections: picks, base: base, takeout: takeout,
                                carryover: Double(carryover) ?? 0, pool: Double(pool) ?? 0)
                placed = true
            } catch {
                failure = error as? AppState.BetError
            }
        }
        if placed {
            store.say("Ticket logged")
            dismiss()
        } else {
            store.say(failure == .notEnoughBankroll ? "That costs more than your bankroll" : "Pick a horse in every leg")
        }
    }
}
