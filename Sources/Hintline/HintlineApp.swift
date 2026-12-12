import SwiftUI
import HintCardsCore
import AppKit

@main
@MainActor
struct HintlineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = ReaderModel()
    // View menu switches show a ✓ (Toggle instead of Button)
    @AppStorage(Defaults.showOriginal) private var showOriginal = true
    @AppStorage(Defaults.originalFirst) private var originalFirst = true
    @AppStorage(Defaults.showNotes) private var showNotes = true
    @AppStorage(Defaults.selfCheck) private var selfCheck = false

    init() {
        Defaults.register()
        AppLanguage.syncSystemMenus()
    }

    var body: some Scene {
        Window("Hintline", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("common.open_pdf")) { model.showImporter = true }
                    .hotKey(.openPDF)
            }
            CommandMenu(L("common.translation")) {
                Button(model.translationStopped ? L("common.resume_translation") : L("common.stop_translation")) {
                    model.setTranslationStopped(!model.translationStopped)
                }
                .hotKey(.stopTranslation)
                Button(L("common.try_now")) { model.resumeNow() }
                    .disabled(model.pausedUntil == nil)
                Button(L("common.translate_page_again")) { model.retranslateCurrentPage() }
                    .hotKey(.retranslate)
                    .disabled(model.document == nil)
                Divider()
                Button(L("common.add_selection_to_word_list")) { SelectedText.addToVocabulary(model) }
                    .hotKey(.addSelection)
                Button(L("common.paragraph_explanations_word_list")) { model.addCurrentNotesToVocabulary() }
                    .hotKey(.addParagraphNotes)
                    .disabled(model.document == nil)
                Button(L("common.translate_selection_apple_translate")) { SelectedText.translate() }
                .hotKey(.appleTranslate)
            }
            // windows live in the Window menu (HIG), not in "Translation"
            CommandGroup(before: .windowList) {
                OpenVocabularyButton()
                OpenCardsButton()
                OpenLogButton()
                Divider()
            }
            CommandGroup(replacing: .appInfo) {
                Button(L("about.menu")) { GettingStarted.showAbout() }
            }
            CommandGroup(before: .toolbar) {
                Button(L("common.show_hide_library")) { LibraryLayout.toggle() }
                    .hotKey(.library)
                Divider()
                Button(L("common.larger_translation_font")) { ReadingOptions.changeFont(by: 1) }
                    .hotKey(.fontBigger)
                Button(L("common.smaller_translation_font")) { ReadingOptions.changeFont(by: -1) }
                    .hotKey(.fontSmaller)
                Button(L("common.default_font_size")) { UserDefaults.standard.set(Defaults.defaultFontSize, forKey: Defaults.fontSize) }
                    .hotKey(.fontReset)
                Toggle(L("common.show_original_paragraph"), isOn: $showOriginal)
                    .hotKey(.showOriginal)
                Toggle(L("common.order_original_first_as_in"), isOn: $originalFirst)
                Toggle(L("common.grammar_notes"), isOn: $showNotes)
                    .hotKey(.showNotes)
                Toggle(L("selfcheck.menu"), isOn: $selfCheck)
                    .hotKey(.selfCheck)
                Divider()
                Picker(selection: Binding(get: { model.readingMode }, set: { model.setReadingMode($0) })) {
                    Text(L("menu.read_by_paragraph")).tag(ReadingMode.blocks)
                    Text(L("common.read_by_page")).tag(ReadingMode.pages)
                } label: { EmptyView() }
                .pickerStyle(.inline)
                // ⌥↓/⌥↑ also mean "to the end/start of the paragraph" in text fields: there they keep that meaning
                Button(L("common.next_paragraph")) {
                    if let field = EditableText.focused { field.moveToEndOfParagraph(nil) } else { model.nextBlock() }
                }
                    .hotKey(.nextBlock)
                Button(L("common.previous_paragraph")) {
                    if let field = EditableText.focused { field.moveToBeginningOfParagraph(nil) } else { model.previousBlock() }
                }
                    .hotKey(.previousBlock)
                Button(L("common.read_paragraph_aloud_stop")) { model.toggleSpeech() }
                    .hotKey(.speak)
                Divider()
                Button(L("common.go_to_page")) { model.askGoToPage() }
                    .hotKey(.goToPage)
                    .disabled(model.document == nil)
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button(L("start.menu")) { GettingStarted.show() }
                Button(L("common.keyboard_shortcuts_and_tips")) { ShortcutsWindow.show() }
                    .hotKey(.help)
                Divider()
                Link(L("start.site"), destination: GettingStarted.site)
                Link(L("start.report_bug"), destination: GettingStarted.issues)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when started from Terminal via `swift run`: make it a normal app with a Dock icon.
        NSApp.setActivationPolicy(.regular)
        // the app has no use for window tabs ("Show Next Tab", "Merge All Windows" in the Window menu)
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.activate(ignoringOtherApps: true)
    }

    /// "Open With → Hintline" in Finder, or a PDF dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return }
        AppDelegate.pendingURL = url
        NotificationCenter.default.post(name: AppDelegate.openPDF, object: url)
    }

    static let openPDF = Notification.Name("HintlineOpenPDF")
    static var pendingURL: URL?

    /// Answers in the cards are written a few seconds after the last one: write them before quitting.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { CardsBridge.store.flushSaves() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}


/// The text field or editor the user is typing in, if any (search, word list, card editor…).
@MainActor
enum EditableText {
    static var focused: NSTextView? {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable else { return nil }
        return tv
    }
}
