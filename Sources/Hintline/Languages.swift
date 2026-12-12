import Foundation
import HintCardsCore

struct Language: Identifiable, Hashable {
    let code: String
    let name: String      // shown in the UI (Russian)
    let english: String   // used in the prompt
    let ocr: String?      // Vision OCR language code
    /// CEFR level for "the same language, simplified" targets (A2/B1/B2); nil for real translations.
    var level: String? = nil

    var id: String { code }
    var isSimplified: Bool { level != nil }
}

enum Languages {
    static let auto = Language(code: "auto", name: L("lang.detect_automatically"),
                               english: "the original language of the passage (detect it)", ocr: nil)

    static let builtIn: [Language] = [
        Language(code: "de", name: L("common.german"), english: "German", ocr: "de-DE"),
        Language(code: "en", name: L("common.english"), english: "English", ocr: "en-US"),
        Language(code: "ru", name: L("lang.russian"), english: "Russian", ocr: "ru-RU"),
        Language(code: "uk", name: L("lang.ukrainian"), english: "Ukrainian", ocr: "uk-UA"),
        Language(code: "fr", name: L("lang.french"), english: "French", ocr: "fr-FR"),
        Language(code: "es", name: L("lang.spanish"), english: "Spanish", ocr: "es-ES"),
        Language(code: "it", name: L("lang.italian"), english: "Italian", ocr: "it-IT"),
        Language(code: "pt", name: L("lang.portuguese"), english: "Portuguese", ocr: "pt-BR"),
        Language(code: "nl", name: L("lang.dutch"), english: "Dutch", ocr: nil),
        Language(code: "pl", name: L("lang.polish"), english: "Polish", ocr: nil),
        Language(code: "cs", name: L("lang.czech"), english: "Czech", ocr: nil),
        Language(code: "sv", name: L("lang.swedish"), english: "Swedish", ocr: nil),
        Language(code: "tr", name: L("lang.turkish"), english: "Turkish", ocr: nil),
        Language(code: "zh", name: L("lang.chinese"), english: "Chinese", ocr: "zh-Hans"),
        Language(code: "ja", name: L("lang.japanese"), english: "Japanese", ocr: "ja-JP"),
        Language(code: "ko", name: L("lang.korean"), english: "Korean", ocr: "ko-KR"),
    ]

    /// Built-in languages plus any the user added in Settings (English names, comma-separated).
    static var all: [Language] {
        let raw = UserDefaults.standard.string(forKey: Defaults.customLanguages) ?? ""
        let custom = raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { Language(code: "x-" + $0.lowercased(), name: $0, english: $0, ocr: nil) }
        return builtIn + custom
    }

    static var sourceChoices: [Language] { [auto] + all }

    /// Targets that keep the book's language but explain it in simpler words at a CEFR level,
    /// so a learner keeps thinking in that language (German → simple German B1, English → simple English B2…).
    static let simplified: [Language] = ["A2", "B1", "B2"].map { level in
        Language(code: "simple-" + level, name: L("lang.same_language_simpler", level),
                 english: "simplified", ocr: nil, level: level)
    }

    static func byCode(_ code: String) -> Language {
        if code == auto.code { return auto }
        if let s = simplified.first(where: { $0.code == code }) { return s }
        return all.first { $0.code == code } ?? builtIn[0]
    }
}
