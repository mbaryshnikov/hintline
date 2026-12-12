import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// State of the cards screen (kept in an object: no SwiftUI macros needed).
@MainActor
public final class CardsScreenModel: ObservableObject {
    @Published var tab = 0                    // 0 study · 1 cards
    @Published var search = ""
    @Published var showSettings = false
    @Published var showLegal = false
    @Published var showFolderPicker = false
    @Published var session: ReviewSession?
    @Published var expanded: String?          // card id opened in the list
    @Published var editing: Card?             // card open in the editor
    @Published var creating = false           // editor for a new card
    @Published var confirmDelete: Set<String>? // cards waiting for "Delete?" confirmation
    public init() {}
}

/// Whole cards UI: language picker, study and card list. Used by Hintline (Mac window) and the iPhone app.
public struct CardsRootView: View {
    @ObservedObject var store: CardStore
    @StateObject private var model = CardsScreenModel()
    /// Read by HintVoice (SupertonicVoice) on iPhone/iPad.
    @AppStorage("cards.supertonic.enabled") private var supertonicOn = true
    @AppStorage("cards.supertonic.voice") private var supertonicVoice = "F1"
    let allowsFolderChoice: Bool
    /// Extra rows for the sound section on iPhone/iPad, set by the app (HintVoice: download the device voice).
    @MainActor public static var voiceSettings: AnyView?
    /// A warning shown above the cards, set by the app (iPhone: the free signing ends soon).
    @MainActor public static var notice: String?

    public init(store: CardStore, allowsFolderChoice: Bool = false) {
        self.store = store
        self.allowsFolderChoice = allowsFolderChoice
    }

    public var body: some View {
        Group {
            if store.folder == nil {
                folderChooser
            } else if store.languages.isEmpty {
                emptyView
            } else {
                content
            }
        }
        .fileImporter(isPresented: $model.showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.chooseFolder(url) }
        }
        .sheet(isPresented: $model.showSettings) { settings }
        .sheet(item: Binding(get: { editsInSplit ? nil : model.editing }, set: { model.editing = $0 })) { card in
            CardEditorView(store: store, card: card, language: store.language) { model.editing = nil }
        }
        .sheet(isPresented: $model.creating) {
            CardEditorView(store: store, card: nil, language: store.language) { model.creating = false }
        }
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad (regular width), tab "Cards": the editor opens on the right of the list, not as a sheet.
    private var editsInSplit: Bool { sizeClass == .regular && model.tab == 1 }
    #else
    private var editsInSplit: Bool { false }
    #endif

    @ViewBuilder
    private var content: some View {
        #if os(iOS)
        phoneContent
        #else
        desktopContent
        #endif
    }

    /// "Removed · Undo" strip and the store's status line (both layouts).
    @ViewBuilder
    private var statusStrip: some View {
        if let notice = CardsRootView.notice {
            Label(notice, systemImage: "clock.badge.exclamationmark")
                .font(.callout).foregroundStyle(.orange)
                .padding(.horizontal, 16).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1))
        }
        if !store.status.isEmpty {
            Text(store.status).font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
        }
        if store.canUndoRemove {
            HStack {
                Image(systemName: "trash").foregroundStyle(.secondary)
                Text(L("cards.removed")).font(.callout)
                Spacer()
                Button(L("common.undo")) { store.undoRemove() }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12))
        }
    }

    #if os(iOS)
    /// iPhone/iPad: tabs at the bottom (thumb reach), the language as a menu in the title bar.
    private var phoneContent: some View {
        TabView(selection: $model.tab) {
            NavigationStack {
                VStack(spacing: 0) { statusStrip; study }
                    .navigationTitle(L("cards.learn"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { languageMenu }
                        ToolbarItem(placement: .topBarTrailing) { SyncBadge(state: store.sync) { store.reload() }.touchTarget() }
                    }
            }
            .tabItem { Label(L("cards.learn"), systemImage: "graduationcap") }
            .tag(0)
            Group {
                if sizeClass == .regular {
                    // iPad: list on the left, the chosen card's editor on the right
                    NavigationSplitView {
                        cardsList
                    } detail: {
                        if let card = model.editing {
                            CardEditorView(store: store, card: card, language: store.language) { model.editing = nil }
                                .id(card.id)
                        } else {
                            ContentUnavailableView(L("cards.split_choose"), systemImage: "rectangle.stack",
                                                   description: Text(L("cards.split_choose_hint")))
                        }
                    }
                } else {
                    NavigationStack { cardsList }
                }
            }
            .tabItem { Label(L("common.cards"), systemImage: "rectangle.stack") }
            .tag(1)
            NavigationStack {
                settingsForm
                    .navigationTitle(L("cards.card_settings"))
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label(L("common.settings"), systemImage: "gearshape") }
            .tag(2)
        }
        .tint(CardStyle.accent)
        .onChange(of: store.language) { model.session = nil }
        .onChange(of: store.revision) { model.session?.refreshCards() }
    }

    private var cardsList: some View {
        VStack(spacing: 0) { statusStrip; CardListView(store: store, model: model) }
            .navigationTitle(L("common.cards"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { languageMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.creating = true } label: { Image(systemName: "plus").touchTarget() }
                        .accessibilityLabel(L("editor.new_card"))
                }
            }
    }

    /// The deck's language; a menu when there are several.
    @ViewBuilder
    private var languageMenu: some View {
        if store.languages.count > 1 {
            Menu {
                Picker(L("cards.language"), selection: $store.language) {
                    ForEach(store.languages, id: \.self) { Text(CardStyle.languageName($0)).tag($0) }
                }
            } label: {
                Label(CardStyle.languageName(store.language), systemImage: "globe")
                    .labelStyle(.titleAndIcon)
            }
            .accessibilityLabel(L("cards.language") + ": " + CardStyle.languageName(store.language))
        } else {
            Text(CardStyle.languageName(store.language)).font(.headline)
        }
    }

    /// Settings as a scrolling form (large text, small phones): nothing falls off the screen.
    private var settingsForm: some View {
        Form {
            Section(L("cards.section_review")) {
                Stepper(L("common.new_cards_per_day", store.newPerDay), value: $store.newPerDay, in: 0...100, step: 5)
                Picker(L("common.mode"), selection: $store.retention) {
                    Text(L("common.light")).tag(0.85)
                    Text(L("common.medium")).tag(0.9)
                    Text(L("common.intensive")).tag(0.93)
                }
                Text(L("cards.the_mode_sets_how_reliably"))
                    .font(.caption).foregroundStyle(.secondary)
                Picker(L("common.card_side"), selection: $store.direction) {
                    Text(L("common.meaning_word_recall")).tag("recall")
                    Text(L("common.word_meaning_recognise")).tag("recognize")
                }
                Text(L("settings.these_settings_are_shared_by")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("cards.section_sound")) {
                Toggle(L("common.play_the_word_right_away"), isOn: $store.autoplay)
                if CardAudio.neuralVoice != nil {
                    Toggle(L("cards.supertonic_on_device"), isOn: $supertonicOn)
                    if supertonicOn {
                        Picker(L("cards.supertonic_voice"), selection: $supertonicVoice) {
                            ForEach(["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"], id: \.self) { v in
                                Text(v + " — " + (v.hasPrefix("F") ? L("cards.voice_female") : L("cards.voice_male"))).tag(v)
                            }
                        }
                    }
                    if let extra = CardsRootView.voiceSettings { extra }
                    Text(L("cards.supertonic_note")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("cards.section_folder")) {
                if let folder = store.folder {
                    Text(folder.lastPathComponent).font(.callout)
                }
                Button(L("cards.choose_another_folder")) { model.showFolderPicker = true }
            }
            Section {
                NavigationLink(L("legal.title")) {
                    LegalView().navigationTitle(L("legal.title"))
                }
            }
        }
    }
    #endif

    private var desktopContent: some View {
        VStack(spacing: 0) {
            HStack {
                if store.languages.count > 1 {
                    Picker(L("cards.language"), selection: $store.language) {
                        ForEach(store.languages, id: \.self) { Text(CardStyle.languageName($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                } else {
                    Text(CardStyle.languageName(store.language)).font(.headline)
                }
                Spacer()
                Picker("", selection: $model.tab) {
                    Text(L("cards.learn")).tag(0)
                    Text(L("common.cards")).tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
                Button { model.creating = true } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help(L("editor.new_card"))
                    .accessibilityLabel(L("editor.new_card"))
                Button { store.reload(); model.session = nil } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help(L("cards.reload_from_icloud"))
                    .accessibilityLabel(L("cards.reload_from_icloud"))
                SyncBadge(state: store.sync) { store.reload() }
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("cards.card_settings"))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            if !store.status.isEmpty {
                Text(store.status).font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
            }
            if store.canUndoRemove {
                HStack {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text(L("cards.removed")).font(.callout)
                    Spacer()
                    Button(L("common.undo")) { store.undoRemove() }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(Color.secondary.opacity(0.12))
            }
            Divider()
            if model.tab == 0 { study } else { CardListView(store: store, model: model) }
        }
        .onChange(of: store.language) { model.session = nil }
        .onChange(of: store.revision) {
            // a card was edited (here, on another device or in Hintline): show its new text
            model.session?.refreshCards()
        }
    }

    @ViewBuilder
    private var study: some View {
        if let session = model.session, session.lang == store.language {
            ReviewView(session: session, store: store, onEdit: { model.editing = $0 }, onClose: { model.session = nil })
        } else {
            overview
        }
    }

    private var overview: some View {
        let c = store.counts(store.language)
        let queue = store.queue(for: store.language)
        let s = store.today(store.language)
        return VStack(spacing: 16) {
            Spacer()
            Text("\(queue.count)").font(.system(size: 64, weight: .heavy))
            Text(L("cards.cards_due_for_review")).foregroundStyle(.secondary)
            Text(L("cards.total_new_today_recalled_forgotten", c.total, c.new, s.remembered, s.forgotten))
                .font(.caption).foregroundStyle(.secondary)
            Button {
                model.session = ReviewSession(store: store, lang: store.language)
            } label: {
                Label(L("cards.start"), systemImage: "graduationcap.fill")
                    .font(.headline).frame(maxWidth: 320).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(CardStyle.accent)
            .keyboardShortcut(.defaultAction)
            .disabled(queue.isEmpty)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private var folderChooser: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "icloud").font(.system(size: 48)).foregroundStyle(CardStyle.accent)
            Text(L("cards.where_are_the_cards")).font(.title2.weight(.semibold))
            Text(L("cards.choose_the_app_folder"))
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button(L("cards.choose_folder")) { model.showFolderPicker = true }
                .buttonStyle(.borderedProminent).tint(CardStyle.accent)
            Spacer()
        }
        .padding(24)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "rectangle.stack").font(.system(size: 44)).foregroundStyle(.secondary)
            Text(L("cards.no_cards_yet")).font(.title3.weight(.semibold))
            if allowsFolderChoice && store.folderLooksWrong {
                Text(L("cards.wrong_folder", store.folder?.lastPathComponent ?? ""))
                    .multilineTextAlignment(.center).foregroundStyle(.orange)
            } else {
                Text(allowsFolderChoice ? L("cards.empty_on_phone") : L("cards.add_words_in_hintline"))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            if !store.status.isEmpty { Text(store.status).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(L("cards.refresh")) { store.reload() }
                if store.folder != nil { Button(L("editor.new_card")) { model.creating = true } }
                if allowsFolderChoice { Button(L("cards.another_folder")) { model.showFolderPicker = true } }
            }
            Spacer()
        }
        .padding(24)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("cards.card_settings")).font(.title3.weight(.semibold))
            Stepper(L("common.new_cards_per_day", store.newPerDay), value: $store.newPerDay, in: 0...100, step: 5)
            Picker(L("common.mode"), selection: $store.retention) {
                Text(L("common.light")).tag(0.85)
                Text(L("common.medium")).tag(0.9)
                Text(L("common.intensive")).tag(0.93)
            }
            .pickerStyle(.segmented)
            Text(L("cards.the_mode_sets_how_reliably"))
                .font(.caption).foregroundStyle(.secondary)
            Picker(L("common.card_side"), selection: $store.direction) {
                Text(L("common.meaning_word_recall")).tag("recall")
                Text(L("common.word_meaning_recognise")).tag("recognize")
            }
            Toggle(L("common.play_the_word_right_away"), isOn: $store.autoplay)
            if CardAudio.neuralVoice != nil {
                // iPhone/iPad: Supertonic reads cards that have no recording from the Mac yet
                Toggle(L("cards.supertonic_on_device"), isOn: $supertonicOn)
                if supertonicOn {
                    HStack {
                        Picker(L("cards.supertonic_voice"), selection: $supertonicVoice) {
                            ForEach(["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"], id: \.self) { v in
                                Text(v + " — " + (v.hasPrefix("F") ? L("cards.voice_female") : L("cards.voice_male"))).tag(v)
                            }
                        }
                        // hear the chosen voice: a word of the current deck, read on the device
                        Button {
                            let word = store.decks[store.language]?.cards.first?.headword ?? L("cards.voice_sample")
                            CardAudio.shared.play(file: nil, fallbackText: word, lang: store.language)
                        } label: { Image(systemName: "play.circle").touchTarget() }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("cards.voice_listen"))
                    }
                }
                Text(L("cards.supertonic_note")).font(.caption).foregroundStyle(.secondary)
            }
            if let folder = store.folder {
                #if os(macOS)
                // no full path with the user's name: a button instead; these settings are shared with the iPhone
                HStack {
                    Label("iCloud Drive › " + folder.lastPathComponent, systemImage: "icloud")
                        .font(.caption).foregroundStyle(.secondary)
                        .help(folder.path)
                    Spacer()
                    Button(L("common.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
                Text(L("cards.shared_with_iphone")).font(.caption).foregroundStyle(.secondary)
                #else
                Text(L("cards.folder") + folder.lastPathComponent).font(.caption).foregroundStyle(.secondary)
                #endif
            }
            if allowsFolderChoice { Button(L("cards.choose_another_folder")) { model.showSettings = false; model.showFolderPicker = true } }
            if allowsFolderChoice {
                // iPhone/iPad: the Mac shows the same texts in Settings → About
                Button(L("legal.title")) { model.showLegal = true }
                    .sheet(isPresented: $model.showLegal) {
                        NavigationStack {
                            LegalView()
                                .navigationTitle(L("legal.title"))
                                .toolbar { Button(L("common.done")) { model.showLegal = false } }
                        }
                    }
            }
            HStack { Spacer(); Button(L("common.done")) { model.showSettings = false }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(minWidth: 340)
    }
}

/// Searchable list of cards in the current language.
struct CardListView: View {
    @ObservedObject var store: CardStore
    @ObservedObject var model: CardsScreenModel

    var body: some View {
        let all = store.decks[store.language]?.cards ?? []
        let q = model.search.trimmingCharacters(in: .whitespaces).lowercased()
        let cards = (q.isEmpty ? all : all.filter {
            $0.term.lowercased().contains(q) || $0.meaning.lowercased().contains(q)
        }).sorted { $0.created > $1.created }
        return VStack(spacing: 0) {
            #if os(macOS)
            TextField(L("common.search"), text: $model.search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16).padding(.vertical, 8)
            #endif
            List {
                ForEach(cards) { card in row(card) }
                    .onDelete { offsets in
                        model.confirmDelete = Set(offsets.map { cards[$0].id })
                    }
            }
            .refreshable { store.reload() }   // pull down: read iCloud again (instead of a reload button)
            .overlay {
                if cards.isEmpty && !q.isEmpty { ContentUnavailableView.search(text: model.search) }
            }
        }
        #if os(iOS)
        .searchable(text: $model.search, prompt: L("common.search"))
        #endif
        .confirmationDialog(L("cards.confirm_delete_title"),
                            isPresented: Binding(get: { model.confirmDelete != nil }, set: { if !$0 { model.confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button(L("cards.delete_card"), role: .destructive) {
                if let ids = model.confirmDelete { store.remove(ids: ids) }
                model.confirmDelete = nil
            }
            Button(L("common.cancel"), role: .cancel) { model.confirmDelete = nil }
        } message: {
            Text(L("cards.confirm_delete_message"))
        }
    }

    @ViewBuilder
    private func row(_ card: Card) -> some View {
        let open = model.expanded == card.id
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let a = card.article, !a.isEmpty {
                    Text(a).foregroundStyle(CardStyle.articleColor(a)).fontWeight(.semibold)
                }
                Text(card.term).fontWeight(.semibold)
                if card.priority == 3 { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.orange) }
                if card.image != nil { Image(systemName: "photo").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                Button {
                    CardAudio.shared.play(file: store.url(forRelative: card.audio), fallbackText: card.headword, lang: card.lang)
                } label: { Image(systemName: "speaker.wave.2").touchTarget() }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("cards.listen_to", card.term))
                Button { model.editing = card } label: { Image(systemName: "pencil").touchTarget() }
                    .buttonStyle(.borderless)
                    .help(L("editor.edit_card"))
                    .accessibilityLabel(L("editor.edit_card"))
            }
            Text(card.meaning).foregroundStyle(.secondary).lineLimit(open ? nil : 1)
            if open {
                CardPicture(url: store.url(forRelative: card.image), maxHeight: 120)
                if let p = card.plural, !p.isEmpty { Text(L("cards.pl") + p).font(.caption) }
                if let f = card.forms, !f.isEmpty { Text(f).font(.caption) }
                if let ex = card.shortExample { Text(ex).font(.caption.italic()) }
                if let e = card.explanation, !e.isEmpty, e != card.meaning { Text(e).font(.caption) }
                let p = store.progress(card)
                Text(p.state == .new ? L("cards.new") : L("cards.next_review") + p.due.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.expanded = open ? nil : card.id }
        .contextMenu {
            Button(L("editor.edit_card")) { model.editing = card }
            Button(L("cards.delete_card"), role: .destructive) { model.confirmDelete = [card.id] }
        }
    }
}

// MARK: Folder chosen on iPhone/iPad (security-scoped bookmark)

extension CardStore {
    static let bookmarkKey = "cards.folderBookmark"

    /// Folder chosen earlier with the file picker (iPhone/iPad), or nil.
    public static func restoredFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        if let sub = UserDefaults.standard.string(forKey: subfolderKey) {
            return url.appendingPathComponent(sub, isDirectory: true)
        }
        return url
    }

    static let subfolderKey = "cards.folderSubpath"
    /// Name of the folder Hintline creates in iCloud Drive.
    public static let folderName = "Hintline"

    public func chooseFolder(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        if let data = try? url.bookmarkData() { UserDefaults.standard.set(data, forKey: Self.bookmarkKey) }
        // iCloud Drive itself (or any folder that holds "Hintline") was chosen: use the folder inside
        let inner = url.appendingPathComponent(Self.folderName, isDirectory: true)
        var isDir: ObjCBool = false
        if url.lastPathComponent != Self.folderName,
           FileManager.default.fileExists(atPath: inner.path, isDirectory: &isDir), isDir.boolValue {
            UserDefaults.standard.set(Self.folderName, forKey: Self.subfolderKey)
            setFolder(inner)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.subfolderKey)
            setFolder(url)
        }
    }

    /// The chosen folder is not "Hintline" and holds no cards: probably the wrong one.
    public var folderLooksWrong: Bool {
        guard let f = folder else { return false }
        return f.lastPathComponent != Self.folderName && languages.isEmpty
    }
}


/// Small iCloud icon: synced / syncing / waiting for a download / error. Click — check again.
struct SyncBadge: View {
    let state: SyncState
    let action: () -> Void
    #if os(iOS)
    /// iPhone has no tooltips: a tap explains the state and offers to check again.
    private final class Shown: ObservableObject { @Published var alert = false }
    @StateObject private var shown = Shown()
    #endif

    var body: some View {
        #if os(iOS)
        Button { shown.alert = true } label: {
            Image(systemName: state.symbol).foregroundStyle(color)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(state.text)
        .alert(state.text, isPresented: $shown.alert) {
            Button(L("cards.check_icloud_again")) { action() }
            Button(L("common.done"), role: .cancel) {}
        }
        #else
        Button(action: action) {
            Image(systemName: state.symbol)
                .foregroundStyle(color)
        }
        .buttonStyle(.borderless)
        .help(state.text)
        .accessibilityLabel(state.text)
        #endif
    }

    private var color: Color {
        switch state {
        case .synced, .local: return .secondary
        case .syncing: return .blue
        case .waiting: return .orange
        case .failed: return .red
        }
    }
}

