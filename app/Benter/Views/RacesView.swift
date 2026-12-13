import SwiftUI
import UniformTypeIdentifiers
import BenterCore

struct RacesView: View {
    @Environment(Store.self) private var store
    @State private var path: [UUID] = []
    @State private var adding = false
    @State private var picking = false
    @State private var importing = false

    var body: some View {
        NavigationStack(path: $path) {
            Page {
                HStack {
                    LogoMark()
                    Spacer()
                    BankrollBadge(amount: store.state.available)
                }
                PageHeader(eyebrow: "Today", title: "Races",
                           subtitle: store.state.races.isEmpty ? nil : "Tap a race to see where the model and the crowd disagree.")
                if store.state.races.isEmpty {
                    emptyState
                } else {
                    Button { importing = true } label: { Label("Load a Brisnet data file", systemImage: "square.and.arrow.down") }
                        .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                    slip
                    ForEach(store.state.races) { race in
                        NavigationLink(value: race.id) { RaceRow(race: race) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !store.state.races.isEmpty {
                    HStack(spacing: 10) {
                        if store.state.races.filter({ !$0.isSettled }).count >= 2 {
                            Button("Pick 5 / 6") { picking = true }
                                .buttonStyle(PillButtonStyle(kind: .secondary))
                        }
                        Button { adding = true } label: { Label("Add a race", systemImage: "plus") }
                            .buttonStyle(PillButtonStyle())
                    }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial)
                }
            }
            .hiddenNavBar()
            .navigationDestination(for: UUID.self) { id in RaceDetailView(raceID: id) }
            .onAppear {
                if Demo.screen == "race" || Demo.screen == "runner", path.isEmpty, let first = store.state.races.first { path = [first.id] }
                if Demo.screen == "add" { adding = true }
                if Demo.screen == "pick" { picking = true }
            }
            .sheet(isPresented: $picking) { PickSheet() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in loadFile(result) }
            .sheet(isPresented: $adding) {
                NewRaceSheet { race in
                    store.update { $0.upsert(race) }
                    path = [race.id]
                }
            }
        }
    }

    /// Every bet the model would make right now, in one list to copy into a betting app.
    private var slipLines: [(race: Race, text: String)] {
        var lines: [(race: Race, text: String)] = []
        let open = store.state.races.filter { !$0.isSettled }
            .sorted { ($0.track, $0.raceNumber) < ($1.track, $1.raceNumber) }
        for race in open where !store.state.bets.contains(where: { $0.raceID == race.id && $0.status == .open }) {
            for q in store.state.quotes(for: race) where q.stake > 0 {
                guard let r = race.runner(q.id) else { continue }
                lines.append((race: race, text: "\(race.track.isEmpty ? "Race" : race.track) R\(race.raceNumber): \(Fmt.money(q.stake)) to win on #\(r.number) \(r.name) at \(Odds.format(q.odds)) or better"))
            }
        }
        return lines
    }

    @ViewBuilder private var slip: some View {
        let lines = slipLines
        if !lines.isEmpty {
            GlassPanel {
                SectionLabel("Bets to place now")
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Button { path = [line.race.id] } label: {
                        HStack {
                            Text(line.text).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.faint)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    Clipboard.copy(lines.map(\.text).joined(separator: "\n"))
                    store.say("Bets copied")
                } label: { Label("Copy all", systemImage: "doc.on.doc") }
                    .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                BodyText("Open a race to log the bet once you have placed it. Races you have already bet are left out.")
            }
        }
    }

    /// Reads a Brisnet single-file past performance file chosen in Files.
    private func loadFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let card = try? BrisnetFile.parse(data) else {
            store.say(url.pathExtension.lowercased() == "zip" ? "Unzip it first, then choose the .DRF file inside"
                                                              : "That isn't a Brisnet data file")
            return
        }
        var summary = AppState.ImportSummary()
        store.update { summary = $0.importCard(card) }
        let count = summary.added + summary.updated
        store.say("\(count) race\(count == 1 ? "" : "s") loaded with past performances")
    }

    private var emptyState: some View {
        GlassPanel {
            Text("No races yet")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
            BodyText("Load a Brisnet data file to fill in a whole day's card with each horse's record. Or screenshot a race card in your betting app and Benter reads the runners and odds.")
            Button { adding = true } label: { Label("Add a race", systemImage: "plus") }
                .buttonStyle(PillButtonStyle())
            Button { importing = true } label: { Label("Load a Brisnet data file", systemImage: "square.and.arrow.down") }
                .buttonStyle(PillButtonStyle(kind: .secondary))
            Button("Try a sample race") {
                let race = SampleData.race()
                store.update { $0.upsert(race) }
                path = [race.id]
            }
            .buttonStyle(PillButtonStyle(kind: .secondary))
        }
    }
}

struct RaceRow: View {
    @Environment(Store.self) private var store
    let race: Race

    var body: some View {
        let quotes = store.state.quotes(for: race)
        let best = quotes.max { $0.edge < $1.edge }
        let pick = best.flatMap { race.runner($0.id) }
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("\(race.track.isEmpty ? "Race" : race.track) · Race \(race.raceNumber)")
                if race.isSettled, let w = race.finishOrder.first.flatMap(race.runner) {
                    Text("Won by #\(w.number) \(w.name)")
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                } else if let pick {
                    Text("#\(pick.number) \(pick.name)")
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                } else {
                    Text("Add runners")
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                }
                Text("\(race.active.count) runners\(race.distance.isEmpty ? "" : " · \(race.distance)")\(race.surface.isEmpty ? "" : " · \(race.surface)")")
                    .font(.system(size: 14)).foregroundStyle(Palette.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            if race.isSettled {
                Badge(text: "Official", tint: Palette.faint)
            } else if let best {
                Badge(text: Fmt.signedPct(best.edge), tint: best.edge >= store.state.params.minEdge ? Palette.good : Palette.dim)
            }
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.faint)
        }
        .padding(18)
        .frame(minHeight: 88)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
