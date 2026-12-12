import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
#if canImport(ImagePlayground)
import ImagePlayground
#endif
#if canImport(Translation)
import Translation
#endif
import NaturalLanguage

/// Editing state of one card (new or existing). The picture is kept as JPEG until "Save".
@MainActor
final class CardDraft: ObservableObject {
    @Published var card: Card
    @Published var newImage: Data?            // chosen or drawn, not saved yet
    @Published var removeImage = false
    @Published var imagePrompt: String
    @Published var drawing = false
    @Published var status = ""
    @Published var showFileImporter = false
    @Published var showPlayground = false
    /// What Image Playground gets: the prompt in English (it does not understand Russian, for example).
    @Published var playgroundConcept = ""
    @Published var preparingPlayground = false
    @Published var confirmDelete = false
    @Published var confirmReset = false
    @Published var photoItem: PhotosPickerItem? {
        didSet { loadPhoto() }
    }
    let isNew: Bool

    /// The card as it was opened: a swipe down does not throw away changes made since.
    let original: Card
    var hasChanges: Bool { card != original || newImage != nil || removeImage }

    init(card: Card, isNew: Bool) {
        self.card = card
        self.original = card
        self.isNew = isNew
        // the word and the first part of its meaning: a picture needs a short idea, not the grammar
        let meaning = card.meaning.split(whereSeparator: { ".;\n".contains($0) }).first.map(String.init) ?? ""
        let base = card.headword + (meaning.isEmpty ? "" : " (\(meaning.trimmingCharacters(in: .whitespaces)))")
        self.imagePrompt = base.trimmingCharacters(in: .whitespaces)
    }

    /// The prompt without Cyrillic and other non-Latin words (when translation is not possible):
    /// usually the foreign word itself.
    nonisolated static func latinPart(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace || "()[],;:".contains($0) }).filter { w in
            w.unicodeScalars.allSatisfy { $0.isASCII || (0xC0...0x24F).contains($0.value) }   // Latin with ä, ß, é…
        }
        let latin = words.joined(separator: " ")
        return latin.isEmpty ? text : latin
    }

    /// The words in other scripts (Cyrillic, Greek…), e.g. the Russian meaning of the word.
    nonisolated static func nonLatinPart(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || "()[],;:".contains($0) })
            .filter { w in w.unicodeScalars.contains { $0.properties.isAlphabetic && !$0.isASCII && !(0xC0...0x24F).contains($0.value) } }
            .joined(separator: " ")
    }

    func text(_ key: WritableKeyPath<Card, String?>) -> Binding<String> {
        Binding(get: { self.card[keyPath: key] ?? "" },
                set: { self.card[keyPath: key] = $0.isEmpty ? nil : $0 })
    }

    func use(_ data: Data) {
        guard data.count < 60_000_000 else { status = L("editor.image_too_big"); return }
        guard let jpeg = CardImage.jpeg(from: data) else { status = L("editor.image_unreadable"); return }
        newImage = jpeg
        removeImage = false
        status = ""
    }

    private func loadPhoto() {
        guard let item = photoItem else { return }
        Task { @MainActor in
            if let data = try? await item.loadTransferable(type: Data.self) { use(data) }
            else { status = L("editor.image_unreadable") }
        }
    }

    func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) { use(data) } else { status = L("editor.image_unreadable") }
    }

    @Published var lookingUp = false

    /// "Словарная форма": the word as met in the book ("Kassettentüren", "entlockte") becomes the dictionary
    /// form ("die Kassettentür", "entlocken"); the book's form stays in the example.
    func toDictionaryForm() {
        guard let lookup = CardStore.dictionaryForm else { return }
        lookingUp = true
        status = L("editor.looking_up")
        Task { @MainActor in
            do {
                card = try await lookup(card)
                status = L("editor.dictionary_form_done")
            } catch {
                status = L("editor.dictionary_form_failed", error.localizedDescription)
            }
            lookingUp = false
        }
    }

    func draw() {
        guard let generator = CardStore.imageGenerator else { return }
        let prompt = imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        drawing = true
        status = L("editor.drawing")
        Task { @MainActor in
            do {
                use(try await generator(prompt))
                status = ""
            } catch {
                status = L("editor.draw_failed", error.localizedDescription)
            }
            drawing = false
        }
    }
}

/// Full card editor: every field, own cards (not from a book), a picture from a file / Photos / drawn by a model.
struct CardEditorView: View {
    @ObservedObject var store: CardStore
    @StateObject private var draft: CardDraft
    let onClose: () -> Void

    init(store: CardStore, card: Card?, language: String, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        let c = card ?? Card(lang: language.isEmpty ? "de" : language, term: "", meaning: "", kind: "word", priority: 2, book: nil)
        _draft = StateObject(wrappedValue: CardDraft(card: c, isNew: card == nil))
    }

    private static let partsOfSpeech = ["noun", "verb", "adjective", "adverb", "preposition", "conjunction", "phrase", "other"]
    private static let kinds = ["word", "idiom", "grammar", "colloquial", "culture", "humor"]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(L("common.cancel")) { onClose() }
                Spacer()
                Text(draft.isNew ? L("editor.new_card") : L("editor.edit_card")).font(.headline)
                Spacer()
                Button(L("editor.save")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.card.term.trimmingCharacters(in: .whitespaces).isEmpty
                              || draft.card.meaning.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
            Divider()
            Form {
                wordSection
                meaningSection
                exampleSection
                imageSection
                if !draft.isNew { manageSection }
            }
            .formStyle(.grouped)
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 600, minHeight: 560, idealHeight: 720)
        #endif
        .fileImporter(isPresented: $draft.showFileImporter, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { draft.importFile(url) }
        }
        .modifier(PlaygroundSheet(draft: draft))
        .interactiveDismissDisabled(draft.hasChanges)
    }

    private var wordSection: some View {
        Section(L("editor.word")) {
            if draft.isNew {
                Picker(L("cards.language"), selection: $draft.card.lang) {
                    ForEach(languageChoices, id: \.self) { Text(CardStyle.languageName($0)).tag($0) }
                }
            }
            LabeledField(L("editor.term"), text: $draft.card.term, prompt: Text(L("editor.term_prompt")))
            if CardStore.dictionaryForm != nil {
                HStack {
                    Button(L("editor.to_dictionary_form")) { draft.toDictionaryForm() }
                        .buttonStyle(.borderless)
                        .disabled(draft.lookingUp || draft.card.term.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help(L("editor.to_dictionary_form_help"))
                    if draft.lookingUp { ProgressView().controlSize(.small) }
                }
            }
            Picker(L("editor.part_of_speech"), selection: draft.text(\.pos)) {
                Text("—").tag("")
                ForEach(Self.partsOfSpeech, id: \.self) { Text(L("editor.pos_" + $0)).tag($0) }
            }
            if draft.card.lang == "de" && shows(\.article, for: ["noun"]) {
                FieldLabel(L("editor.article")) {
                    Picker(L("editor.article"), selection: draft.text(\.article)) {
                        Text("—").tag("")
                        Text("der").tag("der")
                        Text("die").tag("die")
                        Text("das").tag("das")
                    }
                    .pickerStyle(.segmented)
                }
            }
            // only the fields that belong to this part of speech; the grey text is a hint, not a value
            if shows(\.plural, for: ["noun"]) {
                LabeledField(L("editor.plural"), text: draft.text(\.plural), prompt: hint("die Häuser"))
            }
            if shows(\.forms, for: ["verb", "adjective"]) {
                LabeledField(L("editor.forms"), text: draft.text(\.forms),
                          prompt: hint(draft.card.pos == "adjective" ? "gut – besser – am besten" : "gehen – ging – ist gegangen"))
            }
            if shows(\.governs, for: ["verb", "adjective", "preposition", "phrase"]) {
                LabeledField(L("editor.governs"), text: draft.text(\.governs), prompt: hint("warten auf + Akk"))
            }
        }
    }

    private var meaningSection: some View {
        Section(L("editor.meaning_section")) {
            LabeledField(L("editor.meaning"), text: $draft.card.meaning, lines: 1...4)
            LabeledField(L("editor.explanation"), text: draft.text(\.explanation), lines: 2...8)
            Picker(L("editor.kind"), selection: Binding(get: { draft.card.kind ?? "word" }, set: { draft.card.kind = $0 })) {
                ForEach(Self.kinds, id: \.self) { Text(CardStyle.kindTitle($0) ?? $0).tag($0) }
            }
            Picker(L("editor.priority"), selection: Binding(get: { draft.card.priority ?? 2 }, set: { draft.card.priority = $0 })) {
                Text(L("editor.priority_3")).tag(3)
                Text(L("editor.priority_2")).tag(2)
                Text(L("editor.priority_1")).tag(1)
            }
        }
    }

    private var exampleSection: some View {
        Section(L("editor.example_section")) {
            LabeledField(L("editor.example"), text: draft.text(\.example), lines: 1...6)
            LabeledField(L("editor.example_translation"), text: draft.text(\.exampleTranslation), lines: 1...6)
            LabeledField(L("editor.book"), text: draft.text(\.book))
            LabeledField(L("editor.page"), text: Binding(
                get: { draft.card.page.map(String.init) ?? "" },
                set: { draft.card.page = Int($0.filter(\.isNumber)) }))
            Text(L("editor.sound_note")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var imageSection: some View {
        Section(L("editor.image_section")) {
            Group {
                if let data = draft.newImage, let img = CardImage.cgImage(data) {
                    Image(decorative: img, scale: 1).resizable().scaledToFit().frame(maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else if !draft.removeImage, draft.card.image != nil {
                    CardPicture(url: store.url(forRelative: draft.card.image))
                }
            }
            .frame(maxWidth: .infinity)
            // .borderless on each: in an iOS Form a row with several plain buttons fires all of them on one tap
            HStack(spacing: 16) {
                Button(L("editor.image_file")) { draft.showFileImporter = true }
                    .buttonStyle(.borderless)
                PhotosPicker(selection: $draft.photoItem, matching: .images) { Text(L("editor.image_photos")) }
                    .buttonStyle(.borderless)
                Spacer(minLength: 0)
                if draft.newImage != nil || (draft.card.image != nil && !draft.removeImage) {
                    Button(L("editor.image_remove"), role: .destructive) {
                        draft.newImage = nil
                        draft.removeImage = true
                    }
                    .buttonStyle(.borderless)
                }
            }
            LabeledField(L("editor.draw_prompt"), text: $draft.imagePrompt, lines: 1...3)
            PlaygroundButton(draft: draft)
            if CardStore.imageGenerator != nil, UserDefaults.standard.bool(forKey: "cards.geminiImages") {
                HStack {
                    Button(draft.drawing ? L("editor.drawing") : L("editor.draw")) { draft.draw() }
                        .disabled(draft.drawing || draft.imagePrompt.trimmingCharacters(in: .whitespaces).isEmpty)
                    if draft.drawing { ProgressView().controlSize(.small) }
                }
                Text(L("editor.draw_note")).font(.caption).foregroundStyle(.secondary)
            }
            if !draft.status.isEmpty { Text(draft.status).font(.caption).foregroundStyle(.orange) }
        }
    }

    private var manageSection: some View {
        Section(L("editor.manage")) {
            Button(L("editor.reset_progress")) { draft.confirmReset = true }
                .confirmationDialog(L("editor.confirm_reset"), isPresented: $draft.confirmReset, titleVisibility: .visible) {
                    Button(L("editor.reset_progress"), role: .destructive) {
                        store.resetProgress(cardID: draft.card.id)
                        draft.status = L("editor.progress_reset")
                    }
                    Button(L("common.cancel"), role: .cancel) {}
                }
            Button(role: .destructive) { draft.confirmDelete = true } label: {
                Label(L("cards.delete_card"), systemImage: "trash").foregroundStyle(.red)
            }
                .confirmationDialog(L("cards.confirm_delete_title"), isPresented: $draft.confirmDelete, titleVisibility: .visible) {
                    Button(L("cards.delete_card"), role: .destructive) {
                        store.remove(ids: [draft.card.id])
                        onClose()
                    }
                    Button(L("common.cancel"), role: .cancel) {}
                } message: {
                    Text(L("cards.confirm_delete_message"))
                }
        }
    }

    /// A field is shown when it has a value, when no part of speech is chosen yet, or when it fits the chosen one.
    private func shows(_ key: KeyPath<Card, String?>, for kinds: [String]) -> Bool {
        if let v = draft.card[keyPath: key], !v.isEmpty { return true }
        guard let pos = draft.card.pos, !pos.isEmpty else { return true }
        return kinds.contains(pos)
    }

    /// Grey example inside an empty field, marked as an example so it is not taken for the card's own data.
    private func hint(_ example: String) -> Text {
        Text(L("editor.hint_example", example)).italic()
    }

    private var languageChoices: [String] {
        var list = store.languages
        for code in ["de", "en", "es", "fr", "it"] where !list.contains(code) { list.append(code) }
        return list
    }

    private func save() {
        var c = draft.card
        c.term = c.term.trimmingCharacters(in: .whitespacesAndNewlines)
        c.meaning = c.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.pos != "noun" && c.lang == "de" && c.article != nil && c.pos != nil { c.article = nil }
        let oldImage = c.image
        if let jpeg = draft.newImage {
            // write the new picture first; only then remove the old one
            guard let stored = store.storeImage(jpeg, cardID: c.id) else {
                draft.status = L("editor.image_not_saved")
                return
            }
            c.image = stored
            store.deleteFile(oldImage)
        } else if draft.removeImage {
            c.image = nil
            store.deleteFile(oldImage)
        }
        store.saveEdited(c)
        if draft.isNew { store.language = c.lang }
        onClose()
    }
}

// MARK: Apple Image Playground — free, built into the system (Apple Intelligence)

/// "Draw (Image Playground)" button: shown only where the system can create images.
struct PlaygroundButton: View {
    @ObservedObject var draft: CardDraft

    var body: some View {
        #if canImport(ImagePlayground)
        if #available(macOS 15.2, iOS 18.2, *) {
            Available(draft: draft)
        } else {
            Text(L("editor.playground_unavailable")).font(.caption).foregroundStyle(.secondary)
        }
        #else
        Text(L("editor.playground_unavailable")).font(.caption).foregroundStyle(.secondary)
        #endif
    }

    #if canImport(ImagePlayground)
    /// Holds the request to translate the prompt into English (changing it starts the translation).
    @available(macOS 15.2, iOS 18.2, *)
    private final class PromptTranslation: ObservableObject {
        @Published var config: TranslationSession.Configuration?
        var text = ""
    }

    @available(macOS 15.2, iOS 18.2, *)
    private struct Available: View {
        @ObservedObject var draft: CardDraft
        @Environment(\.supportsImagePlayground) private var supported
        @StateObject private var translation = PromptTranslation()

        var body: some View {
            if supported {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Button(L("editor.playground_draw")) { start() }
                            .disabled(draft.preparingPlayground || draft.imagePrompt.trimmingCharacters(in: .whitespaces).isEmpty)
                        if draft.preparingPlayground { ProgressView().controlSize(.small) }
                    }
                    Text(L("editor.playground_note")).font(.caption).foregroundStyle(.secondary)
                }
                // Image Playground understands English (and a few other languages), not Russian:
                // the prompt is translated on the device by Apple's translator first.
                .translationTask(translation.config) { session in
                    let (prompt, part) = await MainActor.run { (draft.imagePrompt, translation.text) }
                    let english = (try? await session.translate(part).targetText)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    await MainActor.run {
                        guard draft.preparingPlayground else { return }   // already opened after the timeout
                        // the meaning in English describes the picture; without it — the foreign word itself
                        draft.playgroundConcept = (english?.isEmpty == false) ? english! : CardDraft.latinPart(prompt)
                        draft.preparingPlayground = false
                        draft.showPlayground = true
                    }
                }
            } else {
                Text(L("editor.playground_unavailable")).font(.caption).foregroundStyle(.secondary)
            }
        }

        /// The prompt is usually mixed: "ins Freie (на открытый воздух)". Image Playground takes the
        /// Latin-script part (English, German…) but fails on Russian, and Apple's translator translates
        /// from ONE language. So only the non-Latin part (the meaning) is translated, from its own language.
        private func start() {
            let prompt = draft.imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let foreign = CardDraft.nonLatinPart(prompt)
            guard !foreign.isEmpty else {
                draft.playgroundConcept = prompt          // Latin script only: Image Playground takes it as is
                draft.showPlayground = true
                return
            }
            // Never send the non-Latin part itself: from here on the concept is the English translation
            // or, failing that, only the Latin words (the foreign word).
            let source: Locale.Language
            if foreign.unicodeScalars.contains(where: { (0x400...0x4FF).contains($0.value) }) {
                // Cyrillic: the user's own language — Russian unless the interface says Ukrainian etc.
                let ui = AppLanguage.currentCode
                source = Locale.Language(identifier: ["uk", "bg", "sr", "be"].contains(ui) ? ui : "ru")
            } else {
                let recognizer = NLLanguageRecognizer()
                recognizer.processString(foreign)
                guard let lang = recognizer.dominantLanguage, lang != .english else {
                    draft.playgroundConcept = CardDraft.latinPart(prompt)
                    draft.showPlayground = true
                    return
                }
                source = Locale.Language(identifier: lang.rawValue)
            }
            draft.preparingPlayground = true
            translation.text = foreign
            if translation.config?.source == source {
                translation.config?.invalidate()         // same languages, new text: run again
            } else {
                translation.config = TranslationSession.Configuration(source: source, target: Locale.Language(identifier: "en"))
            }
            // the translator may wait for a language download or not answer: do not keep the user waiting
            Task { @MainActor [weak draft] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let draft, draft.preparingPlayground else { return }
                draft.preparingPlayground = false
                draft.playgroundConcept = CardDraft.latinPart(draft.imagePrompt)
                draft.showPlayground = true
            }
        }
    }
    #endif
}

/// The system Image Playground window; the chosen picture comes back as a file.
struct PlaygroundSheet: ViewModifier {
    @ObservedObject var draft: CardDraft

    func body(content: Content) -> some View {
        #if canImport(ImagePlayground)
        if #available(macOS 15.2, iOS 18.2, *) {
            content.imagePlaygroundSheet(isPresented: $draft.showPlayground,
                                         concept: draft.playgroundConcept.isEmpty ? CardDraft.latinPart(draft.imagePrompt)
                                                                                  : draft.playgroundConcept) { url in
                if let data = try? Data(contentsOf: url) { draft.use(data) }
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}


/// A text field with its name. On the Mac the Form shows the name beside the field; on the iPhone a Form
/// shows only the grey hint, so the name is written small above the field (otherwise the fields cannot be told apart).
struct LabeledField: View {
    let title: String
    @Binding var text: String
    var prompt: Text? = nil
    var lines: ClosedRange<Int>? = nil

    init(_ title: String, text: Binding<String>, prompt: Text? = nil, lines: ClosedRange<Int>? = nil) {
        self.title = title
        self._text = text
        self.prompt = prompt
        self.lines = lines
    }

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            field
        }
        .padding(.vertical, 2)
        #else
        if lines != nil {
            // long text on the Mac: the name above, the field across the whole width, text from the left
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                TextField("", text: $text, prompt: prompt, axis: .vertical)
                    .lineLimit(lines ?? 1...4)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            field
        }
        #endif
    }

    @ViewBuilder
    private var field: some View {
        if let lines {
            TextField(title, text: $text, prompt: prompt, axis: .vertical).lineLimit(lines)
        } else {
            TextField(title, text: $text, prompt: prompt)
        }
    }
}

/// The same small name above a control on the iPhone (a segmented picker shows no title there).
struct FieldLabel<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content
        }
        .padding(.vertical, 2)
        #else
        content
        #endif
    }
}
