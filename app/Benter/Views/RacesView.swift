import SwiftUI
import BenterCore

struct RacesView: View {
    @Environment(Store.self) private var store
    @State private var path: [UUID] = []
    @State private var adding = false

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
                    ForEach(store.state.races) { race in
                        NavigationLink(value: race.id) { RaceRow(race: race) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !store.state.races.isEmpty {
                    Button { adding = true } label: { Label("Add a race", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle())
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
            }
            .sheet(isPresented: $adding) {
                NewRaceSheet { race in
                    store.update { $0.upsert(race) }
                    path = [race.id]
                }
            }
        }
    }

    private var emptyState: some View {
        GlassPanel {
            Text("No races yet")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
            BodyText("Screenshot a race card in your betting app and Benter reads the runners and odds. Or type one in by hand.")
            Button { adding = true } label: { Label("Add a race", systemImage: "plus") }
                .buttonStyle(PillButtonStyle())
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
