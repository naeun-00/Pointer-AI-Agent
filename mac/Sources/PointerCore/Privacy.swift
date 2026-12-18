import Foundation

/// Privacy guards applied before any text leaves the Mac.
public enum Privacy {
    private static let email = try! NSRegularExpression(pattern: #"[\w.+-]+@[\w-]+\.[\w.-]+"#)
    private static let number = try! NSRegularExpression(pattern: #"\+?\d[\d\s-]{7,}\d"#)
    private static let apiKey = try! NSRegularExpression(pattern: #"\b(?:sk|pk|ghp|xox[abp])[-_][A-Za-z0-9_-]{10,}\b"#)
    private static let spaces = try! NSRegularExpression(pattern: #"\s+"#)

    private static func replace(_ re: NSRegularExpression, in s: String, with t: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    /// Masks emails, long digit runs (phone, account, card numbers) and API-key-like strings.
    public static func redact(_ text: String) -> String {
        var s = replace(email, in: text, with: "[이메일]")
        s = replace(number, in: s, with: "[번호]")
        s = replace(apiKey, in: s, with: "[키]")
        return s
    }

    /// Collapses whitespace, trims, redacts and caps length.
    public static func clean(_ text: String, max: Int = 1200) -> String {
        let collapsed = replace(spaces, in: text, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let r = redact(collapsed)
        return r.count > max ? String(r.prefix(max)) + "…" : r
    }

    /// Apps that are never read, by bundle identifier.
    public static let defaultExcludedApps: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
    ]

    /// Accessibility roles/subroles that must never be read.
    public static func isSensitiveRole(role: String?, subrole: String?) -> Bool {
        subrole == "AXSecureTextField" || role == "AXSecureTextField"
    }

    /// Field labels that suggest secrets even when the field is not a secure field.
    public static func looksSensitive(label: String?) -> Bool {
        guard let l = label?.lowercased(), !l.isEmpty else { return false }
        let needles = ["password", "passcode", "pin", "otp", "cvv", "cvc", "card number", "ssn",
                       "secret", "token", "비밀번호", "카드", "계좌", "주민", "인증번호"]
        return needles.contains { l.contains($0) }
    }
}
