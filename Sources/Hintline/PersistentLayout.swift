import SwiftUI
import AppKit

/// Side-by-side panes (library | PDF | translation) whose widths are remembered between launches.
/// SwiftUI's HSplitView forgets divider positions, so this is a plain NSSplitView hosting SwiftUI panes.
struct PersistentSplitView: NSViewRepresentable {
    /// UserDefaults key under which the pane widths are stored.
    let saveKey: String
    let panes: [AnyView]
    let minWidths: [CGFloat]
    /// Default widths for the first start (the last pane takes the rest).
    let defaultWidths: [CGFloat]

    func makeCoordinator() -> Coordinator { Coordinator(minWidths: minWidths) }

    func makeNSView(context: Context) -> RememberingSplitView {
        let split = RememberingSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.saveKey = saveKey
        split.defaultWidths = defaultWidths
        split.delegate = context.coordinator
        for (i, pane) in panes.enumerated() {
            let host = NSHostingView(rootView: pane)
            host.sizingOptions = []      // the split view decides the size, not SwiftUI's ideal size
            split.addArrangedSubview(host)
            // The library keeps its width when the window is resized; the text panes grow.
            split.setHoldingPriority(NSLayoutConstraint.Priority(i == 0 && panes.count == 3 ? 260 : 250 - Float(i)),
                                     forSubviewAt: i)
            context.coordinator.hosts.append(host)
        }
        return split
    }

    func updateNSView(_ split: RememberingSplitView, context: Context) {
        context.coordinator.minWidths = minWidths
        for (i, pane) in panes.enumerated() where i < context.coordinator.hosts.count {
            context.coordinator.hosts[i].rootView = pane
        }
    }

    final class Coordinator: NSObject, NSSplitViewDelegate {
        var hosts: [NSHostingView<AnyView>] = []
        var minWidths: [CGFloat]

        init(minWidths: [CGFloat]) { self.minWidths = minWidths }

        func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
                       ofSubviewAt dividerIndex: Int) -> CGFloat {
            let left = splitView.arrangedSubviews[dividerIndex].frame.minX
            return max(proposedMinimumPosition, left + (dividerIndex < minWidths.count ? minWidths[dividerIndex] : 150))
        }

        func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
                       ofSubviewAt dividerIndex: Int) -> CGFloat {
            let next = dividerIndex + 1
            guard next < splitView.arrangedSubviews.count else { return proposedMaximumPosition }
            let right = splitView.arrangedSubviews[next].frame.maxX
            return min(proposedMaximumPosition, right - (next < minWidths.count ? minWidths[next] : 150))
        }

    }
}

/// NSSplitView that remembers the pane widths the user chose.
///
/// Widths are saved only after the user drags a divider (not on automatic relayouts: window restore,
/// closing the window, toggling the library — those used to overwrite the saved values with equal thirds).
/// They are applied again whenever the split view's width changes until the user drags, so the window
/// restoring its own size a moment later does not undo them.
final class RememberingSplitView: NSSplitView {
    var saveKey = ""
    var defaultWidths: [CGFloat] = []
    private var appliedForWidth: CGFloat = -1
    private var applying = false
    private var userDragged = false

    private var wantedWidths: [CGFloat] {
        let saved = UserDefaults.standard.array(forKey: saveKey) as? [Double] ?? []
        return saved.count == arrangedSubviews.count - 1 ? saved.map { CGFloat($0) } : defaultWidths
    }

    override func layout() {
        super.layout()
        guard !userDragged, !applying, bounds.width > 300, arrangedSubviews.count > 1,
              abs(bounds.width - appliedForWidth) > 0.5 else { return }
        appliedForWidth = bounds.width
        // Outside the current layout pass, so NSSplitView does not overwrite the positions right away.
        DispatchQueue.main.async { [weak self] in self?.applyWidths() }
    }

    private func applyWidths() {
        guard !userDragged else { return }
        applying = true
        defer { applying = false }
        let widths = wantedWidths
        let last = arrangedSubviews.count - 1
        var x: CGFloat = 0
        for (i, w) in widths.enumerated() where i < last {
            x += w
            // Leave at least 250 pt for every pane to the right.
            let room = CGFloat(last - i) * 250
            setPosition(max(0, min(x, bounds.width - room)), ofDividerAt: i)
            x += dividerThickness
        }
    }

    /// NSSplitView tracks a divider drag inside mouseDown; when it returns, the drag is over.
    override func mouseDown(with event: NSEvent) {
        let before = arrangedSubviews.map(\.frame.width)
        super.mouseDown(with: event)
        let after = arrangedSubviews.map(\.frame.width)
        if zip(before, after).contains(where: { abs($0 - $1) > 0.5 }) {
            userDragged = true
            saveWidths()
        }
    }

    func saveWidths() {
        let widths = arrangedSubviews.dropLast().map { Double($0.frame.width) }
        guard widths.allSatisfy({ $0 > 50 }) else { return }
        UserDefaults.standard.set(widths, forKey: saveKey)
    }
}

/// Remembers the position and size of the window it is placed in.
struct WindowFrameSaver: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = FrameSaverView()
        view.name = name
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class FrameSaverView: NSView {
        var name = ""
        private var done = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !done, let window else { return }
            done = true
            DispatchQueue.main.async {
                window.setFrameUsingName(self.name)
                window.setFrameAutosaveName(self.name)
            }
        }
    }
}
