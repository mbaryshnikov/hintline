import SwiftUI
import HintCardsCore
import Translation

/// Apple's built-in translator (the one in Safari and the Translate app): free, no key, no limits,
/// works on the Mac itself once the language is downloaded. Needs macOS 14.4 or newer.
@MainActor
final class SystemTranslation: ObservableObject {
    static let shared = SystemTranslation()

    @Published var isPresented = false
    @Published private(set) var text = ""
    /// Which view shows the popover ("pdf", "chunk-…").
    @Published private(set) var owner = ""
    /// Where to point the popover inside that view (SwiftUI coordinates); nil = the whole view.
    @Published private(set) var anchor: CGRect?

    static var isAvailable: Bool {
        if #available(macOS 14.4, *) { return true }
        return false
    }

    func show(_ text: String, owner: String, anchor: CGRect? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard Self.isAvailable else {
            VocabularyStore.shared.show(L("translate.apples_built_in_translator_needs"))
            return
        }
        isPresented = false
        self.text = t
        self.owner = owner
        self.anchor = anchor
        DispatchQueue.main.async { self.isPresented = true }
    }
}

/// Attaches the system translation popover to a view; it opens when `SystemTranslation.show` names this owner.
struct SystemTranslationPopover: ViewModifier {
    let owner: String
    @ObservedObject private var state = SystemTranslation.shared

    func body(content: Content) -> some View {
        if #available(macOS 14.4, *) {
            content.translationPresentation(
                isPresented: Binding(
                    get: { state.isPresented && state.owner == owner },
                    set: { if !$0 { state.isPresented = false } }),
                text: state.owner == owner ? state.text : "",
                attachmentAnchor: state.anchor.map { PopoverAttachmentAnchor.rect(.rect($0)) } ?? PopoverAttachmentAnchor.rect(.bounds),
                arrowEdge: .bottom)
        } else {
            content
        }
    }
}

extension View {
    func systemTranslationPopover(owner: String) -> some View {
        modifier(SystemTranslationPopover(owner: owner))
    }
}
