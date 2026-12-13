import SwiftUI
import BenterCore

struct SettleSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let raceID: UUID

    @State private var first: UUID?
    @State private var second: UUID?
    @State private var third: UUID?
    @State private var winnerOdds = ""
    @State private var payouts: [UUID: String] = [:]

    private var race: Race? { store.state.race(raceID) }
    private var order: [UUID] { [first, second, third].compactMap { $0 } }

    /// Open place, show and exacta bets that cash with the chosen order and need a posted payout.
    private var cashing: [Bet] {
        guard first != nil else { return [] }
        return store.state.bets.filter {
            $0.raceID == raceID && $0.status == .open && $0.kind != .win && AppState.hits($0, order: order)
        }
    }

    var body: some View {
        NavigationStack {
            Page(glow: 0.3) {
                PageHeader(eyebrow: "Make official", title: "Who finished where?",
                           subtitle: "Bets settle at the final odds, the way the tote pays.")
                if let race {
                    GlassPanel {
                        picker("First", $first, race, excluding: [second, third])
                        picker("Second", $second, race, excluding: [first, third])
                        if race.active.count > 2 { picker("Third", $third, race, excluding: [first, second]) }
                    }
                    if first != nil {
                        GlassPanel {
                            Field(label: "Winner's final odds", prompt: "5-2", text: $winnerOdds).oddsKeyboard()
                            BodyText("Odds often shorten in the last minute. Enter the final price so your results are honest.")
                        }
                    }
                    if !cashing.isEmpty {
                        GlassPanel {
                            SectionLabel("Posted $2 payouts")
                            ForEach(cashing) { bet in
                                Field(label: "\(bet.kind.title) · \(bet.selectionLabel)", prompt: "0.00", text: payoutBinding(bet.id))
                                    .decimalKeyboard()
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Make official") { settle() }
                    .buttonStyle(PillButtonStyle())
                    .disabled(!ready)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .inlineTitle()
        }
        .sheetSizing()
        .preferredColorScheme(.dark)
        .onChange(of: first) { _, id in
            if let id, let o = race?.runner(id)?.odds { winnerOdds = Odds.format(o) } else { winnerOdds = "" }
        }
    }

    private var ready: Bool {
        guard first != nil else { return false }
        if third != nil && second == nil { return false }
        return cashing.allSatisfy { (Double(payouts[$0.id] ?? "") ?? 0) >= 2 }
    }

    private func payoutBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { payouts[id] ?? "" }, set: { payouts[id] = $0 })
    }

    private func picker(_ label: String, _ selection: Binding<UUID?>, _ race: Race, excluding: [UUID?]) -> some View {
        let taken = Set(excluding.compactMap { $0 })
        let choices = race.active.filter { !taken.contains($0.id) }.sorted { $0.number < $1.number }
        return HStack {
            Text(label).font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
            Spacer()
            Picker(label, selection: selection) {
                Text("Choose").tag(UUID?.none)
                ForEach(choices) { r in Text("#\(r.number) \(r.name)").tag(UUID?.some(r.id)) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(.white)
        }
        .frame(minHeight: 48)
    }

    private func settle() {
        guard let first else { return }
        let final = Odds.parse(winnerOdds)
        var per2: [UUID: Double] = [:]
        for bet in cashing { if let v = Double(payouts[bet.id] ?? "") { per2[bet.id] = v } }
        let finishing = order
        store.update { s in
            if let final, var r = s.race(raceID), let i = r.runners.firstIndex(where: { $0.id == first }) {
                r.runners[i].odds = final
                s.upsert(r)
            }
            s.settle(raceID: raceID, order: finishing, payoutPer2: per2)
        }
        store.say("Race made official")
        dismiss()
    }
}
