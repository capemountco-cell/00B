import SwiftUI

/// Colours and shapes taken from the reference design: black canvas, white pill
/// buttons, frosted panels with hairline borders, small tracked-out labels.
enum Palette {
    static let background = Color.black
    static let panel = Color.white.opacity(0.05)
    static let panelStrong = Color.white.opacity(0.08)
    static let hairline = Color.white.opacity(0.10)
    static let dim = Color.white.opacity(0.60)
    static let faint = Color.white.opacity(0.42)
    static let amber = Color(red: 0.99, green: 0.83, blue: 0.47)
    static let good = Color(red: 0.40, green: 0.87, blue: 0.58)
    static let bad = Color(red: 0.98, green: 0.47, blue: 0.47)
    static let accent = Color(red: 0.47, green: 0.58, blue: 1.0)
    static let accentPink = Color(red: 0.86, green: 0.55, blue: 0.95)
    static let accentCyan = Color(red: 0.45, green: 0.85, blue: 0.95)
}

enum Fmt {
    static func pct(_ v: Double, digits: Int = 0) -> String {
        guard v.isFinite else { return "—" }
        return String(format: "%.\(digits)f%%", v * 100)
    }

    static func signedPct(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        return String(format: "%+.0f%%", v * 100)
    }

    static func money(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        let whole = abs(v - v.rounded()) < 0.005
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.currencySymbol = "$"
        f.maximumFractionDigits = whole ? 0 : 2
        f.minimumFractionDigits = whole ? 0 : 2
        return f.string(from: NSNumber(value: v)) ?? "$\(v)"
    }

    static func signedMoney(_ v: Double) -> String {
        (v >= 0 ? "+" : "−") + money(abs(v))
    }

    static func number(_ v: Double) -> String {
        abs(v - v.rounded()) < 0.005 ? String(Int(v.rounded())) : String(format: "%.1f", v)
    }
}

/// Soft coloured glows behind the content, as on the reference landing screen.
struct Backdrop: View {
    var strength: Double = 1
    var body: some View {
        ZStack {
            Palette.background
            GeometryReader { geo in
                let w = geo.size.width
                Circle().fill(Palette.accent.opacity(0.28 * strength)).frame(width: w * 0.9).blur(radius: 90)
                    .offset(x: -w * 0.35, y: -w * 0.3)
                Circle().fill(Palette.accentPink.opacity(0.16 * strength)).frame(width: w * 0.8).blur(radius: 100)
                    .offset(x: w * 0.5, y: w * 0.2)
                Circle().fill(Palette.accentCyan.opacity(0.10 * strength)).frame(width: w * 0.7).blur(radius: 110)
                    .offset(x: w * 0.1, y: geo.size.height * 0.6)
            }
        }
        .ignoresSafeArea()
    }
}

struct LogoMark: View {
    var body: some View {
        Text("BENTER")
            .font(.system(size: 20, weight: .black))
            .fontWidth(.compressed)
            .kerning(0.5)
            .foregroundStyle(.black)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.white)
            .accessibilityLabel("Benter")
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .kerning(1.8)
            .foregroundStyle(Palette.faint)
    }
}

struct GlassPanel<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
    }
}

struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }
    var kind: Kind = .primary
    var large = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 17 : 16, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(kind == .primary ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: large ? 56 : 48)
            .padding(.horizontal, 20)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(kind == .secondary ? Palette.hairline : Color.clear))
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }

    private var fill: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return Palette.panelStrong
        case .danger: return Palette.bad.opacity(0.9)
        }
    }
}

/// A selectable pill, 44 points tall.
struct Chip: View {
    let label: String
    let active: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? Color.black : Color.white.opacity(0.8))
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Capsule().fill(active ? Color.white : Color.white.opacity(0.04)))
                .overlay(Capsule().strokeBorder(active ? Color.white : Palette.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct ChipRow<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    Chip(label: option.1, active: selection == option.0) { selection = option.0 }
                }
            }
        }
    }
}

struct Badge: View {
    let text: String
    var tint: Color = .white
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.25)))
    }
}

struct BankrollBadge: View {
    let amount: Double
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "dollarsign.circle.fill").foregroundStyle(Palette.amber)
            Text(Fmt.money(amount)).monospacedDigit().foregroundStyle(.white)
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Capsule().fill(Palette.panelStrong))
        .overlay(Capsule().strokeBorder(Palette.hairline))
        .accessibilityLabel("Bankroll \(Fmt.money(amount))")
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var tint: Color = .white
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(label)
            Text(value)
                .font(.system(size: 24, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A labelled text box with a full-height tap area.
struct Field: View {
    let label: String
    var prompt: String = ""
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(label)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Palette.faint))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: 50)
                .background(Capsule().fill(Color.white.opacity(0.04)))
                .overlay(Capsule().strokeBorder(Palette.hairline))
                .textFieldStyle(.plain)
        }
    }
}

/// Page scaffold: scrolling column on the dark backdrop, capped in width for the Mac.
struct Page<Content: View>: View {
    var glow: Double = 0.45
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Backdrop(strength: glow))
    }
}

struct PageHeader: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(eyebrow)
            Text(title)
                .font(.system(size: 32, weight: .semibold))
                .kerning(-0.6)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct BodyText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 16))
            .foregroundStyle(Palette.dim)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}
