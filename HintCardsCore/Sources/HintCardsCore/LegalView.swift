import SwiftUI

/// "About and licenses": the app's own license and the notices of the third-party software and models
/// (Apache-2.0 asks to pass them on with the app). The texts are copies of NOTICE, THIRD_PARTY_NOTICES.md
/// and LICENSE from the repository root, kept in Legal/ of this package.
public enum LegalTexts {
    public static let all: String = {
        ["NOTICE", "THIRD_PARTY_NOTICES.md", "LICENSE"].compactMap { name -> String? in
            for bundle in [AppLanguage.resources, Bundle.main].compactMap({ $0 }) {
                if let url = bundle.url(forResource: name, withExtension: nil, subdirectory: "Legal"),
                   let text = try? String(contentsOf: url, encoding: .utf8) {
                    return text
                }
            }
            return nil
        }.joined(separator: "\n\n――――――――――――――――――――\n\n")
    }()

    /// Version of the running app, e.g. "0.1.0".
    public static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    /// Build number, e.g. "42" (empty when the app has none).
    public static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }
}

public struct LegalView: View {
    public init() {}

    static let repository = URL(string: "https://github.com/mbaryshnikov/hintline")!

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("Hintline · Hint Cards").font(.title3.weight(.semibold))
                Text(L("legal.version", LegalTexts.version)
                     + (LegalTexts.build.isEmpty || LegalTexts.build == LegalTexts.version ? "" : " · " + L("legal.build", LegalTexts.build))).font(.headline)
                HStack(spacing: 16) {
                    Link(L("legal.repository"), destination: Self.repository)
                    Link(L("legal.report_bug"), destination: Self.repository.appendingPathComponent("issues"))
                }
                Text(L("legal.intro")).font(.callout).foregroundStyle(.secondary)
                Divider()
                if LegalTexts.all.isEmpty {
                    Text(L("legal.missing"))
                } else {
                    // Markdown shown formatted: headings, bold, links; tables and license text in a fixed font
                    ForEach(Array(LegalTexts.all.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        Self.render(line)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    @ViewBuilder
    private static func render(_ line: String) -> some View {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("### ") {
            Text(inline(String(t.dropFirst(4)))).font(.subheadline.weight(.semibold)).padding(.top, 4)
        } else if t.hasPrefix("## ") {
            Text(inline(String(t.dropFirst(3)))).font(.headline).padding(.top, 6)
        } else if t.hasPrefix("# ") {
            Text(inline(String(t.dropFirst(2)))).font(.title3.weight(.semibold)).padding(.top, 8)
        } else if t.hasPrefix("|") {
            if !t.replacingOccurrences(of: "|", with: "").allSatisfy({ "-: ".contains($0) }) {
                Text(inline(t.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .replacingOccurrences(of: " | ", with: " · ")))
                    .font(.caption)
            }
        } else if t.isEmpty {
            Color.clear.frame(height: 2)
        } else {
            Text(inline(line)).font(.caption)
        }
    }

    private static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
