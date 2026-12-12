import Foundation
import HintCardsCore

/// The languages the reader speaks or learns, each with a self-assessed level.
/// Explanations, their priority and the word list follow the level of the book's language;
/// other known languages are used for comparisons ("like English …", false friends).
struct LanguageSkill: Codable, Hashable, Identifiable {
    var id = UUID()
    var code: String      // Languages code: "de", "en", "es", "zh", "x-…"
    var level: String     // "native", "A1" … "C2"
}

enum MyLanguages {
    static let key = "myLanguages"
    static let levels = ["A1", "A2", "B1", "B2", "C1", "C2", "native"]

    static func levelName(_ level: String) -> String { level == "native" ? L("lang.native") : level }

    static var list: [LanguageSkill] {
        get {
            if let data = UserDefaults.standard.data(forKey: key),
               let saved = try? JSONDecoder().decode([LanguageSkill].self, from: data) {
                return saved
            }
            // First start: the target is the native language, the book's language at the old single level.
            let d = UserDefaults.standard
            let old = d.string(forKey: Defaults.learnerLevel) ?? "B2"
            var result = [LanguageSkill(code: base(d.string(forKey: Defaults.targetLang) ?? "ru"), level: "native")]
            let src = base(d.string(forKey: Defaults.sourceLang) ?? "de")
            if src != "auto", src != result[0].code { result.append(LanguageSkill(code: src, level: old)) }
            return result
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    /// "de" for "de", "simple-B1" stays as is (callers pass real languages).
    static func base(_ code: String) -> String { code }

    /// The reader's level in this language; the old single setting if the language is not listed.
    static func level(for code: String) -> String {
        if let skill = list.first(where: { $0.code == code }) { return skill.level }
        return UserDefaults.standard.string(forKey: Defaults.learnerLevel) ?? "B2"
    }

    /// Level as the prompt states it.
    static func promptLevel(for code: String) -> String {
        let l = level(for: code)
        return l == "native" ? "C2 (native-like)" : l
    }

    /// "The reader also knows: English (B2), Spanish (A2); native: Russian." — for comparisons in explanations.
    static func otherLanguagesLine(except code: String) -> String {
        let others = list.filter { $0.code != code }
        guard !others.isEmpty else { return "" }
        let native = others.filter { $0.level == "native" }.map { Languages.byCode($0.code).english }
        let learned = others.filter { $0.level != "native" }.map { "\(Languages.byCode($0.code).english) (\($0.level))" }
        var parts: [String] = []
        if !native.isEmpty { parts.append("native language: " + native.joined(separator: ", ")) }
        if !learned.isEmpty { parts.append("also knows: " + learned.joined(separator: ", ")) }
        return "The reader's " + parts.joined(separator: "; ")
            + ". Where it really helps, compare with these languages (similar constructions, cognates, false friends)."
    }
}
