import SwiftUI
import Charts
import BenterCore

struct ModelView: View {
    @Environment(Store.self) private var store
    @State private var bankrollText = ""
    @State private var confirmingReset = false

    var body: some View {
        let params = store.state.params
        let report = store.state.fitReport
        Page {
            PageHeader(eyebrow: "Model", title: "How it decides",
                       subtitle: "Your handicapping blended with the crowd, then sized with Kelly.")
            trainPanel(report)
            GlassPanel {
                SectionLabel("Blend")
                SliderRow(title: "Trust in your inputs", value: store.binding(\.params.alpha), range: 0...1.5, step: 0.05,
                          display: String(format: "%.2f", params.alpha))
                SliderRow(title: "Trust in the crowd", value: store.binding(\.params.beta), range: 0...1.5, step: 0.05,
                          display: String(format: "%.2f", params.beta))
                BodyText("The crowd is hard to beat, so it starts with most of the weight. Training refits the blend from winners, and the input weights from first, second and third.")
            }
            GlassPanel {
                SectionLabel("Staking")
                Toggle(isOn: Binding(get: { store.state.params.sizesByEvidence },
                                     set: { v in store.update { $0.params.autoKelly = v } })) {
                    Text("Size stakes by evidence").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                }
                .tint(Palette.accent)
                .frame(minHeight: 44)
                SliderRow(title: params.sizesByEvidence ? "Most of full Kelly" : "Share of full Kelly",
                          value: store.binding(\.params.kellyFraction), range: 0.05...1, step: 0.05,
                          display: Fmt.pct(params.kellyFraction))
                if params.sizesByEvidence {
                    Text("Using \(Fmt.pct(store.state.effectiveKellyFraction)) of full Kelly now. It stays at \(Fmt.pct(Evidence.floor)) until the model beats the odds on races it hasn't seen, then grows with the number of races.")
                        .font(.system(size: 14)).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
                }
                SliderRow(title: "Smallest edge to bet", value: store.binding(\.params.minEdge), range: 0...0.3, step: 0.01,
                          display: Fmt.pct(params.minEdge))
                SliderRow(title: "Late-odds haircut", value: store.binding(\.params.oddsHaircut), range: 0...0.3, step: 0.01,
                          display: Fmt.pct(params.oddsHaircut))
                SliderRow(title: "Most on one race", value: store.binding(\.params.maxRaceFraction), range: 0.01...0.2, step: 0.01,
                          display: Fmt.pct(params.maxRaceFraction))
                BodyText("The haircut assumes odds shorten before the bell, as computer teams bet late. Full Kelly is too aggressive for a model this young.")
            }
            GlassPanel {
                Field(label: "Starting bankroll ($)", prompt: "1000", text: $bankrollText).decimalKeyboard()
                    .onChange(of: bankrollText) { _, text in
                        if let v = Double(text), v >= 10, v != store.state.startingBankroll {
                            store.update { $0.startingBankroll = v }
                        }
                    }
            }
            GlassPanel {
                SectionLabel("Input weights")
                BodyText("How much each input moves a runner's chance, per standard deviation within the field.")
                ForEach(Factor.allCases) { factor in
                    SliderRow(title: factor.title, value: weightBinding(factor), range: -1...1, step: 0.01,
                              display: String(format: "%+.2f", params.weight(factor)))
                }
                Button("Reset weights and blend") { confirmingReset = true }
                    .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
            }
        }
        .onAppear { bankrollText = Fmt.number(store.state.startingBankroll) }
        .confirmationDialog("Reset the model?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset to starting values", role: .destructive) {
                store.update { s in
                    let fresh = ModelParams()
                    s.params.weights = fresh.weights
                    s.params.alpha = fresh.alpha
                    s.params.beta = fresh.beta
                    s.params.trainedOnRaces = 0
                    s.params.trainedAt = nil
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Staking settings and your races are kept.")
        }
    }

    private func weightBinding(_ factor: Factor) -> Binding<Double> {
        Binding(get: { store.state.params.weight(factor) }, set: { v in store.update { $0.params.setWeight(factor, v) } })
    }

    private func trainPanel(_ report: FitReport) -> some View {
        let needed = Trainer.minimumRaces
        let calibration = store.state.calibration
        return GlassPanel {
            SectionLabel("Evidence")
            if report.races == 0 {
                Text("No official races yet").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                BodyText("Make races official and Benter scores the model against the crowd. After \(needed) races it can refit itself.")
            } else {
                HStack(spacing: 0) {
                    evidence("Races", "\(report.races)", .white)
                    evidence("Model fit", String(format: "%.3f", report.r2Model),
                             report.races >= needed && report.r2Model > report.r2Public ? Palette.good : .white)
                    evidence("Crowd fit", String(format: "%.3f", report.r2Public), Palette.dim)
                }
                BodyText(report.races < needed
                         ? "Only \(report.races) official races so far. That's too few to tell skill from luck, so read these as placeholders. Fit is Benter's pseudo R², higher is better."
                         : report.r2Model > report.r2Public
                         ? "The model explains winners better than the odds alone on these races. Fit is Benter's pseudo R², higher is better."
                         : "So far the odds alone explain winners at least as well as the model. Fit is Benter's pseudo R², higher is better.")
                if calibration.count >= 2 {
                    Chart(calibration) { bucket in
                        BarMark(x: .value("Predicted", Fmt.pct(bucket.meanPredicted)), y: .value("Won", bucket.winRate * 100))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .cornerRadius(4)
                        PointMark(x: .value("Predicted", Fmt.pct(bucket.meanPredicted)), y: .value("Expected", bucket.meanPredicted * 100))
                            .foregroundStyle(Palette.amber)
                            .symbolSize(70)
                    }
                    .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(Palette.faint) } }
                    .chartYAxis {
                        AxisMarks { _ in
                            AxisGridLine().foregroundStyle(Palette.hairline)
                            AxisValueLabel().foregroundStyle(Palette.faint)
                        }
                    }
                    .frame(height: 170)
                    Text("Bars: how often runners won (%). Dots: what the model predicted. They should match.")
                        .font(.system(size: 13)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let e = store.state.evidence, e.tested > 0 {
                Divider().overlay(Palette.hairline)
                SectionLabel("On \(e.tested) races it hadn't seen")
                HStack(spacing: 0) {
                    evidence("Model fit", String(format: "%.3f", e.r2Model), e.beatsCrowd ? Palette.good : Palette.bad)
                    evidence("Crowd fit", String(format: "%.3f", e.r2Public), Palette.dim)
                    evidence("Miss", Fmt.pct(e.calibrationError, digits: 1), .white)
                }
                BodyText(e.beatsCrowd
                         ? "Trained on the earlier 80% of your races and scored on the latest 20%, the method beat the odds. Miss is the average gap between predicted and actual win rates."
                         : "Trained on the earlier 80% of your races and scored on the latest 20%, the method did not beat the odds, so stakes stay small. Small test samples swing a lot.")
            } else if report.races > 0 {
                Text("The unseen-race check starts at \(Evidence.minimumRaces) official races.")
                    .font(.system(size: 13)).foregroundStyle(Palette.faint)
            }
            Button(report.races >= needed ? "Train on \(report.races) races" : "Train (needs \(needed - report.races) more races)") {
                var changed = false
                store.update { changed = $0.train() }
                store.say(changed ? "Model refit on \(report.races) races" : "Nothing to change yet")
            }
            .buttonStyle(PillButtonStyle(kind: report.races >= needed ? .primary : .secondary, large: false))
            .disabled(report.races < needed)
            if let at = store.state.params.trainedAt {
                Text("Last trained \(at.formatted(date: .abbreviated, time: .shortened)) on \(store.state.params.trainedOnRaces) races")
                    .font(.system(size: 13)).foregroundStyle(Palette.faint)
            }
        }
    }

    private func evidence(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(1.2).foregroundStyle(Palette.faint)
            Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let display: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                Spacer()
                Text(display).font(.system(size: 16, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            }
            Slider(value: $value, in: range, step: step)
                .tint(.white)
                .frame(minHeight: 44)
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
    }
}
