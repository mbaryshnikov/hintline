import SwiftUI
import HintCardsCore
import AppKit

/// Every keyboard shortcut of the app in one place: defaults as before, user's own choice stored in UserDefaults.
enum HotKeyID: String, CaseIterable, Identifiable {
    case openPDF, library, vocabulary, cards, log, help
    case stopTranslation, retranslate
    case addSelection, addParagraphNotes, appleTranslate
    case nextBlock, previousBlock, speak
    case fontBigger, fontSmaller, fontReset, showOriginal, showNotes, selfCheck, goToPage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openPDF: return L("common.open_pdf_2")
        case .library: return L("common.show_hide_library")
        case .vocabulary: return L("common.word_list")
        case .cards: return L("common.cards")
        case .log: return L("common.request_log")
        case .help: return L("hotkeys.shortcut_cheat_sheet")
        case .stopTranslation: return L("common.stop_resume_translation")
        case .retranslate: return L("common.translate_page_again")
        case .addSelection: return L("common.add_selection_to_word_list")
        case .addParagraphNotes: return L("common.paragraph_explanations_word_list")
        case .appleTranslate: return L("common.translate_selection_apple_translate")
        case .nextBlock: return L("common.next_paragraph")
        case .previousBlock: return L("common.previous_paragraph")
        case .speak: return L("common.read_paragraph_aloud_stop")
        case .fontBigger: return L("common.larger_translation_font")
        case .fontSmaller: return L("common.smaller_translation_font")
        case .fontReset: return L("common.default_font_size")
        case .showOriginal: return L("common.show_original_paragraph")
        case .showNotes: return L("common.grammar_notes")
        case .selfCheck: return L("selfcheck.menu")
        case .goToPage: return L("common.go_to_page_2")
        }
    }

    var group: String {
        switch self {
        case .openPDF, .library, .vocabulary, .cards, .log, .help: return L("common.book_and_windows")
        case .stopTranslation, .retranslate: return L("common.translation")
        case .addSelection, .addParagraphNotes, .appleTranslate: return L("common.words")
        case .nextBlock, .previousBlock, .speak: return L("common.reading_by_paragraph")
        case .fontBigger, .fontSmaller, .fontReset, .showOriginal, .showNotes, .selfCheck, .goToPage: return L("common.reading")
        }
    }

    var defaultKey: HotKey? {
        switch self {
        case .openPDF: return HotKey("o", [.command])
        case .library: return HotKey("s", [.control, .command])
        case .vocabulary: return HotKey("d", [.shift, .command])
        case .cards: return HotKey("k", [.option, .command])
        case .log: return HotKey("l", [.shift, .command])
        case .help: return HotKey("/", [.shift, .command])   // ⌘? (⇧⌘/), the system standard for help
        case .stopTranslation: return HotKey(".", [.command])
        case .retranslate: return HotKey("r", [.command])
        case .addSelection: return HotKey("d", [.command])
        case .addParagraphNotes: return HotKey("e", [.shift, .command])   // ⌥⌘D hides the Dock
        case .appleTranslate: return HotKey("t", [.control, .command])   // ⌥⌘T shows/hides the toolbar
        case .nextBlock: return HotKey("down", [.option])
        case .previousBlock: return HotKey("up", [.option])
        case .speak: return HotKey("p", [.option, .command])
        case .fontBigger: return HotKey("+", [.command])
        case .fontSmaller: return HotKey("-", [.command])
        case .fontReset: return HotKey("0", [.command])
        case .showOriginal: return HotKey("o", [.option, .command])
        case .showNotes: return HotKey("n", [.option, .command])
        case .selfCheck: return HotKey("b", [.option, .command])
        case .goToPage: return HotKey("g", [.option, .command])
        }
    }
}

/// A key with modifiers. `key` is one character or a name: up, down, left, right, space, return, tab.
struct HotKey: Codable, Hashable {
    enum Mod: String, Codable, Hashable, CaseIterable { case control, option, shift, command }
    var key: String
    var mods: [Mod]

    init(_ key: String, _ mods: [Mod]) {
        self.key = key.lowercased()
        self.mods = Mod.allCases.filter { mods.contains($0) }   // fixed order ⌃⌥⇧⌘
    }

    var display: String {
        let symbols: [Mod: String] = [.control: "⌃", .option: "⌥", .shift: "⇧", .command: "⌘"]
        let names = ["up": "↑", "down": "↓", "left": "←", "right": "→", "space": L("hotkeys.space"),
                     "return": "↩", "tab": "⇥", "-": "−"]
        return mods.map { symbols[$0]! }.joined() + (names[key] ?? key.uppercased())
    }

    var shortcut: KeyboardShortcut {
        let equivalent: KeyEquivalent
        switch key {
        case "up": equivalent = .upArrow
        case "down": equivalent = .downArrow
        case "left": equivalent = .leftArrow
        case "right": equivalent = .rightArrow
        case "space": equivalent = .space
        case "return": equivalent = .return
        case "tab": equivalent = .tab
        default: equivalent = KeyEquivalent(key.first ?? " ")
        }
        var m: EventModifiers = []
        if mods.contains(.control) { m.insert(.control) }
        if mods.contains(.option) { m.insert(.option) }
        if mods.contains(.shift) { m.insert(.shift) }
        if mods.contains(.command) { m.insert(.command) }
        return KeyboardShortcut(equivalent, modifiers: m)
    }

    /// From a key press while recording; nil for keys that cannot be a shortcut.
    static func from(_ event: NSEvent) -> HotKey? {
        var mods: [Mod] = []
        let f = event.modifierFlags
        if f.contains(.control) { mods.append(.control) }
        if f.contains(.option) { mods.append(.option) }
        if f.contains(.shift) { mods.append(.shift) }
        if f.contains(.command) { mods.append(.command) }
        let named: [UInt16: String] = [126: "up", 125: "down", 123: "left", 124: "right", 49: "space", 36: "return", 48: "tab"]
        if let name = named[event.keyCode] { return HotKey(name, mods) }
        guard var ch = event.charactersIgnoringModifiers, !ch.isEmpty else { return nil }
        // with ⇧ the system reports the shifted character ("?" instead of "/"): keep the plain one when we can
        if mods.contains(.shift), let plain = event.characters(byApplyingModifiers: []), !plain.isEmpty { ch = plain }
        return HotKey(String(ch.prefix(1)), mods)
    }
}

@MainActor
final class HotKeys: ObservableObject {
    static let shared = HotKeys()
    private let storeKey = "hotKeys.v1"

    /// User's choices; a missing entry means "default", `nil` value (stored as "none") means "no shortcut".
    @Published private(set) var custom: [String: HotKey?] = [:]

    private init() {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let saved = try? JSONDecoder().decode([String: HotKey?].self, from: data) else { return }
        custom = saved
    }

    func key(_ id: HotKeyID) -> HotKey? {
        if let entry = custom[id.rawValue] { return entry }
        return id.defaultKey
    }

    func display(_ id: HotKeyID) -> String { key(id)?.display ?? "—" }

    /// Texts name the default shortcuts ("(⌥↓)", "⇧⌘E"); after the user reassigns one, show the new keys there.
    func withCurrentKeys(_ text: String) -> String {
        var changed: [(from: String, to: String)] = []
        for id in HotKeyID.allCases {
            guard let def = id.defaultKey?.display else { continue }
            let now = key(id)?.display ?? "—"
            if now != def { changed.append((def, now)) }
        }
        guard !changed.isEmpty else { return text }
        var result = text
        // longest first, and never inside a longer shortcut ("⌘D" is not replaced inside "⇧⌘D")
        for (i, c) in changed.sorted(by: { $0.from.count > $1.from.count }).enumerated() {
            let pattern = "(?<![⌃⌥⇧⌘])" + NSRegularExpression.escapedPattern(for: c.from)
            result = result.replacingOccurrences(of: pattern, with: "\u{E000}\(i)\u{E001}", options: .regularExpression)
        }
        for (i, c) in changed.sorted(by: { $0.from.count > $1.from.count }).enumerated() {
            result = result.replacingOccurrences(of: "\u{E000}\(i)\u{E001}", with: c.to)
        }
        return result
    }

    func isCustom(_ id: HotKeyID) -> Bool { custom[id.rawValue] != nil }

    func set(_ id: HotKeyID, _ key: HotKey?) {
        if key == id.defaultKey { custom[id.rawValue] = nil } else { custom[id.rawValue] = .some(key) }
        save()
    }

    func reset(_ id: HotKeyID) { custom[id.rawValue] = nil; save() }
    func resetAll() { custom = [:]; save() }

    /// Other actions using the same keys.
    func conflicts(_ id: HotKeyID) -> [HotKeyID] {
        guard let k = key(id) else { return [] }
        return HotKeyID.allCases.filter { $0 != id && key($0) == k }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(custom) { UserDefaults.standard.set(data, forKey: storeKey) }
    }
}

/// `.hotKey(.addSelection)` — the shortcut currently chosen for this action (updates live).
struct HotKeyModifier: ViewModifier {
    @ObservedObject private var keys = HotKeys.shared
    let id: HotKeyID
    func body(content: Content) -> some View {
        content.keyboardShortcut(keys.key(id)?.shortcut)
    }
}

extension View {
    func hotKey(_ id: HotKeyID) -> some View { modifier(HotKeyModifier(id: id)) }
}

// MARK: Settings page

@MainActor
final class HotKeyRecorder: ObservableObject {
    @Published var recording: HotKeyID?
    private var monitor: Any?

    func start(_ id: HotKeyID) {
        stop()
        recording = id
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let id = self.recording else { return event }
            switch event.keyCode {
            case 53: self.stop()                                   // Esc — cancel
            case 51, 117: HotKeys.shared.set(id, nil); self.stop() // Delete — no shortcut
            default:
                guard let key = HotKey.from(event) else { return nil }
                let hasModifier = !key.mods.isEmpty
                let isArrow = ["up", "down", "left", "right"].contains(key.key)
                guard hasModifier || isArrow else { NSSound.beep(); return nil }
                HotKeys.shared.set(id, key)
                self.stop()
            }
            return nil
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = nil
    }
}

struct HotKeysSettingsView: View {
    @ObservedObject private var keys = HotKeys.shared
    @StateObject private var recorder = HotKeyRecorder()

    private var groups: [String] {
        var seen: [String] = []
        for id in HotKeyID.allCases where !seen.contains(id.group) { seen.append(id.group) }
        return seen
    }

    var body: some View {
        Form {
            Section {
                Text(L("hotkeys.click_a_shortcut_and_press"))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button(L("hotkeys.reset_all_to_default")) { recorder.stop(); keys.resetAll() }
                        .disabled(keys.custom.isEmpty)
                }
            }
            ForEach(groups, id: \.self) { group in
                Section(group) {
                    ForEach(HotKeyID.allCases.filter { $0.group == group }) { id in row(id) }
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { recorder.stop() }
    }

    @ViewBuilder
    private func row(_ id: HotKeyID) -> some View {
        let conflicts = keys.conflicts(id)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(id.title)
                if !conflicts.isEmpty {
                    Text(L("hotkeys.same_shortcut") + conflicts.map(\.title).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Button {
                recorder.recording == id ? recorder.stop() : recorder.start(id)
            } label: {
                Text(recorder.recording == id ? L("hotkeys.press_a_shortcut") : keys.display(id))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .frame(minWidth: 120)
            }
            .buttonStyle(.bordered)
            .tint(recorder.recording == id ? .accentColor : nil)
            Button {
                keys.reset(id)
            } label: { Image(systemName: "arrow.uturn.backward") }
            .buttonStyle(.borderless)
            .help(L("hotkeys.reset_to_default") + (id.defaultKey?.display ?? "—"))
            .accessibilityLabel(L("hotkeys.reset_to_default") + (id.defaultKey?.display ?? "—"))
            .opacity(keys.isCustom(id) ? 1 : 0)
            .disabled(!keys.isCustom(id))
        }
    }
}
