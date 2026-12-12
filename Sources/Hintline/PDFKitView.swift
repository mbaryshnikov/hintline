import SwiftUI
import HintCardsCore
import PDFKit

/// PDFKit's PDFView inside SwiftUI; reports the page the user is looking at.
struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    let initialPage: Int
    let onPageChange: (Int) -> Void
    var onAddSelection: (String) -> Void = { _ in }
    /// Selected text and its rectangle in SwiftUI coordinates of this view.
    var onTranslateSelection: (String, CGRect?) -> Void = { _, _ in }

    // Paragraph mode
    /// Where the current paragraph lies on the pages; empty = no highlight (page mode).
    var highlight: [BlockPart] = []
    /// Changes when the PDF should scroll to the highlighted paragraph.
    var scrollRequest: Int = 0
    /// A click in the text: page index and character index on that page.
    var onTextClick: (Int, Int) -> Void = { _, _ in }
    /// Scrolling stopped and the highlighted paragraph is out of view: page and character at the top of the view.
    var onScrollSettled: (Int, Int) -> Void = { _, _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onPageChange: onPageChange) }

    func makeNSView(context: Context) -> ReaderPDFView {
        let view = ReaderPDFView()
        view.onAddSelection = onAddSelection
        view.onTranslateSelection = onTranslateSelection
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .windowBackgroundColor
        view.document = document
        view.updateDarkPages()
        view.darkObserver = NotificationCenter.default.addObserver(forName: .darkPagesChanged, object: nil, queue: .main) { [weak view] _ in
            MainActor.assumeIsolated { view?.updateDarkPages() }
        }
        view.onTextClick = onTextClick
        context.coordinator.onScrollSettled = onScrollSettled
        context.coordinator.attach(to: view)
        if highlight.isEmpty { go(view, to: initialPage) }
        context.coordinator.apply(highlight: highlight, scrollRequest: scrollRequest, in: view)
        return view
    }

    func updateNSView(_ view: ReaderPDFView, context: Context) {
        context.coordinator.onPageChange = onPageChange
        view.onAddSelection = onAddSelection
        view.onTranslateSelection = onTranslateSelection
        view.onTextClick = onTextClick
        context.coordinator.onScrollSettled = onScrollSettled
        if view.document !== document {
            view.document = document
            if highlight.isEmpty { go(view, to: initialPage) }
        }
        context.coordinator.apply(highlight: highlight, scrollRequest: scrollRequest, in: view)
    }

    private func go(_ view: PDFView, to index: Int) {
        guard let page = document.page(at: index) else { return }
        DispatchQueue.main.async { view.go(to: page) }
    }

    final class Coordinator: NSObject {
        var onPageChange: (Int) -> Void
        var onScrollSettled: (Int, Int) -> Void = { _, _ in }
        private weak var view: PDFView?
        private var shownHighlight: [BlockPart] = []
        private var handledScrollRequest = -1
        private var scrollTimer: Timer?
        private var currentSelection: PDFSelection?

        init(onPageChange: @escaping (Int) -> Void) {
            self.onPageChange = onPageChange
        }

        func attach(to view: PDFView) {
            self.view = view
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged),
                                                   name: .PDFViewPageChanged, object: view)
            // Watch scrolling to move the highlight along with the text.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let clip = view?.documentView?.enclosingScrollView?.contentView else { return }
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(self.scrolled),
                                                       name: NSView.boundsDidChangeNotification, object: clip)
            }
        }

        /// Highlight the current paragraph with a soft background and, when asked, scroll to it.
        func apply(highlight: [BlockPart], scrollRequest: Int, in view: PDFView) {
            guard let doc = view.document else { return }
            if highlight != shownHighlight {
                shownHighlight = highlight
                if highlight.isEmpty {
                    view.highlightedSelections = nil
                    currentSelection = nil
                } else {
                    let sel = PDFSelection(document: doc)
                    for part in highlight {
                        if let page = doc.page(at: part.page), let s = page.selection(for: part.range) {
                            sel.add(s)
                        }
                    }
                    sel.color = NSColor.systemYellow.withAlphaComponent(0.35)
                    view.highlightedSelections = [sel]
                    currentSelection = sel
                }
            }
            if scrollRequest != handledScrollRequest {
                handledScrollRequest = scrollRequest
                guard !highlight.isEmpty, let first = highlight.first, let page = doc.page(at: first.page),
                      let sel = page.selection(for: first.range) else { return }
                let rect = sel.bounds(for: page).insetBy(dx: 0, dy: -60)
                DispatchQueue.main.async { view.go(to: rect, on: page) }
            }
        }

        @objc private func scrolled() {
            scrollTimer?.invalidate()
            scrollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                self?.scrollSettled()
            }
        }

        /// If the highlighted paragraph left the view, report the text at the upper part of the view.
        private func scrollSettled() {
            guard let view, !shownHighlight.isEmpty else { return }
            if let sel = currentSelection, let page = sel.pages.first {
                let r = view.convert(sel.bounds(for: page), from: page)
                if r.intersects(view.bounds.insetBy(dx: 0, dy: 40)) { return }   // still visible: keep it
            }
            let b = view.bounds
            for fraction in [0.25, 0.4, 0.55, 0.7] {
                let y = view.isFlipped ? b.minY + b.height * fraction : b.maxY - b.height * fraction
                let point = CGPoint(x: b.midX, y: y)
                guard let page = view.page(for: point, nearest: true), let doc = view.document else { continue }
                let p = view.convert(point, to: page)
                var index = page.characterIndex(at: p)
                if index < 0 {
                    // Between lines: try a little to the left, where text usually starts.
                    index = page.characterIndex(at: CGPoint(x: page.bounds(for: .cropBox).minX + 80, y: p.y))
                }
                if index >= 0 {
                    onScrollSettled(doc.index(for: page), index)
                    return
                }
            }
        }

        @objc private func pageChanged() {
            guard let view, let page = view.currentPage, let doc = view.document else { return }
            onPageChange(doc.index(for: page))
        }

        deinit {
            scrollTimer?.invalidate()
            NotificationCenter.default.removeObserver(self)
        }
    }
}

/// PDFView with "Add to word list" at the top of the right-click menu when text is selected.
final class ReaderPDFView: PDFView {
    var onAddSelection: ((String) -> Void)?
    var darkObserver: NSObjectProtocol?

    deinit { if let o = darkObserver { NotificationCenter.default.removeObserver(o) } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDarkPages()
    }

    var onTextClick: ((Int, Int) -> Void)?

    /// A plain click (not a drag that selects text) chooses the paragraph under the mouse.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)   // returns after the mouse is released (PDFView tracks the drag)
        guard event.clickCount == 1, selectedText == nil, let doc = document else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return }
        let index = page.characterIndex(at: convert(point, to: page))
        if index >= 0 { onTextClick?(doc.index(for: page), index) }
    }
    var onTranslateSelection: ((String, CGRect?) -> Void)?

    /// Rectangle of the selection in top-left-origin coordinates (as SwiftUI uses).
    var selectionRect: CGRect? {
        guard let sel = currentSelection, let page = sel.pages.first else { return nil }
        let r = convert(sel.bounds(for: page), from: page)
        return isFlipped ? r : CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
    }

    func translateSelection() {
        if let text = selectedText { onTranslateSelection?(text, selectionRect) }
    }

    /// Currently selected text, for the menu command (⌘D).
    var selectedText: String? {
        let t = currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let text = selectedText {
            let short = text.count > 40 ? String(text.prefix(40)) + "…" : text
            let item = NSMenuItem(title: L("common.add_to_word_list", short),
                                  action: #selector(addSelection(_:)), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            var next = 1
            if SystemTranslation.isAvailable {
                let tr = NSMenuItem(title: L("pdf.translate_apple_translate", short),
                                    action: #selector(translateSelectionAction(_:)), keyEquivalent: "")
                tr.target = self
                menu.insertItem(tr, at: next)
                next += 1
            }
            menu.insertItem(NSMenuItem.separator(), at: next)
        }
        return menu
    }

    @objc private func translateSelectionAction(_ sender: Any?) {
        translateSelection()
    }

    @objc private func addSelection(_ sender: Any?) {
        if let text = selectedText { onAddSelection?(text) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ReaderPDFView.current = self
    }

    /// The reader's PDF view, for the ⌘D menu command.
    static weak var current: ReaderPDFView?
}
