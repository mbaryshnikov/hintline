import SwiftUI
import HintCardsCore
import AppKit

/// Window with the saved words: edit, delete, copy for Quizlet, save to a file.
@MainActor
struct VocabularyView: View {
    @ObservedObject private var store = VocabularyStore.shared
    @StateObject private var ui = VocabularyUIState()

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        return f
    }()

    private var visible: [VocabEntry] {
        let q = ui.search.trimmingCharacters(in: .whitespaces)
        return store.entries.filter { e in
            (ui.book.isEmpty || e.book == ui.book)
                && (q.isEmpty || e.term.localizedCaseInsensitiveContains(q)
                    || e.translation.localizedCaseInsensitiveContains(q))
        }
    }

    private var books: [String] {
        Array(Set(store.entries.map(\.book).filter { !$0.isEmpty })).sorted()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("common.search"), text: $ui.search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                Picker(L("words.book"), selection: $ui.book) {
                    Text(L("words.all_books")).tag("")
                    ForEach(books, id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 280)
                Spacer()
                Text(L("words.words", visible.count)).foregroundStyle(.secondary)
            }
            .padding(10)
            Divider()

            if store.entries.isEmpty {
                VStack(spacing: 8) {
                    Text(L("words.the_word_list_is_empty")).font(.title3)
                    Text(HotKeys.shared.withCurrentKeys(L("words.select_a_word_in_the")))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table
            }

            Divider()
            HStack(spacing: 10) {
                Button(L("words.copy_for_quizlet")) { store.copyForQuizlet(visible) }
                    .help(L("words.term_tab_translation_one_line"))
                Button(L("words.save_to_file")) { store.saveFile(visible) }
                    .help(L("words.the_same_format_in_txt"))
                if store.pendingCount > 0 {
                    Button(L("words.translate_pending", store.pendingCount)) { store.translatePending() }
                        .help(L("words.translate_pending_help"))
                }
                Spacer()
                Text(ui.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Button(L("words.delete_selected", ui.selection.count)) { confirmDelete(ui.selection) }
                    .disabled(ui.selection.isEmpty)
                Button(L("words.undo_delete")) { store.undoDelete() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(store.lastDeleted.isEmpty)
            }
            .padding(10)
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    /// The word list as a table: click a column to sort, select rows (⇧/⌘-click), ⌫ deletes, ⌘Z brings back.
    private var table: some View {
        Table(sorted, selection: $ui.selection, sortOrder: $ui.sortOrder) {
            TableColumn(L("words.word"), value: \.term) { entry in
                TextField(L("words.word"), text: binding(entry.id, \.term))
                    .textFieldStyle(.plain).bold()
            }
            .width(min: 120, ideal: 170)
            TableColumn(L("common.translation"), value: \.translation) { entry in
                HStack(spacing: 4) {
                    if entry.pending ?? false {
                        Image(systemName: "clock").foregroundStyle(.orange).help(L("words.pending_label"))
                    }
                    TextField(L("common.translation"), text: binding(entry.id, \.translation))
                        .textFieldStyle(.plain)
                }
            }
            .width(min: 140, ideal: 220)
            TableColumn(L("words.note"), value: \.note) { entry in
                TextField(L("words.note"), text: binding(entry.id, \.note))
                    .textFieldStyle(.plain).foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 200)
            TableColumn(L("words.book"), value: \.book) { entry in
                Text(entry.book.isEmpty ? "" : L("words.p", entry.book, entry.page))
                    .foregroundStyle(.secondary).lineLimit(1)
                    .help(entry.book)
            }
            .width(min: 90, ideal: 150)
            TableColumn(L("words.added"), value: \.date) { entry in
                Text(Self.dateFormat.string(from: entry.date)).foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 70, ideal: 80)
        }
        .onDeleteCommand { confirmDelete(ui.selection) }
        .contextMenu(forSelectionType: UUID.self) { ids in
            Button(L("words.delete_selected", ids.count)) { confirmDelete(ids) }
        }
    }

    private var sorted: [VocabEntry] {
        ui.sortOrder.isEmpty ? visible : visible.sorted(using: ui.sortOrder)
    }

    /// The card, its progress and its sound go with the word: ask first.
    private func confirmDelete(_ ids: Set<UUID>) {
        let chosen = store.entries.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = chosen.count == 1 ? L("words.confirm_delete", chosen[0].term)
                                              : L("words.confirm_delete_many", chosen.count)
        alert.informativeText = L("words.confirm_delete_info") + " " + L("words.undo_hint")
        alert.addButton(withTitle: L("words.delete_button"))
        alert.addButton(withTitle: L("common.cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.delete(Set(chosen.map(\.id)))
        ui.selection = []
    }

    /// Editable binding to one field of a stored entry; saves on every change.
    private func binding(_ id: UUID, _ key: WritableKeyPath<VocabEntry, String>) -> Binding<String> {
        Binding(
            get: { store.entries.first { $0.id == id }?[keyPath: key] ?? "" },
            set: { value in
                guard let i = store.entries.firstIndex(where: { $0.id == id }) else { return }
                store.entries[i][keyPath: key] = value
                store.save()
            })
    }
}

@MainActor
final class VocabularyUIState: ObservableObject {
    @Published var search = ""
    @Published var book = ""
    @Published var sending = false
    @Published var status = ""
    @Published var selection: Set<UUID> = []
    /// Empty: the list's own order (newest last, as saved); a column click sorts by it.
    @Published var sortOrder: [KeyPathComparator<VocabEntry>] = []
}

/// The word-list window, created with AppKit like the log window.
@MainActor
enum VocabularyWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: VocabularyView()))
            w.title = L("common.word_list")
            w.setContentSize(NSSize(width: 860, height: 600))
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameUsingName("HintlineVocabularyWindow")
            w.setFrameAutosaveName("HintlineVocabularyWindow")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
struct OpenVocabularyButton: View {
    var body: some View {
        Button {
            VocabularyWindow.show()
        } label: {
            Label(L("common.word_list"), systemImage: "character.book.closed")
        }
        .hotKey(.vocabulary)
        .help(L("words.saved_words_export_to_quizlet", HotKeys.shared.display(.vocabulary)))
    }
}
