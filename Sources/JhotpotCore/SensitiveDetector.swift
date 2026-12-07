import Foundation

/// Flags text that looks like a secret so it can be auto-deleted after a short delay.
/// Deliberately conservative: it targets obvious patterns and avoids flagging normal prose.
public enum SensitiveDetector {
    public static func isSensitive(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if looksLikePrivateKey(trimmed) { return true }
        guard !trimmed.isEmpty, trimmed.count <= 512 else { return false }
        return looksLikeCardNumber(trimmed) || looksLikeKnownToken(trimmed) || looksLikeRandomToken(trimmed)
    }

    /// 13–19 digits (spaces or dashes allowed) that pass the Luhn check.
    static func looksLikeCardNumber(_ text: String) -> Bool {
        let allowed = text.allSatisfy { $0.isASCII && ($0.isNumber || $0 == " " || $0 == "-") }
        guard allowed else { return false }
        let digits = text.compactMap { $0.wholeNumberValue }
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    /// Well-known API key and token prefixes.
    static func looksLikeKnownToken(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return false }
        let prefixes = [
            "sk-", "sk_live_", "sk_test_", "rk_live_", "pk_live_",   // OpenAI-style, Stripe
            "ghp_", "gho_", "ghu_", "ghs_", "github_pat_",            // GitHub
            "glpat-",                                                 // GitLab
            "xoxb-", "xoxp-", "xoxa-",                                // Slack
            "AKIA", "ASIA",                                           // AWS access key IDs
            "AIza",                                                   // Google API keys
        ]
        return text.count >= 16 && prefixes.contains { text.hasPrefix($0) }
    }

    /// PEM-encoded private keys ("-----BEGIN ... PRIVATE KEY-----").
    static func looksLikePrivateKey(_ text: String) -> Bool {
        text.hasPrefix("-----BEGIN") && text.prefix(64).contains("PRIVATE KEY")
    }

    /// A single "word" of 24+ characters mixing letters and digits with high entropy,
    /// e.g. a generated password or session token. URLs and paths are excluded.
    static func looksLikeRandomToken(_ text: String) -> Bool {
        guard text.count >= 24, text.count <= 256 else { return false }
        guard !text.contains(where: { $0.isWhitespace }) else { return false }
        if text.contains("://") || text.hasPrefix("/") || text.hasPrefix("~") { return false }
        if text.contains("@") && text.contains(".") { return false } // e-mail addresses
        let hasLower = text.contains { $0.isLowercase }
        let hasUpper = text.contains { $0.isUppercase }
        let hasDigit = text.contains { $0.isNumber }
        let classes = [hasLower, hasUpper, hasDigit].filter { $0 }.count
        guard classes >= 2, hasDigit else { return false }
        return shannonEntropyBitsPerChar(text) >= 4.0
    }

    static func shannonEntropyBitsPerChar(_ text: String) -> Double {
        var counts: [Character: Int] = [:]
        for ch in text { counts[ch, default: 0] += 1 }
        let length = Double(text.count)
        return counts.values.reduce(0.0) { total, count in
            let p = Double(count) / length
            return total - p * log2(p)
        }
    }
}
