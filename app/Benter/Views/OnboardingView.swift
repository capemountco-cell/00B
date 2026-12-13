import SwiftUI
import BenterCore

struct OnboardingView: View {
    @Environment(Store.self) private var store
    @State private var bankroll: Double = 1000

    var body: some View {
        ZStack {
            Backdrop(strength: 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    LogoMark()
                    Spacer()
                    BankrollBadge(amount: bankroll)
                }
                Spacer(minLength: 24)
                SectionLabel("Paper first · 18+")
                    .padding(.bottom, 14)
                (Text("Bet the price,\nnot the horse.\n").foregroundStyle(.white)
                    + Text("Then prove it.").foregroundStyle(Color.white.opacity(0.55)))
                    .font(.system(size: 40, weight: .semibold))
                    .kerning(-1)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("A model blended with the crowd's odds, Kelly staking, and a ledger that tells you if any of it works.")
                    .font(.system(size: 17))
                    .foregroundStyle(Palette.dim)
                    .lineSpacing(3)
                    .padding(.top, 16)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Paper bankroll")
                    ChipRow(options: [(200.0, "$200"), (500.0, "$500"), (1000.0, "$1,000"), (5000.0, "$5,000")],
                            selection: $bankroll)
                }
                .padding(.top, 28)
                Button("Get started") {
                    store.update { s in
                        s.startingBankroll = bankroll
                        s.onboarded = true
                    }
                }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 24)
                Text("Practice money only. Benter places no real bets.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 20)
            .frame(maxWidth: 560)
        }
    }
}
