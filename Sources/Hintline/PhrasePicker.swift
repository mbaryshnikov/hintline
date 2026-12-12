import SwiftUI
import HintCardsCore
import AppKit

/// Checklist sheet: tick what is worth learning and add it to the word list (and so to flashcards) in one go.
/// Used for the paragraph's word list ("Слова абзаца") and for its translated phrases.
@MainActor
final class PickListState: ObservableObject {
    struct Item: Identifiable {
        let id: Int
        let title: String
        let subtitle: String
        let badge: String?
        var selected = false
        let known: Bool
    }
    @Published var items: [Item]
    init(items: [Item]) { self.items = items }

    var selectedIDs: [Int] { items.filter { $0.selected && !$0.known }.map(\.id) }

    func setAll(_ on: Bool) {
        for i in items.indices where !items[i].known { items[i].selected = on }
    }
}

struct PickListView: View {
    @ObservedObject var state: PickListState
    let heading: String
    let hint: String
    let onAdd: ([Int]) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.headline)
            Text(hint).font(.caption).foregroundStyle(.secondary)
            List {
                ForEach($state.items) { $item in
                    Toggle(isOn: $item.selected) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).fontWeight(.medium)
                                Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.known {
                                Text(L("words.in_word_list")).font(.caption2).foregroundStyle(.green)
                            } else if let b = item.badge {
                                Text(b).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(item.known)
                }
            }
            .frame(minHeight: 260)
            HStack {
                Button(L("words.select_all")) { state.setAll(true) }
                Button(L("common.deselect_all")) { state.setAll(false) }
                Spacer()
                Button(L("common.cancel")) { onClose() }.keyboardShortcut(.cancelAction)
                Button(L("words.add", state.selectedIDs.count)) {
                    onAdd(state.selectedIDs)
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(state.selectedIDs.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 560, height: 480)
    }
}

/// Shown as a sheet on the main window.
@MainActor
enum PickListWindow {
    private static var window: NSWindow?

    static func show(title: String, heading: String, hint: String,
                     items: [PickListState.Item], onAdd: @escaping ([Int]) -> Void) {
        close()
        let state = PickListState(items: items)
        let view = PickListView(state: state, heading: heading, hint: hint, onAdd: onAdd, onClose: { close() })
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = title
        w.isReleasedWhenClosed = false
        window = w
        if let parent = NSApp.mainWindow ?? NSApp.keyWindow {
            parent.beginSheet(w)
        } else {
            w.center()
            w.makeKeyAndOrderFront(nil)
        }
    }

    static func close() {
        guard let w = window else { return }
        if let parent = w.sheetParent { parent.endSheet(w) } else { w.close() }
        window = nil
    }
}

/// Translated phrases of a paragraph.
@MainActor
enum PhrasePickerWindow {
    static func show(segments: [HintSegment], model: ReaderModel) {
        let items = segments.enumerated().map { i, s in
            PickListState.Item(id: i, title: s.src, subtitle: s.tr, badge: nil,
                               known: VocabularyStore.shared.contains(term: s.src))
        }
        PickListWindow.show(title: L("words.phrases_to_cards"), heading: L("words.which_phrases_go_to_cards"),
                            hint: L("words.tick_only_what_is_worth"),
                            items: items) { ids in
            model.addSegmentsToVocabulary(ids.map { segments[$0] })
        }
    }
}

/// The paragraph's word list from the model: lemma with article and grammar, level, meaning.
@MainActor
enum VocabPicker {
    static func show(vocab: [HintVocab], paragraph: String, model: ReaderModel) {
        let items = vocab.enumerated().map { i, v -> PickListState.Item in
            var title = v.headword
            if let f = v.forms, !f.isEmpty { title += "  ·  " + f }
            else if let p = v.plural, !p.isEmpty { title += "  ·  " + p }
            var subtitle = v.meaning
            if let s = v.surface, !s.isEmpty, s.lowercased() != v.lemma.lowercased() { subtitle += L("words.in_the_text") + s + ")" }
            let badge = [v.priority == 3 ? "★" : nil, v.level].compactMap { $0 }.joined(separator: " ")
            return PickListState.Item(id: i, title: title, subtitle: subtitle, badge: badge.isEmpty ? nil : badge,
                                      known: VocabularyStore.shared.contains(term: v.lemma))
        }
        PickListWindow.show(title: L("words.paragraph_words"), heading: L("words.paragraph_words_cards"),
                            hint: L("words.the_model_picked_words_above"),
                            items: items) { ids in
            model.addVocabToVocabulary(ids.map { vocab[$0] }, paragraph: paragraph)
        }
    }
}
