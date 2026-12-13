import SwiftUI
import Charts
import BenterCore

struct BetsView: View {
    @Environment(Store.self) private var store
    @State private var cancelling: Bet?
    @State private var cancellingPick: PickTicket?
    @State private var collecting: PickTicket?
    @State private var payout = ""

    var body: some View {
        let summary = store.state.summary
        let open = store.state.bets.filter { $0.status == .open }
        let done = store.state.bets.filter { $0.status != .open }
        Page {
            PageHeader(eyebrow: "Ledger", title: "Bets",
                       subtitle: "Paper results, settled at final odds.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                StatTile(label: "Bankroll", value: Fmt.money(store.state.bankroll))
                StatTile(label: "Profit", value: Fmt.signedMoney(summary.profit),
                         tint: summary.profit > 0 ? Palette.good : (summary.profit < 0 ? Palette.bad : .white))
                StatTile(label: "Return", value: summary.settled > 0 ? Fmt.signedPct(summary.roi) : "—")
                StatTile(label: "Hit rate", value: summary.settled > 0 ? Fmt.pct(summary.hitRate) : "—")
            }
            if let drift = summary.meanDrift {
                GlassPanel {
                    SectionLabel("Odds after you bet")
                    Text(Fmt.signedPct(drift))
                        .font(.system(size: 28, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(drift < -0.03 ? Palette.bad : .white)
                    BodyText(drift < -0.03
                             ? "On average the price shortened after you bet. Raise the late-odds haircut in Model so edges are judged at the price you really get."
                             : "Average change in the payout between your bet and the final odds. Near zero means the price you saw is the price you got.")
                }
            }
            let curve = store.state.equityCurve
            if curve.count >= 3 {
                GlassPanel {
                    SectionLabel("Bankroll by settled bet")
                    Chart(curve) { point in
                        LineMark(x: .value("Bet", point.index), y: .value("Bankroll", point.bankroll))
                            .foregroundStyle(Color.white)
                            .interpolationMethod(.monotone)
                        AreaMark(x: .value("Bet", point.index), yStart: .value("Start", curve.map(\.bankroll).min() ?? 0),
                                 yEnd: .value("Bankroll", point.bankroll))
                            .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(Palette.faint) } }
                    .chartYAxis {
                        AxisMarks { _ in
                            AxisGridLine().foregroundStyle(Palette.hairline)
                            AxisValueLabel().foregroundStyle(Palette.faint)
                        }
                    }
                    .frame(height: 180)
                }
            }
            if store.state.bets.isEmpty && store.state.pickTickets.isEmpty {
                GlassPanel {
                    Text("No bets yet").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                    BodyText("Open a race, tap a runner and log a paper bet. Make the race official afterwards and the result lands here.")
                }
            }
            if !store.state.pickTickets.isEmpty {
                SectionLabel("Multi-race tickets")
                ForEach(store.state.pickTickets) { ticket in
                    let progress = store.state.progress(of: ticket)
                    if ticket.status == .open {
                        Button {
                            if progress == .hit { payout = ""; collecting = ticket } else { cancellingPick = ticket }
                        } label: { PickRow(ticket: ticket, progress: progress) }
                            .buttonStyle(.plain)
                    } else {
                        PickRow(ticket: ticket, progress: progress)
                    }
                }
            }
            if !open.isEmpty {
                SectionLabel("Open · \(Fmt.money(summary.openStake)) at risk")
                ForEach(open) { bet in
                    Button { cancelling = bet } label: { BetRow(bet: bet) }.buttonStyle(.plain)
                }
            }
            if !done.isEmpty {
                SectionLabel("Settled")
                ForEach(done) { bet in BetRow(bet: bet) }
            }
        }
        .confirmationDialog("Cancel this bet?", isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }),
                            titleVisibility: .visible) {
            Button("Cancel bet", role: .destructive) {
                if let id = cancelling?.id { store.update { $0.cancelBet(id) } }
                cancelling = nil
            }
            Button("Keep it", role: .cancel) { cancelling = nil }
        }
        .confirmationDialog("Cancel this ticket?", isPresented: Binding(get: { cancellingPick != nil }, set: { if !$0 { cancellingPick = nil } }),
                            titleVisibility: .visible) {
            Button("Cancel ticket", role: .destructive) {
                if let id = cancellingPick?.id { store.update { $0.cancelPick(id) } }
                cancellingPick = nil
            }
            Button("Keep it", role: .cancel) { cancellingPick = nil }
        }
        .alert("What did it pay?", isPresented: Binding(get: { collecting != nil }, set: { if !$0 { collecting = nil } })) {
            TextField("Total collected", text: $payout).decimalKeyboard()
            Button("Save") {
                if let id = collecting?.id, let amount = Double(payout), amount >= 0 {
                    store.update { $0.collectPick(id, amount: amount) }
                    store.say("Ticket settled")
                }
                collecting = nil
            }
            Button("Later", role: .cancel) { collecting = nil }
        } message: {
            Text("Every leg came in. Enter the total this ticket collected, as posted by the track.")
        }
    }
}

struct BetRow: View {
    let bet: Bet

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                SectionLabel("\(bet.kind.title) · \(bet.raceTitle)")
                Text(bet.selectionLabel).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(detail).font(.system(size: 14)).foregroundStyle(Palette.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                switch bet.status {
                case .open:
                    Text(Fmt.money(bet.stake)).font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                    Text("open").font(.system(size: 13)).foregroundStyle(Palette.faint)
                case .void:
                    Text("Refunded").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.dim)
                case .won, .lost:
                    Text(Fmt.signedMoney(bet.profit)).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(bet.profit >= 0 ? Palette.good : Palette.bad)
                    Text(bet.status == .won ? "won" : "lost").font(.system(size: 13)).foregroundStyle(Palette.faint)
                }
            }
        }
        .padding(16)
        .frame(minHeight: 76)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var detail: String {
        var parts = ["\(Fmt.money(bet.stake)) at \(Odds.format(bet.oddsAtBet))"]
        if let c = bet.closingOdds, bet.status != .open { parts.append("closed \(Odds.format(c))") }
        if bet.kind == .win || bet.kind == .exacta { parts.append("edge \(Fmt.signedPct(bet.edge))") }
        return parts.joined(separator: " · ")
    }
}

struct PickRow: View {
    let ticket: PickTicket
    let progress: AppState.PickProgress

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                SectionLabel(ticket.title)
                Text(ticket.selectionLabel).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("\(Fmt.money(ticket.cost)) · hit chance \(Fmt.pct(ticket.modelProb, digits: 1)) · edge \(Fmt.signedPct(ticket.edge))")
                    .font(.system(size: 14)).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                switch ticket.status {
                case .won, .lost:
                    Text(Fmt.signedMoney(ticket.profit)).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(ticket.profit >= 0 ? Palette.good : Palette.bad)
                    Text(ticket.status == .won ? "won" : "lost").font(.system(size: 13)).foregroundStyle(Palette.faint)
                case .void:
                    Text("Refunded").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.dim)
                case .open:
                    if progress == .hit {
                        Text("Hit").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.good)
                        Text("enter payout").font(.system(size: 13)).foregroundStyle(Palette.faint)
                    } else {
                        Text(Fmt.money(ticket.cost)).font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                        Text(live).font(.system(size: 13)).foregroundStyle(Palette.faint)
                    }
                }
            }
        }
        .padding(16)
        .frame(minHeight: 76)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var live: String {
        if case .running(let done) = progress { return "\(done) of \(ticket.legs) in" }
        return "open"
    }
}
