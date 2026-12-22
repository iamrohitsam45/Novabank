import Foundation

/// An amount in integer minor units (paise). No floating point is ever used to compute, compare or send one.
struct Money: Hashable, Comparable, Sendable {
    let minor: Int64

    static let zero = Money(minor: 0)
    /// The largest single amount the API accepts: ₹10 crore.
    static let maximum = Money(minor: 1_000_000_000)

    static func < (lhs: Money, rhs: Money) -> Bool { lhs.minor < rhs.minor }
    static func + (lhs: Money, rhs: Money) -> Money { Money(minor: lhs.minor + rhs.minor) }
    static func - (lhs: Money, rhs: Money) -> Money { Money(minor: lhs.minor - rhs.minor) }
    static prefix func - (value: Money) -> Money { Money(minor: -value.minor) }

    /// Indian digit grouping, e.g. `₹1,23,456.78`. Integer maths only.
    var formatted: String { format(symbol: "₹") }

    /// VoiceOver reads this more naturally than grouped digits.
    var spoken: String {
        let rupees = magnitude / 100, paise = magnitude % 100
        let prefix = minor < 0 ? "minus " : ""
        return prefix + "\(rupees) rupees" + (paise > 0 ? " and \(paise) paise" : "")
    }

    /// Rupees for drawing chart marks only. Never used to compute or send an amount.
    var chartValue: Double { Double(minor) / 100 }

    /// Plain text for an amount field, e.g. `1234.5` for editing.
    var editable: String {
        magnitude % 100 == 0 ? "\(magnitude / 100)" : "\(magnitude / 100).\(String(format: "%02d", Int(magnitude % 100)))"
    }

    private var magnitude: UInt64 { minor.magnitude }

    private func format(symbol: String) -> String {
        let digits = String(magnitude / 100)
        var groups = [String(digits.suffix(3))]
        var rest = digits.dropLast(3)
        while !rest.isEmpty {
            groups.insert(String(rest.suffix(2)), at: 0)
            rest = rest.dropLast(2)
        }
        let paise = String(format: "%02d", Int(magnitude % 100))
        return "\(minor < 0 ? "-" : "")\(symbol)\(groups.joined(separator: ",")).\(paise)"
    }
}

extension Money {
    /// Parses what a person types: `1500`, `1,500.5`, `₹ 99.99`.
    /// Returns nil for anything ambiguous, including more than two decimals.
    init?(userInput: String) {
        let cleaned = userInput.filter { !$0.isWhitespace && $0 != "," && $0 != "₹" }
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !cleaned.isEmpty, cleaned != ".",
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts[0].count <= 12
        else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 2 else { return nil }
        let rupees = Int64(parts[0].isEmpty ? "0" : parts[0]) ?? 0
        let paise = Int64(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0
        self.init(minor: rupees * 100 + paise)
    }
}
