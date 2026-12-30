import Foundation

/// Lightweight semantic version comparator shared across InvokeAI and Bistre update checks.
public enum SemVer {
    /// Returns `true` if `lhs` represents a strictly newer numeric version than `rhs`.
    /// Strips leading `v`/`V`, whitespace, and `-prerelease` / `+build` suffixes.
    public static func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let a = numericParts(lhs)
        let b = numericParts(rhs)
        guard !a.isEmpty else { return false }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    static func numericParts(_ version: String) -> [Int] {
        let cleaned = version.trimmingCharacters(in: CharacterSet(charactersIn: "vV \t\n\r"))
        let base = cleaned.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? cleaned
        return base.split(separator: ".").compactMap { segment in
            let digits = segment.prefix { $0.isNumber }
            return Int(digits)
        }
    }
}
