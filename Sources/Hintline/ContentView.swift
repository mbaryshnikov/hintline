import SwiftUI
import HintCardsCore
import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
struct ContentView: View {
    @EnvironmentObject private var model: ReaderModel

    @AppStorage(Defaults.sourceLang) private var sourceLang = "de"
    @AppStorage(Defaults.targetLang) private var targetLang = "ru"
    @AppStorage(Defaults.backend) private var backend = BackendKind.ollama.rawValue
    @AppStorage(Defaults.ollamaModel) private var ollamaModel = Defaults.defaultOllamaModel
    @AppStorage(Defaults.openAIModel) private var openAIModel = Defaults.defaultOpenAIModel
    @AppStorage(Defaults.chunkSize) private var chunkSize = 550
    @AppStorage("showLibrary") private var showLibrary = true
    @ObservedObject private var keyStatus = KeyStatus.shared

    var body: some View {
        Group {
            if let doc = model.document {
                // Pane widths are remembered separately for "with library" and "without library".
                PersistentSplitView(
                    saveKey: showLibrary ? "paneWidths.3" : "paneWidths.2",
                    panes: (showLibrary ? [AnyView(LibraryView().environmentObject(model))] : [])
                        + [AnyView(pdfPane(doc)), AnyView(TranslationPane().environmentObject(model))],
                    minWidths: showLibrary ? [200, 300, 300] : [300, 300],
                    defaultWidths: showLibrary ? [250, 620] : [700])
                .id(showLibrary)
            } else {
                HSplitView {
                    LibraryView()
                    emptyState
                }
            }
        }
        .overlay(alignment: .bottom) { ToastView() }
        .background(WindowFrameSaver(name: "HintlineMainWindow"))
        .navigationTitle(model.document == nil ? "Hintline" : model.bookTitle)
        .navigationSubtitle(subtitle)
        .toolbar(id: "hintline.main") { toolbar }
        .fileImporter(isPresented: $model.showImporter, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result { model.open(url) }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension.lowercased() == "pdf" else { return }
                Task { @MainActor in model.open(url) }
            }
            return true
        }
        .alert(L("main.error"), isPresented: Binding(get: { model.openError != nil },
                                               set: { if !$0 { model.openError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.openError ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .hintShowImporter)) { _ in
            model.showImporter = true
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.openPDF)) { note in
            if let url = note.object as? URL { AppDelegate.pendingURL = nil; model.open(url) }
        }
        .onAppear {
            Appearance.apply()
            VocabularyStore.shared.startPendingLoop()
            Backup.runDaily()
            if let url = AppDelegate.pendingURL { AppDelegate.pendingURL = nil; model.open(url) }
        }
        .onChange(of: sourceLang) { model.settingsChanged() }
        .onChange(of: targetLang) { model.settingsChanged() }
        .onChange(of: backend) { model.modelChanged() }
        .onChange(of: ollamaModel) { model.modelChanged() }
        .onChange(of: openAIModel) { model.modelChanged() }
        .onChange(of: chunkSize) { model.settingsChanged() }
    }

    /// "стр. 9 из 634 · DE → RU" under the window title.
    private var subtitle: String {
        guard model.document != nil else { return "" }
        let src = Languages.byCode(sourceLang)
        let tgt = Languages.byCode(targetLang)
        let srcLabel = src.code == "auto" ? L("main.auto") : src.code.uppercased()
        let tgtLabel = tgt.level.map { (src.code == "auto" ? "" : src.code.uppercased() + " ") + $0 } ?? tgt.code.uppercased()
        // the number printed in the book when the PDF has one ("стр. 1 (PDF 9 из 634)"), else the PDF index
        let index = model.currentPage + 1
        let printed = model.document?.page(at: model.currentPage)?.label?.trimmingCharacters(in: .whitespaces) ?? ""
        let page = (!printed.isEmpty && printed != String(index))
            ? L("main.page_printed", printed, index, model.pageCount)
            : L("main.page_plain", index, model.pageCount)
        var parts = [page, "\(srcLabel) → \(tgtLabel)"]
        if model.readingMode == .blocks, !model.blocks.isEmpty {
            parts.insert(L("main.paragraph_short", model.currentBlock + 1, model.blocks.count), at: 0)
        }
        return parts.joined(separator: " · ")
    }

    private func pdfPane(_ doc: PDFDocument) -> some View {
        PDFKitView(document: doc, initialPage: model.currentPage,
                   onPageChange: { index in
                       Task { @MainActor in model.pageChanged(to: index) }
                   },
                   onAddSelection: { text in
                       Task { @MainActor in model.addSelectionToVocabulary(text) }
                   },
                   onTranslateSelection: { text, rect in
                       Task { @MainActor in SystemTranslation.shared.show(text, owner: "pdf", anchor: rect) }
                   },
                   highlight: model.readingMode == .blocks && model.currentBlock < model.blocks.count
                       ? model.blocks[model.currentBlock].parts : [],
                   scrollRequest: model.blockScrollRequest,
                   onTextClick: { page, char in
                       Task { @MainActor in model.clickedText(page: page, char: char) }
                   },
                   onScrollSettled: { page, char in
                       Task { @MainActor in model.scrolledTo(page: page, char: char) }
                   })
        .systemTranslationPopover(owner: "pdf")
    }

    @ToolbarContentBuilder
    /// Customizable (right click on the toolbar → "Customize Toolbar…"); the default set as before.
    private var toolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "library", placement: .navigation) {
            Button { LibraryLayout.toggle() } label: {
                Label(L("common.library"), systemImage: "sidebar.left")
            }
            .help(L("main.show_or_hide_the_book"))
        }
        ToolbarItem(id: "open", placement: .navigation) {
            Button { model.showImporter = true } label: {
                Label(L("common.open"), systemImage: "doc.badge.plus")
            }
            .help(HotKeys.shared.withCurrentKeys(L("main.open_pdf_o")))
        }
        ToolbarItem(id: "languages", placement: .primaryAction) {
            HStack(spacing: 4) {
                Picker(L("main.from"), selection: $sourceLang) {
                    ForEach(Languages.sourceChoices) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .frame(width: 130)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Picker(L("main.to"), selection: $targetLang) {
                    ForEach(Languages.all) { Text($0.name).tag($0.code) }
                    Divider()
                    ForEach(Languages.simplified) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .frame(width: 190)
            }
            .help(L("main.book_language_hint_language_remembered"))
        }
        ToolbarItem(id: "model", placement: .primaryAction) {
            ModelIndicator()
        }
        // Pause / resume is a global state: it lives in the toolbar, visible at any pane width
        ToolbarItem(id: "pause", placement: .primaryAction) {
            Button { model.setTranslationStopped(!model.translationStopped) } label: {
                Label(model.translationStopped ? L("common.resume_translation") : L("common.stop_translation"),
                      systemImage: model.translationStopped ? "play.circle" : "pause.circle")
            }
            .help(model.translationStopped ? L("common.resume_translation") : HotKeys.shared.withCurrentKeys(L("pane.stop_translation_send_nothing_to")))
            .disabled(model.document == nil)
        }
        ToolbarItem(id: "retranslate", placement: .primaryAction) {
            Button { model.retranslateCurrentPage() } label: {
                Label(L("main.translate_again"), systemImage: "arrow.clockwise")
            }
            .help(HotKeys.shared.withCurrentKeys(L("main.translate_the_page_again_without")))
            .disabled(model.document == nil)
        }
        // a toolbar builder takes at most 10 items: the windows and help go in one group
        Group {
            ToolbarItem(id: "words", placement: .primaryAction) { OpenVocabularyButton() }
            ToolbarItem(id: "cards", placement: .primaryAction) { OpenCardsButton() }
            ToolbarItem(id: "log", placement: .primaryAction, showsByDefault: false) { OpenLogButton() }
            ToolbarItem(id: "help", placement: .primaryAction) { HelpMenuButton() }
            ToolbarItem(id: "settings", placement: .primaryAction) { SettingsLink14() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "book.pages")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            if keyStatus.needsKey {
                // First launch: two steps, the key first, so the first page is not a wall of errors.
                Text(L("main.welcome")).font(.title2)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "1.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("main.step_key")).font(.headline)
                            Text(L("main.step_key_hint")).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Link(L("settings.get_google_key"), destination: GoogleKey.getKeyURL)
                                OpenSettingsPageButton(title: L("pane.enter_key"), page: .model)
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "2.circle.fill").font(.title2).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("main.step_open")).font(.headline)
                            Text(HotKeys.shared.withCurrentKeys(L("main.o_or_drag_a_file"))).font(.callout).foregroundStyle(.secondary)
                            Button(L("common.open_pdf")) { model.showImporter = true }
                                .hotKey(.openPDF)
                        }
                    }
                }
                .frame(maxWidth: 420)
            } else {
                Text(L("main.open_a_pdf_book"))
                    .font(.title2)
                Text(HotKeys.shared.withCurrentKeys(L("main.o_or_drag_a_file")))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button(L("common.open_pdf")) { model.showImporter = true }
                    .hotKey(.openPDF)
                    .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Opens the Settings window. macOS 14+ ignores the old "showSettingsWindow:" action,
/// so there the official SettingsLink is used.
@MainActor
struct SettingsLink14: View {
    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink {
                Label(L("common.settings"), systemImage: "gearshape")
            }
            .help(L("main.model_settings"))
        } else {
            Button {
                NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
            } label: {
                Label(L("common.settings"), systemImage: "gearshape")
            }
            .help(L("main.model_settings"))
        }
    }
}

/// Opens Settings on the given page (e.g. "Модель перевода" from the "no key" banner).
@MainActor
struct OpenSettingsPageButton: View {
    let title: String
    let page: SettingsPage
    @Environment(\.openSettings) var openSettings   // not private: callers use the memberwise init

    var body: some View {
        Button(title) {
            UserDefaults.standard.set(page.rawValue, forKey: "settings.page")
            NotificationCenter.default.post(name: .hintOpenSettingsPage, object: page.rawValue)
            openSettings()
        }
    }
}

/// "Добавлено: …" message at the bottom of the window.
@MainActor
struct ToastView: View {
    @ObservedObject private var store = VocabularyStore.shared

    var body: some View {
        if let text = store.toast {
            HStack(spacing: 8) {
                if store.toastBusy {
                    ProgressView().controlSize(.small)
                } else if let icon = store.toastIcon {
                    Image(systemName: icon)
                        .foregroundStyle(icon.hasPrefix("checkmark") ? Color.green
                                         : icon.hasPrefix("exclamation") ? Color.orange : Color.secondary)
                }
                Text(text).lineLimit(3)
                if !store.toastUndo.isEmpty {
                    Button(L("main.undo")) { store.undoLastAdd() }
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: 560)
            .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial))
                .shadow(radius: 4)
                .onHover { store.toastHovered($0) }
                .padding(.bottom, 16)
                .transition(.opacity)
        }
    }
}


/// Showing or hiding the library moves its width to the book (or takes it from the book);
/// the translation keeps its width.
@MainActor
enum LibraryLayout {
    static func toggle() {
        let d = UserDefaults.standard
        let shown = d.object(forKey: "showLibrary") as? Bool ?? true
        let three = (d.array(forKey: "paneWidths.3") as? [Double]) ?? [250, 620]
        let library = three.count == 2 ? three[0] : 250
        if shown {
            // hide: the book gets the library's place
            let pdf = (three.count == 2 ? three[1] : 620) + library + 1
            d.set([pdf], forKey: "paneWidths.2")
        } else {
            // show: the library takes its place from the book
            let two = (d.array(forKey: "paneWidths.2") as? [Double]) ?? [700]
            let pdf = max(300, (two.first ?? 700) - library - 1)
            d.set([library, pdf], forKey: "paneWidths.3")
        }
        d.set(!shown, forKey: "showLibrary")
    }
}
