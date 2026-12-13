import SwiftUI
import BenterCore

struct GuideView: View {
    @Environment(Store.self) private var store
    @AppStorage("autoBackup") private var autoBackup = false
    @State private var busy = false
    @State private var linkCode = ""
    @State private var confirmingRestore = false
    @State private var confirmingErase = false
    @State private var confirmingLink = false

    private struct Topic: Identifiable {
        let title: String
        let body: String
        var id: String { title }
    }

    private let topics: [Topic] = [
        Topic(title: "What Benter did",
              body: "Bill Benter scored each horse with a statistical model, then blended that score with the public odds, because the crowd knows things no model does. He bet only when his blended chance beat the price, and sized each bet with a fraction of Kelly. His 1994 paper reports the blend explained winners better than either part alone."),
        Topic(title: "Why Hong Kong",
              body: "A closed population of about 1,200 to 1,300 horses racing at two tracks, so every runner's full history is on record. Pools were huge, over US$10 million a race in his paper, so prices were stable and big bets barely moved them. His own estimate: the most a team can take is roughly 0.25% to 0.5% of a race's turnover, so small pools aren't worth it."),
        Topic(title: "Does it work in the US",
              body: "The edge exists but computer teams hold it. They are about a third of US handle, bet in the last seconds through direct tote links, and get rebates that can reach the high teens on some exotic pools. You get none of that on TwinSpires or FanDuel Racing: takeout runs about 16% to 17% on win bets and 20% to 30% on exotics, there is no public betting interface, and the odds you see can shorten after you bet. NYRA, Del Mar and Santa Anita now cut computer teams off from win pools two minutes before post, which helps a little."),
        Topic(title: "What that means for you",
              body: "Treat this as a discipline, not an income. Log paper bets, settle them at final odds, and look at the Model tab's evidence after a few hundred races. Benter used 500 to 1,000 races as a minimum to fit a model. If your fit never beats the crowd's, the honest answer is to pass."),
        Topic(title: "The Simons parallel",
              body: "Same playbook as a quant fund: many small bets with a measured edge, sizing by Kelly, obsessive data cleaning, and constant checks that predictions match outcomes. The difference is cost. A stock trade costs a few hundredths of a percent; a win bet costs about 17% before you start."),
        Topic(title: "What the app does",
              body: "Crowd: the odds with the track's take removed. Model: your inputs through a multinomial logit, blended with the crowd in log space. Edge: expected profit per dollar after a haircut for late odds moves. Stake: Kelly for outcomes where only one can win, scaled down and capped per race. Place, show and exacta chances use Harville's formula with Benter's corrections (0.81 for second, 0.65 for third). Training learns from second and third place too (Bolton and Chapman), is checked on races it has not seen, and stakes stay small until that check is passed. Each horse's runs build a distance preference curve (Benter, Miel and Turnbough)."),
        Topic(title: "Getting the horses' records in",
              body: "Brisnet sells a data file for each track's card, about $1, under Data Files (single file format) on brisnet.com. It uses your TwinSpires login. Download it, then tap Load a Brisnet data file on the Races tab and choose the download. The app opens the .zip itself. Benter fills in every race that day: speed figures, days off, jockey and trainer win rates, career record, class move, weight, and up to ten past runs per horse for the distance curve. The file has the morning line, not live odds, so screenshot the board close to post, or type the odds in, before you trust an edge. Scratches are not in the file; mark them on the race."),
        Topic(title: "Pick 5 and Pick 6",
              body: "Add the races in the sequence, then tap Pick 5 / 6 on the Races tab. Benter starts with its top horse in each leg and spends the rest of your budget wherever one more horse buys the most extra chance of hitting, so it covers wide-open races and stands alone on standouts. The verdict compares the model's chance with what the pool is likely to pay. With no carryover you are fighting a take of 15% to 25%, so most days the answer is pass. Races are treated as independent and the payout is inferred from win odds, so treat the numbers as estimates."),
    ]

    private let papers: [(String, String)] = [
        ("Benter (1994), Computer Based Horse Race Handicapping and Wagering Systems", "https://gwern.net/doc/statistics/decision/1994-benter.pdf"),
        ("Bolton & Chapman (1986), Searching for Positive Returns at the Track", "https://gwern.net/doc/statistics/decision/1986-bolton.pdf"),
        ("Kelly (1956), A New Interpretation of Information Rate", "https://www.princeton.edu/~wbialek/rome/refs/kelly_56.pdf"),
        ("Benter, Miel & Turnbough (1996), Modelling Distance Preference in Thoroughbred Racehorses", "https://www.mathsportinternational.com/anziam/Mathsport%203.pdf#page=212"),
        ("Hausch, Ziemba & Rubinstein (1981), Efficiency of the Market for Racetrack Betting", "https://doi.org/10.1287/mnsc.27.12.1435"),
        ("Thaler & Ziemba (1988), Parimutuel Betting Markets", "https://www.aeaweb.org/articles?id=10.1257/jep.2.2.161"),
        ("Silverman & Suchard (2013), Regularized Conditional Logistic Regression With Frailty", "https://www.ubplj.org/index.php/jpm/article/view/595"),
        ("Sugiura (2026), Leakage-aware Evaluation for Horse-race Prediction", "https://pmc.ncbi.nlm.nih.gov/articles/PMC13646064/"),
    ]

    var body: some View {
        Page {
            PageHeader(eyebrow: "Guide", title: "The method, honestly",
                       subtitle: "What worked in Hong Kong, and what's different for you.")
            ForEach(topics) { topic in
                GlassPanel {
                    Text(topic.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                    BodyText(topic.body)
                }
            }
            GlassPanel {
                SectionLabel("Read the sources")
                ForEach(papers, id: \.1) { paper in
                    if let url = URL(string: paper.1) {
                        Link(destination: url) {
                            HStack(spacing: 12) {
                                Text(paper.0).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.up.right").foregroundStyle(Palette.faint)
                            }
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                    }
                }
            }
            backupPanel
            GlassPanel {
                SectionLabel("Your data")
                Button("Erase races and bets") { confirmingErase = true }
                    .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                BodyText("Benter is a practice and analysis tool. It places no real bets and promises no profit. Bet only where it's legal for you and only what you can afford to lose. If gambling stops being fun, call 1-800-GAMBLER.")
            }
        }
        .confirmationDialog("Replace what's on this device?", isPresented: $confirmingRestore, titleVisibility: .visible) {
            Button("Restore from backup", role: .destructive) { run { try await restore() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Races, bets and model settings here are replaced by the backup.") }
        .confirmationDialog("Erase all races and bets?", isPresented: $confirmingErase, titleVisibility: .visible) {
            Button("Erase", role: .destructive) { store.eraseEverything(); store.say("Erased") }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This can't be undone unless you have a backup.") }
        .confirmationDialog("Link to the other device's backup?", isPresented: $confirmingLink, titleVisibility: .visible) {
            Button("Link and restore", role: .destructive) { link() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This device will use that backup from now on, and what's here is replaced by it.") }
    }

    private var backupPanel: some View {
        GlassPanel {
            SectionLabel("Backup")
            Toggle(isOn: $autoBackup) {
                Text("Back up when I leave the app").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
            }
            .tint(Palette.accent)
            .frame(minHeight: 44)
            Button {
                run {
                    try await store.backUp()
                    store.say("Backed up")
                }
            } label: {
                if busy { ProgressView() } else { Text("Back up now") }
            }
            .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
            .disabled(busy)
            Button("Restore from backup") { confirmingRestore = true }
                .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                .disabled(busy)
            if let at = store.lastBackup {
                Text("Backed up \(at.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 13)).foregroundStyle(Palette.faint)
            }
            Divider().overlay(Palette.hairline)
            SectionLabel("Use on iPhone and Mac")
            BodyText("Copy this device's code, then paste it on the other device to share one backup. Anyone with the code can read the backup, so keep it private.")
            Button("Copy this device's code") {
                Clipboard.copy(API.Identity.load().linkCode)
                store.say("Code copied")
            }
            .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
            Field(label: "Code from the other device", prompt: "Paste here", text: $linkCode).oddsKeyboard()
            Button("Link this device") { confirmingLink = true }
                .buttonStyle(PillButtonStyle(kind: .secondary, large: false))
                .disabled(API.Identity.parse(linkCode: linkCode) == nil || busy)
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            do { try await work() } catch { store.say(error.localizedDescription) }
            busy = false
        }
    }

    private func restore() async throws {
        let found = try await store.restore()
        store.say(found ? "Restored from backup" : "No backup found for this device")
    }

    private func link() {
        guard let identity = API.Identity.parse(linkCode: linkCode) else { return }
        let previous = API.Identity.load()
        identity.save()
        run {
            do {
                let found = try await store.restore()
                linkCode = ""
                store.say(found ? "Linked and restored" : "Linked. No backup there yet")
            } catch {
                previous.save()
                throw error
            }
        }
    }
}
