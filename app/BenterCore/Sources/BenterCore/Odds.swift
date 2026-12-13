import Foundation

/// Tote-board odds, always stored as profit "to 1" (5-2 is 2.5, even money is 1).
public enum Odds {
    /// Reads "5-2", "5/2", "9:5", "EVEN", "3.5" or "8" (meaning 8-1). Returns nil if it can't.
    public static func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.isEmpty { return nil }
        if t == "EVEN" || t == "EVENS" || t == "EVN" || t == "EV" { return 1 }
        for sep in ["-", "/", ":"] {
            let parts = t.components(separatedBy: sep)
            if parts.count == 2 {
                guard let a = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                      let b = Double(parts[1].trimmingCharacters(in: .whitespaces)),
                      a > 0, b > 0 else { return nil }
                return a / b
            }
        }
        guard let v = Double(t), v > 0, v.isFinite else { return nil }
        return v
    }

    /// Shows 2.5 as "5-2", 1.8 as "9-5", 8 as "8-1", 3.7 as "3.7-1".
    public static func format(_ odds: Double) -> String {
        guard odds.isFinite, odds > 0 else { return "—" }
        for den in [1.0, 2.0, 5.0] {
            let num = odds * den
            if abs(num - num.rounded()) < 0.005, num.rounded() >= 1 {
                return "\(Int(num.rounded()))-\(Int(den))"
            }
        }
        if odds >= 20 { return "\(Int(odds.rounded()))-1" }
        return String(format: "%.1f-1", odds)
    }

    /// The $2 win payout a tote board would show for these odds.
    public static func payoutPer2(_ odds: Double) -> Double { 2 * (odds + 1) }
}
