import SwiftUI

enum CardStyle {
    static let accent = Color(red: 0.85, green: 0.47, blue: 0.18)

    /// der — blue, die — red, das — green (common colour code in German courses).
    static func articleColor(_ article: String?) -> Color {
        switch article?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "der": return .blue
        case "die": return .red
        case "das": return .green
        default: return .primary
        }
    }

    static func kindTitle(_ kind: String?) -> String? {
        switch kind?.lowercased() {
        case "grammar": return L("common.grammar")
        case "idiom": return L("common.idiom")
        case "word": return L("common.word")
        case "colloquial": return L("common.colloquial")
        case "culture": return L("common.culture")
        case "humor": return L("common.humour")
        default: return nil
        }
    }

    static func languageName(_ code: String) -> String {
        Locale(identifier: "ru").localizedString(forLanguageCode: code)?.capitalized ?? code
    }
}

/// "das Haus" with the article coloured.
struct Headword: View {
    let card: Card
    var size: CGFloat = 32
    /// follows the text size chosen in the system (Dynamic Type)
    @ScaledMetric(relativeTo: .title) var factor: CGFloat = 1   // not private: callers use the memberwise init
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let a = card.article, !a.isEmpty {
                Text(a).foregroundStyle(CardStyle.articleColor(a))
            }
            Text(card.term)
        }
        .font(.system(size: size * factor, weight: .bold))
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.6)       // long words shrink instead of being cut
    }
}


extension View {
    /// iPhone/iPad: icon buttons get the 44×44 pt touch area Apple asks for. No change on the Mac.
    @ViewBuilder
    func touchTarget() -> some View {
        #if os(iOS)
        self.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }
}
