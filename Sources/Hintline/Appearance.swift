import SwiftUI
import HintCardsCore
import AppKit
import PDFKit

/// Theme (system / light / dark), dark PDF pages and the fonts of the translation pane.
enum Appearance {
    static let themeKey = "app.theme"            // "system" · "light" · "dark"
    static let pdfDarkKey = "app.pdfDark"        // dark theme: "off" · "invert" · "soft"

    static var theme: String { UserDefaults.standard.string(forKey: themeKey) ?? "system" }

    @MainActor
    static func apply() {
        switch theme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    static var pdfDark: String { UserDefaults.standard.string(forKey: pdfDarkKey) ?? "soft" }
}

/// Fonts of the right pane: original words, their translation in brackets, explanations.
enum PaneFont: String, CaseIterable, Identifiable {
    case original, translation, notes
    var id: String { rawValue }

    var familyKey: String { "font.\(rawValue).family" }   // "" = system serif / system
    var deltaKey: String { "font.\(rawValue).delta" }     // points added to the main size

    var defaultDelta: Double {
        switch self {
        case .original, .translation: return 0
        case .notes: return -2
        }
    }

    var title: String {
        switch self {
        case .original: return L("appearance.original_book_words_and_original")
        case .translation: return L("appearance.translation_in_brackets")
        case .notes: return L("common.explanations")
        }
    }

    var family: String { UserDefaults.standard.string(forKey: familyKey) ?? "" }
    var delta: Double { UserDefaults.standard.object(forKey: deltaKey) as? Double ?? defaultDelta }

    /// The font for this part of the pane at the main size (⌘+ / ⌘−).
    func font(base: Double, weight: Font.Weight = .regular) -> Font {
        let size = CGFloat(max(base + delta, 8))
        if !family.isEmpty { return Font.custom(family, size: size).weight(weight) }
        return Font.system(size: size, weight: weight, design: self == .notes ? .default : .serif)
    }

    static var families: [String] { NSFontManager.shared.availableFontFamilies }
}

extension ReaderPDFView {
    /// In the dark theme the white pages are inverted (hue kept), so they do not glare.
    func updateDarkPages() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let mode = dark ? Appearance.pdfDark : "off"
        wantsLayer = true
        layerUsesCoreImageFilters = true
        if mode != "off" {
            let invert = CIFilter(name: "CIColorInvert")
            let hue = CIFilter(name: "CIHueAdjust")
            hue?.setValue(Double.pi, forKey: kCIInputAngleKey)
            var filters = [invert, hue].compactMap { $0 }
            if mode == "soft", let soft = CIFilter(name: "CIColorMatrix") {
                // black → dark grey, white → light grey: less contrast for reading in the dark
                let k: CGFloat = 0.72, b: CGFloat = 0.13
                soft.setValue(CIVector(x: k, y: 0, z: 0, w: 0), forKey: "inputRVector")
                soft.setValue(CIVector(x: 0, y: k, z: 0, w: 0), forKey: "inputGVector")
                soft.setValue(CIVector(x: 0, y: 0, z: k, w: 0), forKey: "inputBVector")
                soft.setValue(CIVector(x: b, y: b, z: b, w: 0), forKey: "inputBiasVector")
                filters.append(soft)
            }
            contentFilters = filters
            backgroundColor = NSColor(white: 0.82, alpha: 1)   // becomes dark grey once inverted
        } else {
            contentFilters = []
            backgroundColor = .windowBackgroundColor
        }
    }
}

/// Settings page «Оформление».
struct AppearanceSettingsView: View {
    @AppStorage(Appearance.themeKey) private var theme = "system"
    @AppStorage(Appearance.pdfDarkKey) private var pdfDark = "soft"
    @AppStorage(Defaults.fontSize) private var fontSize = Defaults.defaultFontSize
    @AppStorage("font.original.family") private var originalFamily = ""
    @AppStorage("font.translation.family") private var translationFamily = ""
    @AppStorage("font.notes.family") private var notesFamily = ""
    @AppStorage("font.original.delta") private var originalDelta = 0.0
    @AppStorage("font.translation.delta") private var translationDelta = 0.0
    @AppStorage("font.notes.delta") private var notesDelta = -2.0

    private let families = PaneFont.families

    var body: some View {
        Form {
            Section(L("appearance.theme")) {
                Picker(L("appearance.theme"), selection: $theme) {
                    Text(L("appearance.same_as_system")).tag("system")
                    Text(L("appearance.light")).tag("light")
                    Text(L("appearance.dark")).tag("dark")
                }
                .pickerStyle(.segmented)
                Picker(L("appearance.darken_pdf_pages_in_the"), selection: $pdfDark) {
                    Text(L("appearance.pdf_off")).tag("off")
                    Text(L("appearance.pdf_soft")).tag("soft")
                    Text(L("appearance.pdf_invert")).tag("invert")
                }
                Text(L("appearance.the_white_page_is_inverted"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("appearance.translation_pane_fonts")) {
                Stepper(L("appearance.main_size_pt", Int(fontSize)), value: $fontSize, in: 11...26, step: 1)
                fontRow(.original, family: $originalFamily, delta: $originalDelta)
                fontRow(.translation, family: $translationFamily, delta: $translationDelta)
                fontRow(.notes, family: $notesFamily, delta: $notesDelta)
                HStack {
                    Spacer()
                    Button(L("appearance.reset_fonts_to_default")) {
                        originalFamily = ""; translationFamily = ""; notesFamily = ""
                        originalDelta = 0; translationDelta = 0; notesDelta = -2; fontSize = Defaults.defaultFontSize
                    }
                }
            }
            Section(L("appearance.sample")) {
                preview
            }
        }
        .formStyle(.grouped)
        .onChange(of: theme) { Appearance.apply(); NotificationCenter.default.post(name: .darkPagesChanged, object: nil) }
        .onChange(of: pdfDark) { NotificationCenter.default.post(name: .darkPagesChanged, object: nil) }
    }

    private func fontRow(_ role: PaneFont, family: Binding<String>, delta: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(role.title).font(.headline)
            HStack(spacing: 16) {
                Picker(L("appearance.font"), selection: family) {
                    Text(L("appearance.default")).tag("")
                    Divider()
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                .frame(minWidth: 260)        // the chosen font name is not cut ("Стандар…")
                // the arrows stand right after the value they change
                HStack(spacing: 4) {
                    Text(L("appearance.size", delta.wrappedValue >= 0 ? "+" : "", Int(delta.wrappedValue)))
                        .monospacedDigit()
                    Stepper("", value: delta, in: -6...10, step: 1).labelsHidden()
                }
                .fixedSize()
                Spacer(minLength: 0)
            }
        }
    }

    /// A made-up sample in the pane's style (word, translation in brackets, explanation).
    private var preview: some View {
        let o = PaneFont.original, t = PaneFont.translation, n = PaneFont.notes
        _ = (originalFamily, translationFamily, notesFamily, originalDelta, translationDelta, notesDelta) // redraw on change
        return VStack(alignment: .leading, spacing: 8) {
            (Text("Der Hund").font(o.font(base: fontSize, weight: .semibold))
             + Text(L("appearance.the_dog")).font(t.font(base: fontSize)).foregroundColor(.secondary)
             + Text("lief über die Straße").font(o.font(base: fontSize, weight: .semibold))
             + Text(L("appearance.ran_across_the_street")).font(t.font(base: fontSize)).foregroundColor(.secondary))
            Text("Der Hund lief über die Straße.").font(o.font(base: fontSize))
            (Text("über").fontWeight(.semibold) + Text(L("appearance.preposition_with_akkusativ_for_movement")))
                .font(n.font(base: fontSize))
        }
    }
}

extension Notification.Name {
    static let darkPagesChanged = Notification.Name("Hintline.darkPagesChanged")
}
