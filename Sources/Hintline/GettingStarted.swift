import SwiftUI
import HintCardsCore
import AppKit

/// Help → "Как начать": the three steps for a new reader (key → book → next paragraph).
struct GettingStartedView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("start.title")).font(.title2.weight(.semibold))
            Text(L("start.intro")).foregroundStyle(.secondary)
            step(1, L("start.step1_title"), L("start.step1_text")) {
                Button(L("start.step1_button")) { GettingStarted.openSettings(.model) }
            }
            step(2, L("start.step2_title"), HotKeys.shared.withCurrentKeys(L("start.step2_text"))) {
                Button(L("common.open_pdf")) { GettingStarted.openPDF() }
            }
            step(3, L("start.step3_title"), HotKeys.shared.withCurrentKeys(L("start.step3_text"))) {
                Button(L("hotkeys.shortcut_cheat_sheet")) { ShortcutsWindow.show() }
            }
            Divider()
            HStack {
                Link(L("start.site"), destination: GettingStarted.site)
                Spacer()
                Link(L("start.report_bug"), destination: GettingStarted.issues)
            }
            .font(.callout)
        }
        .padding(24)
        .frame(width: 520)
    }

    private func step<B: View>(_ n: Int, _ title: String, _ text: String, @ViewBuilder button: () -> B) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "\(n).circle.fill").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                button()
            }
        }
    }
}

@MainActor
enum GettingStarted {
    static let site = URL(string: "https://github.com/mbaryshnikov/hintline")!
    static let issues = URL(string: "https://github.com/mbaryshnikov/hintline/issues")!
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: GettingStartedView()))
            w.title = L("start.window_title")
            w.styleMask.remove(.resizable)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Settings on a given page; works from any window (not only from a SwiftUI scene).
    static func openSettings(_ page: SettingsPage) {
        UserDefaults.standard.set(page.rawValue, forKey: "settings.page")
        NotificationCenter.default.post(name: .hintOpenSettingsPage, object: page.rawValue)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func openPDF() {
        NotificationCenter.default.post(name: .hintShowImporter, object: nil)
        NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "Hintline" }?.makeKeyAndOrderFront(nil)
    }

    /// Standard "About Hintline" panel: version, build, links.
    static func showAbout() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let credits = NSMutableAttributedString(string: L("about.credits") + "\n")
        credits.append(NSAttributedString(string: L("start.site"), attributes: [.link: site]))
        credits.append(NSAttributedString(string: "  ·  "))
        credits.append(NSAttributedString(string: L("start.report_bug"), attributes: [.link: issues]))
        credits.addAttribute(.font, value: NSFont.systemFont(ofSize: 11), range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: LegalTexts.version,
            .version: build,
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension Notification.Name {
    static let hintShowImporter = Notification.Name("Hintline.showImporter")
}
