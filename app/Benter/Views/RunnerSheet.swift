import SwiftUI
import BenterCore

struct RunnerSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let raceID: UUID
    let runner: Runner

    @State private var name = ""
    @State private var number = ""
    @State private var odds = ""
    @State private var morningLine = ""
    @State private var jockey = ""
    @State private var trainer = ""
    @State private var scratched = false
    @State private var factorText: [String: String] = [:]
    @State private var kind: BetKind = .win
    @State private var stake = ""
    @State private var loaded = false
    @State private var confirmingDelete = false
    @State private var runDistance = ""
    @State private var runFinish = ""
    @State private var runField = ""
    @State private var runDate = Date().addingTimeInterval(-30 * 86400)

    private var race: Race? { store.state.race(raceID) }
    private var settled: Bool { race?.isSettled ?? true }
    private var quote: RunnerQuote? {
        guard let race else { return nil }
        return store.state.quotes(for: race).first { $0.id == runner.id }
    }

    var body: some View {
        NavigationStack {
            Page(glow: 0.3) {
                PageHeader(eyebrow: "Runner", title: name.isEmpty ? "Runner" : name)
                if !settled { betPanel }
                GlassPanel {
                    Field(label: "Name", prompt: "Horse name", text: $name).wordsKeyboard()
                    HStack(spacing: 12) {
                        Field(label: "Number", prompt: "1", text: $number).decimalKeyboard()
                        Field(label: "Live odds", prompt: "5-2", text: $odds).oddsKeyboard()
                    }
                    Field(label: "Morning line", prompt: "3-1", text: $morningLine).oddsKeyboard()
                    Toggle(isOn: $scratched) {
                        Text("Scratched").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                    }
                    .tint(Palette.accent)
                    .frame(minHeight: 44)
                }
                GlassPanel {
                    SectionLabel("Handicapping inputs")
                    BodyText("Fill in what you have. Blanks count as average for this field.")
                    ForEach(Factor.allCases.filter { !$0.isComputed }) { factor in
                        VStack(alignment: .leading, spacing: 6) {
                            Field(label: factor.title, prompt: "—", text: factorBinding(factor)).oddsKeyboard()
                            Text(factor.hint).font(.system(size: 13)).foregroundStyle(Palette.faint)
                        }
                    }
                }
                distancePanel
                GlassPanel {
                    Field(label: "Jockey", prompt: "Optional", text: $jockey).wordsKeyboard()
                    Field(label: "Trainer", prompt: "Optional", text: $trainer).wordsKeyboard()
                }
                if !settled {
                    Button("Remove runner") { confirmingDelete = true }
                        .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }.fontWeight(.semibold).disabled(settled)
                }
            }
            .inlineTitle()
            .confirmationDialog("Remove this runner?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Remove runner", role: .destructive) {
                    store.update { s in
                        if var r = s.race(raceID) {
                            r.runners.removeAll { $0.id == runner.id }
                            s.upsert(r)
                            s.bets.removeAll { $0.raceID == raceID && $0.status == .open && $0.selection.contains(runner.id) }
                        }
                    }
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .sheetSizing()
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private var betPanel: some View {
        GlassPanel {
            SectionLabel("Paper bet")
            if let q = quote, !scratched {
                HStack(spacing: 0) {
                    stat("Odds", Odds.format(q.odds))
                    stat("Model", Fmt.pct(chance(q)))
                    stat("Fair", Odds.format(1 / max(chance(q), 0.001) - 1))
                }
                if kind == .win {
                    Text(q.edge >= store.state.params.minEdge
                         ? "Edge \(Fmt.signedPct(q.edge)) after assuming the odds shorten \(Fmt.pct(store.state.params.oddsHaircut)) by the bell."
                         : "Edge \(Fmt.signedPct(q.edge)). That's under your \(Fmt.pct(store.state.params.minEdge)) bar, so the model passes.")
                        .font(.system(size: 15)).foregroundStyle(q.edge >= store.state.params.minEdge ? Palette.good : Palette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Place and show pools pay what's posted after the race. Enter that payout when you make the race official.")
                        .font(.system(size: 15)).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
                }
                ChipRow(options: [(BetKind.win, "Win"), (BetKind.place, "Place"), (BetKind.show, "Show")], selection: $kind)
                Field(label: "Stake ($)", prompt: "2", text: $stake).decimalKeyboard()
                Button("Log \(kind.title.lowercased()) bet") { placeBet() }
                    .buttonStyle(PillButtonStyle())
                    .disabled((Double(stake) ?? 0) < 1)
            } else {
                BodyText(scratched ? "Scratched runners can't be bet." : "Add odds for at least two runners to price this one.")
            }
        }
    }

    /// The horse's recorded runs and what they say about today's distance (Benter, Miel and Turnbough's method).
    private var distancePanel: some View {
        let profile = store.state.profile(for: name)
        let meters = race.flatMap { Distance.meters(from: $0.distance) }
        var named = runner
        named.name = name
        let fit = race.flatMap { store.state.distanceFit(for: named, in: $0) }
        let latest = (race?.date ?? Date()).addingTimeInterval(-86400)
        return GlassPanel {
            SectionLabel("Distance record")
            if HorseProfile.key(name) == nil {
                BodyText("Give the horse its real name and Benter keeps its runs from race to race.")
            } else {
                if let fit, let meters {
                    Text(String(format: "%+.2f", fit))
                        .font(.system(size: 28, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(fit > 0.02 ? Palette.good : (fit < -0.02 ? Palette.bad : .white))
                    BodyText("How today's \(Distance.label(meters)) suits this horse against its own average, where +0.5 is a win and -0.5 is last. Few runs keep it near zero on purpose.")
                } else if meters == nil {
                    BodyText("Add the race distance in Edit race details to use this horse's record.")
                } else {
                    BodyText("No earlier runs on record. Official races add them automatically, or enter past runs below.")
                }
                ForEach(profile?.runs ?? []) { run in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Distance.label(run.meters)).font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                            Text(run.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 13)).foregroundStyle(Palette.faint)
                        }
                        Spacer()
                        Text(String(format: "%+.2f", run.performance))
                            .font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.dim)
                        Button {
                            store.update { $0.removeRun(horse: name, runID: run.id) }
                        } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(Palette.faint)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove this run")
                    }
                }
                Divider().overlay(Palette.hairline)
                Field(label: "Past run distance", prompt: "6 furlongs", text: $runDistance)
                HStack(spacing: 12) {
                    Field(label: "Finished", prompt: "3", text: $runFinish).decimalKeyboard()
                    Field(label: "Field size", prompt: "8", text: $runField).decimalKeyboard()
                }
                DatePicker(selection: $runDate, in: ...latest, displayedComponents: .date) {
                    Text("Date").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                }
                .frame(minHeight: 44)
                Button("Add past run") { addRun(latest: latest) }
                    .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                    .disabled(newRun(latest: latest) == nil)
            }
        }
    }

    private func newRun(latest: Date) -> PastRun? {
        guard let meters = Distance.meters(from: runDistance), let finish = Double(runFinish), let field = Int(runField),
              field >= 2, finish >= 1, finish <= Double(field) else { return nil }
        return PastRun(date: min(runDate, latest), meters: meters,
                       performance: PastRun.performance(position: finish, fieldSize: field))
    }

    private func addRun(latest: Date) {
        guard let run = newRun(latest: latest) else { return }
        store.update { $0.addRun(horse: name, run: run) }
        runDistance = ""
        runFinish = ""
        runField = ""
    }

    private func chance(_ q: RunnerQuote) -> Double {
        switch kind {
        case .place: return q.placeProb
        case .show: return q.showProb
        default: return q.modelProb
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(1.2).foregroundStyle(Palette.faint)
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func factorBinding(_ factor: Factor) -> Binding<String> {
        Binding(get: { factorText[factor.rawValue] ?? "" }, set: { factorText[factor.rawValue] = $0 })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let current = race?.runner(runner.id) ?? runner
        name = current.name
        number = String(current.number)
        odds = current.odds.map(Odds.format) ?? ""
        morningLine = current.morningLine.map(Odds.format) ?? ""
        jockey = current.jockey
        trainer = current.trainer
        scratched = current.scratched
        for f in Factor.allCases {
            if let v = current.value(f) { factorText[f.rawValue] = Fmt.number(v) }
        }
        if let q = quote, q.stake > 0 { stake = Fmt.number(q.stake) } else { stake = "2" }
    }

    private func save() {
        store.update { s in
            guard var r = s.race(raceID), let i = r.runners.firstIndex(where: { $0.id == runner.id }) else { return }
            var x = r.runners[i]
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { x.name = trimmed }
            if let n = Int(number.trimmingCharacters(in: .whitespaces)), n > 0 { x.number = n }
            x.odds = Odds.parse(odds)
            x.morningLine = Odds.parse(morningLine)
            x.jockey = jockey.trimmingCharacters(in: .whitespaces)
            x.trainer = trainer.trimmingCharacters(in: .whitespaces)
            x.scratched = scratched
            for f in Factor.allCases where !f.isComputed {
                let text = (factorText[f.rawValue] ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                x.set(f, Double(text))
            }
            r.runners[i] = x
            s.upsert(r)
        }
    }

    private func placeBet() {
        save()
        guard let amount = Double(stake) else { return }
        var failure: String?
        store.update { s in
            do {
                try s.placeBet(raceID: raceID, runnerID: runner.id, kind: kind, stake: amount)
            } catch AppState.BetError.notEnoughBankroll {
                failure = "That's more than your free bankroll."
            } catch {
                failure = "Couldn't log that bet. Check the odds and stake."
            }
        }
        if let failure {
            store.say(failure)
        } else {
            store.say("\(Fmt.money(amount)) \(kind.title.lowercased()) bet logged")
            dismiss()
        }
    }
}

struct ExactaSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let raceID: UUID
    let quote: ExactaQuote

    @State private var payout = ""
    @State private var stake = "2"

    var body: some View {
        let race = store.state.race(raceID)
        let a = race?.runner(quote.first)
        let b = race?.runner(quote.second)
        let per2 = Double(payout) ?? 0
        let edge = Engine.edge(prob: quote.prob, payoutPer2: per2, haircut: store.state.params.oddsHaircut)
        return NavigationStack {
            Page(glow: 0.3) {
                PageHeader(eyebrow: "Exacta", title: "#\(a?.number ?? 0) over #\(b?.number ?? 0)",
                           subtitle: "\(a?.name ?? "") to win, \(b?.name ?? "") second")
                HStack(spacing: 12) {
                    StatTile(label: "Model chance", value: Fmt.pct(quote.prob, digits: 1))
                    StatTile(label: "Fair $2 payout", value: Fmt.money(quote.fairPayoutPer2))
                }
                GlassPanel {
                    Field(label: "Probable $2 payout in your app", prompt: "48.00", text: $payout).decimalKeyboard()
                    if per2 > 2 {
                        Text(edge >= store.state.params.minEdge
                             ? "Overlay: edge \(Fmt.signedPct(edge)) after the late-odds haircut."
                             : "Edge \(Fmt.signedPct(edge)). Not enough to bet.")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(edge >= store.state.params.minEdge ? Palette.good : Palette.dim)
                    }
                    Field(label: "Stake ($)", prompt: "2", text: $stake).decimalKeyboard()
                    Button("Log exacta") { place(per2) }
                        .buttonStyle(PillButtonStyle())
                        .disabled(per2 <= 2 || (Double(stake) ?? 0) < 1)
                }
                BodyText("Exacta pools usually carry a bigger take than win pools, about 20% at most US tracks, so demand a wider edge.")
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .inlineTitle()
        }
        .sheetSizing()
        .preferredColorScheme(.dark)
    }

    private func place(_ per2: Double) {
        guard let amount = Double(stake) else { return }
        var failed = false
        store.update { s in
            do {
                try s.placeExacta(raceID: raceID, first: quote.first, second: quote.second, stake: amount, probablePayoutPer2: per2)
            } catch {
                failed = true
            }
        }
        store.say(failed ? "Couldn't log that bet. Check the stake against your bankroll." : "\(Fmt.money(amount)) exacta logged")
        if !failed { dismiss() }
    }
}
