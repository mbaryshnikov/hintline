import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HintCardsCore

/// Settings page «Язык интерфейса»: built-in languages, own JSON files, template for translators.
struct LanguageSettingsView: View {
    @StateObject private var state = LanguageSettingsState()

    var body: some View {
        Form {
            Section(L("lang.interface_language")) {
                Picker(L("lang.interface_language"), selection: Binding(
                    get: { state.choice },
                    set: { state.choose($0) })) {
                    Text(L("lang.system")).tag("")
                    Divider()
                    ForEach(state.options) { o in
                        Text(o.name + (o.englishName.isEmpty || o.englishName == o.name ? "" : " — " + o.englishName)
                             + (o.isCustom ? L("lang.custom_suffix") : ""))
                            .tag(o.id)
                    }
                }
                if state.needsRestart {
                    HStack {
                        Text(L("lang.restart_note")).font(.callout).foregroundStyle(.orange)
                        Spacer()
                        Button(L("lang.restart")) { LanguageSettingsState.restart() }
                    }
                }
                Text(L("lang.explanations_note")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("lang.own_language")) {
                HStack {
                    Button(L("lang.load_file")) { state.importFile() }
                    Button(L("lang.export_template")) { state.exportTemplate() }
                    Button(L("lang.open_folder")) { NSWorkspace.shared.open(AppLanguage.customFolder) }
                }
                Text(L("lang.custom_help")).font(.caption).foregroundStyle(.secondary)
                if !state.status.isEmpty { Text(state.status).font(.caption) }
            }
        }
        .formStyle(.grouped)
    }
}

@MainActor
final class LanguageSettingsState: ObservableObject {
    @Published var options = AppLanguage.options()
    @Published var choice = AppLanguage.choice
    @Published var status = ""
    private let startChoice = AppLanguage.choice

    var needsRestart: Bool { choice != startChoice }

    func choose(_ id: String) {
        choice = id
        AppLanguage.choice = id
    }

    func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let id = try AppLanguage.importFile(url)
            options = AppLanguage.options()
            let name = options.first { $0.id == id }?.name ?? url.lastPathComponent
            choose(id)
            status = L("lang.loaded", name)
        } catch {
            status = error.localizedDescription
        }
    }

    func exportTemplate() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Hintline-language-template.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AppLanguage.template().write(to: url, options: .atomic)
            status = L("words.saved", url.lastPathComponent)
        } catch {
            status = error.localizedDescription
        }
    }

    /// Starts a fresh copy of the app and quits this one.
    static func restart() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
