import SwiftUI
import Combine
import HintCardsCore
import AVFoundation
import AppKit

@MainActor
struct SettingsView: View {
    @EnvironmentObject private var model: ReaderModel

    @AppStorage(Defaults.backend) private var backend = BackendKind.ollama.rawValue
    @AppStorage(Defaults.ollamaURL) private var ollamaURL = Defaults.defaultOllamaURL
    @AppStorage(Defaults.ollamaModel) private var ollamaModel = Defaults.defaultOllamaModel
    @AppStorage(Defaults.openAIURL) private var openAIURL = Defaults.defaultOpenAIURL
    @AppStorage(Defaults.openAIModel) private var openAIModel = Defaults.defaultOpenAIModel
    @AppStorage(Defaults.disableThinking) private var disableThinking = true
    @AppStorage(Defaults.temperature) private var temperature = 0.2
    @AppStorage(Defaults.prefetchNext) private var prefetchNext = true
    @AppStorage(Defaults.chunkSize) private var chunkSize = 550
    @AppStorage(Defaults.customLanguages) private var customLanguages = ""
    @AppStorage(Defaults.reasoningEffort) private var reasoningEffort = "low"
    @AppStorage(Defaults.maxTokens) private var maxTokens = 0
    @AppStorage(Defaults.jsonMode) private var jsonMode = true
    @AppStorage(Defaults.fallbackModels) private var fallbackModels = ""
    @AppStorage(Defaults.rpmLimit) private var rpmLimit = 5
    @AppStorage("ttsBackend") private var ttsBackend = "embedded"
    @AppStorage(Defaults.learnerLevel) private var learnerLevel = "B2"
    @AppStorage(Defaults.notesDetail) private var notesDetail = "detailed"
    @AppStorage(Defaults.sourceLang) private var sourceLangSetting = "de"

    // Plain ObservableObject instead of @State: with only the Command Line Tools installed,
    // newer SDKs implement @State as a macro whose plugin ships only with Xcode.
    @StateObject private var ui = SettingsUIState()
    @ObservedObject private var cards = CardsBridge.store

    private var kind: BackendKind { BackendKind(rawValue: backend) ?? .ollama }

    /// The main service is Google AI Studio (its address is filled in by itself).
    private var isGoogle: Bool { kind == .openAI && openAIURL.contains("generativelanguage.googleapis.com") }

    /// "google" / "other" / "ollama" — the three choices of the source picker.
    private var sourceChoice: Binding<String> {
        Binding(
            get: { kind == .ollama ? "ollama" : (isGoogle ? "google" : "other") },
            set: { choice in
                switch choice {
                case "google":
                    backend = BackendKind.openAI.rawValue
                    openAIURL = Defaults.defaultOpenAIURL
                    let m = openAIModel.lowercased()
                    if !m.contains("gemini") && !m.contains("gemma") { openAIModel = Defaults.defaultOpenAIModel }
                case "other":
                    backend = BackendKind.openAI.rawValue
                    if isGoogle { openAIURL = "" }
                default:
                    backend = BackendKind.ollama.rawValue
                }
                ui.keyOK = nil
            })
    }

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
            Divider()
            Group {
                switch ui.page {
                case .log:
                    LogView(embedded: true)
                case .hotkeys:
                    HotKeysSettingsView()
                case .appearance:
                    AppearanceSettingsView()
                case .interfaceLanguage:
                    LanguageSettingsView()
                case .about:
                    LegalView()
                default:
                    Form {
                        pageHeader
                    if ui.page == .model {
                        Section(L("common.model")) {
                            // Google is what most people use: name it, instead of "OpenAI-compatible".
                            Picker(L("settings.source"), selection: sourceChoice) {
                                Text(L("settings.source_google")).tag("google")
                                Text(L("settings.source_other")).tag("other")
                                Text(L("settings.source_ollama")).tag("ollama")
                            }

                            if kind == .ollama {
                                TextField(L("settings.ollama_address"), text: $ollamaURL)
                                modelField(text: $ollamaModel, placeholder: L("settings.e_g_qwen3_14b"))
                            } else {
                                if !isGoogle {
                                    TextField(L("settings.base_url"), text: $openAIURL)
                                }
                                HStack {
                                    SecureField(isGoogle ? L("settings.google_key_label") : L("settings.api_key"),
                                                text: $ui.apiKey)
                                        .onChange(of: ui.apiKey) { _, key in
                                            Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), account: "openAIKey")
                                            ui.keyOK = nil
                                        }
                                        .onSubmit { test() }
                                    Button(L("settings.check_key")) { test() }
                                        .disabled(ui.testing || ui.apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                                    if let ok = ui.keyOK {
                                        Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                            .foregroundStyle(ok ? .green : .orange)
                                            .accessibilityLabel(ok ? L("settings.key_works") : L("settings.key_does_not_work"))
                                    }
                                }
                                if isGoogle {
                                    HStack(spacing: 6) {
                                        Link(L("settings.get_google_key"), destination: GoogleKey.getKeyURL)
                                        Text(L("settings.google_key_hint")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                modelField(text: $openAIModel, placeholder: L("settings.e_g_gemini_3_6"))
                                if !isGoogle {
                                    Text(L("settings.any_service_with_an_openai"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }

                                HStack {
                                    TextField(L("settings.fallback_models"), text: $fallbackModels,
                                              prompt: Text("gemini-3.7-flash, gemini-3.8-flash"))
                                    Button(L("settings.choose")) { ui.showFallbackPicker = true }
                                        .disabled(ui.models.isEmpty)
                                        .help(L("settings.tick_the_models_to_use"))
                                }
                                Text(L("settings.order_as_in_the_field"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }

                            HStack {
                                Button(ui.testing ? L("settings.checking") : L("settings.test_connection")) { test() }
                                    .disabled(ui.testing)
                                Text(ui.testResult).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }

                            // Technical knobs most people never touch.
                            DisclosureGroup(L("settings.advanced")) {
                                if kind == .openAI {
                                    Stepper(L("settings.at_most_requests_per_minute", rpmLimit == 0 ? "∞" : String(rpmLimit)),
                                            value: $rpmLimit, in: 0...1000)
                                    Text(L("settings.as_in_the_rpm_column"))
                                        .font(.caption).foregroundStyle(.secondary)

                                    Picker(L("settings.reasoning_reasoning_effort"), selection: $reasoningEffort) {
                                        Text(L("settings.dont_send")).tag("")
                                        Text(L("settings.minimal_minimum")).tag("minimal")
                                        Text(L("settings.low_low")).tag("low")
                                        Text(L("settings.medium_medium")).tag("medium")
                                        Text(L("settings.high_high")).tag("high")
                                    }
                                    Text(L("settings.gemini_3_models_cannot_switch"))
                                        .font(.caption).foregroundStyle(.secondary)

                                    HStack {
                                        Text("max_tokens")
                                        TextField("", value: $maxTokens, format: .number)
                                            .frame(width: 90)
                                        Text(L("settings.0_no_limit")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Toggle(L("settings.json_mode_response_format_json"), isOn: $jsonMode)
                                }
                                if kind == .ollama {
                                    Toggle(L("settings.turn_off_reasoning_mode_faster"), isOn: $disableThinking)
                                }
                                HStack {
                                    Text(L("settings.temperature"))
                                    Slider(value: $temperature, in: 0...1, step: 0.1)
                                    Text(String(format: "%.1f", temperature)).monospacedDigit().frame(width: 30)
                                }
                            }
                        }
                    }

                    if ui.page == .model && kind == .openAI {
                        providersSection
                    }

                    if ui.page == .reading {
                        Section(L("common.reading")) {
                            Toggle(L("settings.translate_the_next_page_in"), isOn: $prefetchNext)
                            Stepper(L("settings.fragment_size_characters", chunkSize), value: $chunkSize, in: 250...1500, step: 50)
                            Text(L("settings.short_fragments_appear_faster_and"))
                                .font(.caption).foregroundStyle(.secondary)
                            TextField(L("settings.additional_languages"), text: $customLanguages, prompt: Text("Latin, Hebrew, Greek"))
                                .onSubmit { model.settingsChanged() }
                            Text(L("settings.names_in_english_comma_separated"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if ui.page == .languages {
                        Section(L("settings.my_languages")) {
                            // three even columns: language · level · remove (on the right, with a question)
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                                ForEach($ui.myLanguages) { $skill in
                                    GridRow {
                                        Picker("", selection: $skill.code) {
                                            ForEach(Languages.all) { Text($0.name).tag($0.code) }
                                        }
                                        .labelsHidden()
                                        .frame(minWidth: 180, alignment: .leading)
                                        Picker("", selection: $skill.level) {
                                            ForEach(MyLanguages.levels, id: \.self) { Text(MyLanguages.levelName($0)).tag($0) }
                                        }
                                        .labelsHidden()
                                        .frame(width: 120, alignment: .leading)
                                        Button {
                                            let alert = NSAlert()
                                            alert.messageText = L("settings.remove_language_q", Languages.byCode(skill.code).name)
                                            alert.addButton(withTitle: L("settings.remove_language"))
                                            alert.addButton(withTitle: L("common.cancel"))
                                            alert.buttons.first?.hasDestructiveAction = true
                                            guard alert.runModal() == .alertFirstButtonReturn else { return }
                                            let id = skill.id
                                            ui.myLanguages.removeAll { $0.id == id }
                                        } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.borderless)
                                        .disabled(ui.myLanguages.count <= 1)
                                        .help(L("settings.remove_language"))
                                        .accessibilityLabel(L("settings.remove_language"))
                                        .gridColumnAlignment(.trailing)
                                    }
                                }
                            }
                            Button {
                                let used = Set(ui.myLanguages.map(\.code))
                                let next = Languages.all.first { !used.contains($0.code) }?.code ?? "en"
                                ui.myLanguages.append(LanguageSkill(code: next, level: "A2"))
                            } label: { Label(L("settings.add_language"), systemImage: "plus.circle") }
                            .buttonStyle(.borderless)
                            Text(L("settings.rate_your_level_yourself_a1"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .onChange(of: ui.myLanguages) { _, new in
                            let source = UserDefaults.standard.string(forKey: Defaults.sourceLang) ?? ""
                            let before = MyLanguages.level(for: source)
                            MyLanguages.list = new
                            if MyLanguages.level(for: source) != before { model.settingsChanged() }
                        }
                    }

                    if ui.page == .reading {
                        Section(L("common.explanations")) {
                            Picker(L("settings.notes"), selection: $notesDetail) {
                                Text(L("settings.detailed")).tag("detailed")
                                Text(L("settings.brief")).tag("brief")
                            }
                            .onChange(of: notesDetail) { model.settingsChanged() }
                            Text(L("settings.the_model_explains_everything_a"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if ui.page == .voice {
                        Section(L("settings.voice_for_reading_aloud")) {
                            Picker(L("settings.voice"), selection: $ttsBackend) {
                                Text(L("settings.gemini_tts_like_a_native")).tag("gemini")
                                Text(L("settings.natural_kokoro_voice_built_in")).tag("embedded")
                                Text(L("settings.macos_voice")).tag("apple")
                            }
                            if ttsBackend == "gemini" {
                                geminiVoicePicker("de", title: L("common.german"))
                                geminiVoicePicker("en", title: L("common.english"))
                                DisclosureGroup(L("settings.voices_other_languages")) {
                                    ForEach(otherVoiceLanguages, id: \.self) { code in
                                        geminiVoicePicker(code, title: Languages.byCode(code).name)
                                    }
                                }
                                TextField(L("settings.gemini_tts_model"), text: Binding(
                                    get: { UserDefaults.standard.string(forKey: GeminiVoice.modelKey) ?? "" },
                                    set: { UserDefaults.standard.set($0, forKey: GeminiVoice.modelKey); ui.objectWillChange.send() }),
                                    prompt: Text(GeminiVoice.defaultModel))
                                if GeminiVoice.isBlocked {
                                    HStack {
                                        Label(L("settings.gemini_tts_limit_reached_until", GeminiVoice.untilText()), systemImage: "hourglass")
                                            .font(.caption).foregroundStyle(.orange)
                                        Button(L("settings.try_again")) { GeminiVoice.blockedUntil = nil; ui.objectWillChange.send() }
                                    }
                                }
                                googleKeyField
                                Text(L("settings.uses_the_same_google_key"))
                                    .font(.caption).foregroundStyle(.secondary)
                                Button(L("settings.clear_saved_audio")) {
                                    let alert = NSAlert()
                                    alert.messageText = L("settings.clear_audio_q")
                                    alert.informativeText = L("settings.clear_audio_note")
                                    alert.addButton(withTitle: L("settings.clear_audio_go"))
                                    alert.addButton(withTitle: L("common.cancel"))
                                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                                    NeuralVoice.clearCache(); ui.voiceStatus = L("settings.audio_cache_cleared")
                                }
                            }
                            if ttsBackend == "embedded" {
                                if EmbeddedVoice.isAvailable {
                                    embeddedVoicePicker("de", title: L("common.german"))
                                    embeddedVoicePicker("en", title: L("common.english"))
                                    DisclosureGroup(L("settings.voices_other_languages")) {
                                        ForEach(EmbeddedVoice.languagesWithVoices.filter { $0 != "de" && $0 != "en" }, id: \.self) { code in
                                            embeddedVoicePicker(code, title: Languages.byCode(code).name)
                                        }
                                    }
                                    Text(L("settings.the_voice_runs_right_on"))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Button(L("settings.clear_saved_audio")) {
                                    let alert = NSAlert()
                                    alert.messageText = L("settings.clear_audio_q")
                                    alert.informativeText = L("settings.clear_audio_note")
                                    alert.addButton(withTitle: L("settings.clear_audio_go"))
                                    alert.addButton(withTitle: L("common.cancel"))
                                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                                    NeuralVoice.clearCache(); ui.voiceStatus = L("settings.audio_cache_cleared")
                                }
                                } else {
                                    Text(L("settings.this_build_has_no_built"))
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                            if ttsBackend == "apple" {
                                macVoices
                            } else {
                                DisclosureGroup(L("settings.macos_fallback_voice")) { macVoices }
                            }
                        }
                    }

                    if ui.page == .cards {
                        // Sync — sound — pictures — maintenance: safe actions first, mass actions marked and confirmed
                        Section(L("settings.cards_icloud_drive_iphone")) {
                            Toggle(L("settings.every_word_list_entry_becomes"), isOn: Binding(
                                get: { CardsBridge.enabled },
                                set: { UserDefaults.standard.set($0, forKey: CardsBridge.enabledKey); ui.objectWillChange.send() }))
                            HStack {
                                Label("iCloud Drive › " + CardsBridge.folder.lastPathComponent, systemImage: "icloud")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .help(CardsBridge.folder.path)
                                Spacer()
                                Button(L("common.show_in_finder")) {
                                    try? FileManager.default.createDirectory(at: CardsBridge.folder, withIntermediateDirectories: true)
                                    NSWorkspace.shared.activateFileViewerSelecting([CardsBridge.folder])
                                }
                            }
                            Button(L("settings.open_cards")) { CardsWindow.show() }
                            Text(L("settings.cards_live_in_icloud_drive"))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                .help(L("settings.cards_live_in_icloud_drive"))
                        }
                        Section(L("settings.cards_sound_section")) {
                            Toggle(L("settings.record_the_sound_of_the"), isOn: Binding(
                                get: { CardsBridge.audioEnabled },
                                set: { UserDefaults.standard.set($0, forKey: CardsBridge.audioKey); ui.objectWillChange.send() }))
                            Button(L("settings.voice_cards_without_sound")) {
                                let n = CardsBridge.voiceMissing()
                                ui.voiceStatus = n == 0 ? L("settings.all_cards_already_have_sound") : L("settings.voicing_cards_voice_from_the", n)
                            }
                            let longOnes = CardsBridge.longExampleCards().count
                            if longOnes > 0 {
                                HStack {
                                    Text(L("settings.old_long_example_recordings", longOnes)).font(.caption)
                                    Spacer()
                                    Button(L("settings.re_voice_as_short_ones", longOnes)) {
                                        let alert = NSAlert()
                                        alert.messageText = L("settings.revoice_short_q", longOnes)
                                        alert.informativeText = L("settings.revoice_short_note")
                                        alert.addButton(withTitle: L("settings.revoice_short_go"))
                                        alert.addButton(withTitle: L("common.cancel"))
                                        alert.buttons.first?.hasDestructiveAction = true
                                        guard alert.runModal() == .alertFirstButtonReturn else { return }
                                        let n = CardsBridge.revoiceLongExamples()
                                        ui.voiceStatus = L("settings.long_recordings_deleted_voicing_short", n)
                                    }
                                }
                            }
                            Button(role: .destructive) { ui.confirmRevoiceAll = true } label: {
                                Label(L("settings.revoice_all_cards"), systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.red)
                            }
                            .confirmationDialog(L("settings.revoice_all_cards_q"), isPresented: $ui.confirmRevoiceAll) {
                                Button(L("settings.revoice_all_cards"), role: .destructive) {
                                    let n = CardsBridge.revoiceAll()
                                    ui.voiceStatus = L("settings.voicing_cards_voice_from_the", n)
                                }
                                Button(L("common.cancel"), role: .cancel) {}
                            } message: {
                                Text(L("settings.revoice_all_cards_note"))
                            }
                            if !ui.voiceStatus.isEmpty { Text(ui.voiceStatus).font(.caption) }
                        }
                        Section(L("settings.cards_pictures_section")) {
                            Toggle(L("image.gemini_toggle"), isOn: Binding(
                                get: { UserDefaults.standard.bool(forKey: "cards.geminiImages") },
                                set: { UserDefaults.standard.set($0, forKey: "cards.geminiImages"); ui.objectWillChange.send() }))
                            if UserDefaults.standard.bool(forKey: "cards.geminiImages") {
                                googleKeyField
                                TextField(L("image.model_field"), text: Binding(
                                    get: { UserDefaults.standard.string(forKey: GeminiImage.modelKey) ?? "" },
                                    set: { UserDefaults.standard.set($0, forKey: GeminiImage.modelKey); ui.objectWillChange.send() }),
                                          prompt: Text(GeminiImage.defaultModel))
                                Text(L("image.model_note")).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                    .help(L("image.model_note"))
                            }
                        }
                        Section(L("settings.cards_bulk_section")) {
                            Button(L("settings.move_the_whole_word_list")) {
                                let count = VocabularyStore.shared.entries.count
                                let alert = NSAlert()
                                alert.messageText = L("settings.move_whole_list_q", count)
                                alert.informativeText = L("settings.move_whole_list_note")
                                alert.addButton(withTitle: L("settings.move_whole_list_go"))
                                alert.addButton(withTitle: L("common.cancel"))
                                guard alert.runModal() == .alertFirstButtonReturn else { return }
                                let n = CardsBridge.exportAll()
                                ui.voiceStatus = L("settings.words_moved_to_cards_progress", n)
                            }
                            let oldForms = CardsBridge.cardsWithoutDictionaryForm.count
                            if oldForms > 0 {
                                Button(L("settings.fix_old_cards", oldForms)) {
                                    let alert = NSAlert()
                                    alert.messageText = L("settings.fix_old_cards_q", oldForms)
                                    alert.informativeText = L("settings.fix_old_cards_note", oldForms)
                                    alert.addButton(withTitle: L("settings.fix_old_cards_go"))
                                    alert.addButton(withTitle: L("common.cancel"))
                                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                                    Task { @MainActor in
                                        let r = await CardsBridge.fixOldCards { done, total in
                                            ui.voiceStatus = L("settings.fix_old_cards_progress", done, total)
                                        }
                                        ui.voiceStatus = r.error == nil ? L("settings.fix_old_cards_done", r.done)
                                            : L("settings.fix_old_cards_stopped", r.done, r.error ?? "")
                                    }
                                }
                                .help(L("settings.fix_old_cards_help"))
                            }
                            Text(L("settings.deleting_a_card_or_a"))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                .help(L("settings.deleting_a_card_or_a"))
                        }
                    }

                    if ui.page == .cards {
                        Section(L("settings.review_on_mac_and_iphone")) {
                            Stepper(L("common.new_cards_per_day", cards.newPerDay), value: $cards.newPerDay, in: 0...100, step: 5)
                            Picker(L("common.mode"), selection: $cards.retention) {
                                Text(L("common.light")).tag(0.85)
                                Text(L("common.medium")).tag(0.9)
                                Text(L("common.intensive")).tag(0.93)
                            }
                            .pickerStyle(.segmented)
                            Picker(L("common.card_side"), selection: $cards.direction) {
                                Text(L("common.meaning_word_recall")).tag("recall")
                                Text(L("common.word_meaning_recognise")).tag("recognize")
                            }
                            Toggle(L("common.play_the_word_right_away"), isOn: $cards.autoplay)
                            Text(L("settings.these_settings_are_shared_by"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if ui.page == .vocabulary {
                        Section(L("settings.word_list_and_quizlet")) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(HotKeys.shared.withCurrentKeys(L("settings.the_all_to_word_list")))
                                HStack {
                                    ForEach(NoteKinds.all, id: \.id) { kind in
                                        Toggle(kind.title, isOn: Binding(
                                            get: { NoteKinds.isSelected(kind.id) },
                                            set: { NoteKinds.set(kind.id, $0); ui.objectWillChange.send() }))
                                            .toggleStyle(.checkbox)
                                    }
                                }
                                Picker(L("settings.what_to_take"), selection: Binding(
                                    get: { NoteKinds.minPriority },
                                    set: { UserDefaults.standard.set($0, forKey: NoteKinds.minPriorityKey); ui.objectWillChange.send() })) {
                                    Text(L("settings.only_worth_learning")).tag(3)
                                    Text(L("settings.useful_no_rare_or_bookish")).tag(2)
                                    Text(L("settings.all_explanations")).tag(1)
                                }
                                Text(L("settings.the_model_writes_explanations_for"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(HotKeys.shared.withCurrentKeys(L("settings.quizlet_does_not_let_other")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if ui.page == .cache {
                        Section(L("settings.diagnostics")) {
                            HStack {
                                OpenLogButton()
                                Spacer()
                                Button(L("common.clear_log")) { RequestLog.shared.confirmAndClear() }
                            }
                            Text(L("settings.the_log_keeps_the_whole", RequestLog.shared.sizeDescription) + " " + L("sec.log_retention", RequestLog.keepDays))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if ui.page == .cache {
                        Section(L("settings.translation_cache")) {
                            HStack {
                                Text(ui.cacheInfo.isEmpty ? "…" : ui.cacheInfo).foregroundStyle(.secondary)
                                Spacer()
                                Button(L("settings.clear")) {
                                    let alert = NSAlert()
                                    alert.messageText = L("settings.delete_all_saved_translations")
                                    alert.informativeText = L("settings.pages_already_translated_will_have")
                                    alert.addButton(withTitle: L("common.delete"))
                                    alert.addButton(withTitle: L("common.cancel"))
                                    alert.alertStyle = .warning
                                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                                    Task { @MainActor in
                                        await TranslationCache.shared.clear()
                                        ui.cacheInfo = await TranslationCache.shared.sizeDescription()
                                        model.settingsChanged()
                                    }
                                }
                            }
                        }
                    }
                    }
                    .formStyle(.grouped)
                    .id(ui.page)        // a new page starts at its top, not where the previous one was scrolled
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, idealWidth: 920, minHeight: 560, idealHeight: 660)
        .sheet(isPresented: $ui.showFallbackPicker) {
            FallbackPickerView(models: ui.models,
                               mainModel: openAIModel,
                               selected: fallbackModels.split(separator: ",")
                                   .map { $0.trimmingCharacters(in: .whitespaces) }
                                   .filter { !$0.isEmpty }) { chosen in
                fallbackModels = chosen.joined(separator: ", ")
                ui.showFallbackPicker = false
            } onCancel: {
                ui.showFallbackPicker = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .hintOpenSettingsPage)) { note in
            if let raw = note.object as? String, let page = SettingsPage(rawValue: raw) { ui.page = page }
        }
        .task {
            ui.cacheInfo = await TranslationCache.shared.sizeDescription()
            // Load the model list right away instead of waiting for "Проверить соединение" —
            // but not before a key is entered: an error there would only confuse a new user.
            if ui.models.isEmpty, kind == .ollama || !ui.apiKey.trimmingCharacters(in: .whitespaces).isEmpty { test() }
            else if kind == .openAI, ui.apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                ui.testResult = L("settings.enter_key_first")
            }
        }
        .onChange(of: backend) {
            ui.models = SettingsUIState.savedList(kind)
            ui.testResult = ""
            if ui.models.isEmpty, kind == .ollama || !ui.apiKey.trimmingCharacters(in: .whitespaces).isEmpty { test() }
        }
    }

    /// Left column: search and the list of pages (like VS Code settings).
    /// Separate Google key for voice and pictures — only when translation goes to another service.
    @ViewBuilder
    private var googleKeyField: some View {
        if GoogleKey.sharedWithTranslation {
            Text(L("sec.google_key_shared")).font(.caption).foregroundStyle(.secondary)
        } else {
            HStack {
                SecureField(L("sec.google_key"), text: $ui.googleKey)
                    .onSubmit { saveGoogleKey() }
                Button(L("editor.save")) { saveGoogleKey() }
                if ui.googleKeySaved { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            Text(L("sec.google_key_note")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func saveGoogleKey() {
        Keychain.set(ui.googleKey.trimmingCharacters(in: .whitespacesAndNewlines), account: GoogleKey.account)
        ui.googleKeySaved = true
    }

    private var settingsSidebar: some View {
        VStack(spacing: 8) {
            TextField(L("settings.search_settings"), text: $ui.search)
                .textFieldStyle(.roundedBorder)
                .padding([.horizontal, .top], 10)
            List(selection: Binding(get: { Optional(ui.page) }, set: { if let p = $0 { ui.page = p } })) {
                ForEach(SettingsPage.visible.filter { $0.matches(ui.search) }) { page in
                    Label(page.title, systemImage: page.icon).tag(page)
                }
            }
            .listStyle(.sidebar)
        }
        .frame(width: 220)
        // searching shows the first matching page right away
        .onChange(of: ui.search) { _, q in
            let found = SettingsPage.visible.filter { $0.matches(q) }
            // one result: open it at once; several: keep the current page if it is among them
            if found.count == 1 { ui.page = found[0] }
            else if !q.isEmpty, !found.contains(ui.page), let first = found.first { ui.page = first }
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ui.page.title).font(.title2.weight(.semibold))
            Text(ui.page.subtitle).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func modelField(text: Binding<String>, placeholder: String) -> some View {
        HStack {
            TextField(L("common.model"), text: text, prompt: Text(placeholder))
            if !ui.models.isEmpty {
                Menu(L("settings.choose_2")) {
                    ForEach(ui.models.prefix(400), id: \.self) { name in
                        Button(name) { text.wrappedValue = name }
                    }
                }
                .fixedSize()
            }
        }
    }

    /// Gemini voice and reading style for one language, with a preview.
    @ViewBuilder
    private func geminiVoicePicker(_ base: String, title: String) -> some View {
        HStack {
            Picker(title, selection: Binding(
                get: { GeminiVoice.voice(for: base) },
                set: { UserDefaults.standard.set($0, forKey: GeminiVoice.voiceKey + "." + base); ui.objectWillChange.send() })) {
                ForEach(GeminiVoice.voices, id: \.name) { v in Text("\(v.name) — \(v.hint)").tag(v.name) }
            }
            Button(L("settings.listen")) { SpeechController.shared.speak(SpeechController.sample(for: base), language: base) }
        }
        TextField(L("settings.how_to_read", title.lowercased()), text: Binding(
            get: { UserDefaults.standard.string(forKey: GeminiVoice.styleKey + "." + base) ?? "" },
            set: { UserDefaults.standard.set($0, forKey: GeminiVoice.styleKey + "." + base); ui.objectWillChange.send() }),
            prompt: Text(GeminiVoice.defaultStyle(for: base)), axis: .vertical)
            .lineLimit(1...3)
            .font(.caption)
    }

    /// Voice of the built-in Kokoro for one language, with a preview.
    @ViewBuilder
    private func embeddedVoicePicker(_ base: String, title: String) -> some View {
        HStack {
            Picker(title, selection: Binding(
                get: { EmbeddedVoice.selected(for: base)?.id ?? "" },
                set: { UserDefaults.standard.set($0, forKey: "kokoro." + base); ui.objectWillChange.send() })) {
                ForEach([EmbeddedVoice.Engine.kokoro, .supertonic], id: \.self) { engine in
                    let list = EmbeddedVoice.options(for: base).filter { $0.engine == engine }
                    if !list.isEmpty {
                        Section(engine.title) {
                            ForEach(list) { o in
                                Text(o.title + (EmbeddedVoice.isDownloaded(o) ? "" : L("settings.downloads_mb", o.sizeMB))).tag(o.id)
                            }
                        }
                    }
                }
            }
            Button(L("settings.listen")) { SpeechController.shared.speak(SpeechController.sample(for: base), language: base) }
        }
    }

    /// Language of the voice: the book's language (German when it is detected automatically).
    private var voiceBase: String {
        let code = sourceLangSetting
        return (code == "auto" || code.hasPrefix("x-")) ? "de" : String(code.prefix(2))
    }

    /// macOS voices: the book's language and English, the others folded; the help on downloading voices.
    @ViewBuilder
    private var macVoices: some View {
        Text(L("settings.macos_voice_if_chosen_or")).font(.caption).foregroundStyle(.secondary)
        macVoicePicker(voiceBase, title: L("settings.voice_2", Languages.byCode(voiceBase).name.lowercased()))
        if voiceBase != "en" { macVoicePicker("en", title: L("settings.voice_2", Languages.byCode("en").name.lowercased())) }
        DisclosureGroup(L("settings.voices_other_languages")) {
            ForEach(otherVoiceLanguages, id: \.self) { code in
                macVoicePicker(code, title: Languages.byCode(code).name)
            }
        }
        Text(L("settings.these_are_macos_voices_the"))
            .font(.caption).foregroundStyle(.secondary)
        Button(L("settings.open_macos_voice_settings")) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpeechSettings") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Languages shown in "Голоса для других языков" (the same list for all three voice engines).
    private var otherVoiceLanguages: [String] {
        EmbeddedVoice.languagesWithVoices.filter { $0 != voiceBase && $0 != "en" && $0 != "de" }
    }

    @ViewBuilder
    private func macVoicePicker(_ base: String, title: String) -> some View {
        let voices = SpeechController.voices(for: base)
        if voices.isEmpty {
            Text(L("settings.no_voices_found_for_download", base))
        } else {
            HStack {
                Picker(title, selection: Binding(
                    get: { UserDefaults.standard.string(forKey: "voice." + base) ?? "" },
                    set: { UserDefaults.standard.set($0, forKey: "voice." + base); ui.objectWillChange.send() })) {
                    Text(L("settings.best_installed")).tag("")
                    ForEach(voices, id: \.identifier) { v in
                        Text("\(v.name) — \(SpeechController.qualityName(v)) (\(v.language))").tag(v.identifier)
                    }
                }
                Button(L("settings.listen")) {
                    let id = UserDefaults.standard.string(forKey: "voice." + base) ?? ""
                    if let v = voices.first(where: { $0.identifier == id }) ?? SpeechController.bestVoice(for: base) {
                        SpeechController.shared.preview(v, base: base)
                    }
                }
            }
        }
    }

    // MARK: Further services

    private var fallbackList: [String] {
        fallbackModels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func moveFallback(_ i: Int, by step: Int) {
        var list = fallbackList
        let j = i + step
        guard list.indices.contains(i), list.indices.contains(j) else { return }
        list.swapAt(i, j)
        fallbackModels = list.joined(separator: ", ")
    }

    private func removeFallback(_ i: Int) {
        var list = fallbackList
        guard list.indices.contains(i) else { return }
        list.remove(at: i)
        fallbackModels = list.joined(separator: ", ")
    }

    private var providersSection: some View {
        Section(L("settings.translation_queue")) {
            // one queue: the main service first (it cannot be removed), then its backup models, then other services
            HStack {
                Text("1.").monospacedDigit().foregroundStyle(.secondary)
                Text(L("settings.queue_main", isGoogle ? "Google AI Studio" : (URL(string: openAIURL)?.host ?? openAIURL),
                       openAIModel.hasPrefix("models/") ? String(openAIModel.dropFirst(7)) : openAIModel))
                if let ok = ui.keyOK {
                    Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ok ? .green : .orange)
                }
            }
            if !fallbackList.isEmpty {
                Text(L("settings.queue_backup_models")).font(.caption).foregroundStyle(.secondary)
                ForEach(Array(fallbackList.enumerated()), id: \.element) { i, name in
                    HStack {
                        Text("\(i + 2).").monospacedDigit().foregroundStyle(.secondary)
                        Text(name)
                        Spacer()
                        Button { moveFallback(i, by: -1) } label: { Image(systemName: "arrow.up") }
                            .buttonStyle(.borderless).disabled(i == 0)
                            .accessibilityLabel(L("settings.provider_move_up"))
                        Button { moveFallback(i, by: 1) } label: { Image(systemName: "arrow.down") }
                            .buttonStyle(.borderless).disabled(i == fallbackList.count - 1)
                            .accessibilityLabel(L("settings.provider_move_down"))
                        Button { removeFallback(i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help(L("settings.queue_remove_model"))
                            .accessibilityLabel(L("settings.queue_remove_model") + " " + name)
                    }
                }
            }
            Text(L("settings.providers_hint"))
                .font(.caption).foregroundStyle(.secondary)
            ForEach($ui.providers) { $p in
                ProviderRow(provider: $p, ui: ui)
            }
            Menu(L("settings.add_provider")) {
                ForEach(ExtraProviders.presets, id: \.name) { preset in
                    Button(preset.name) { ui.addProvider(preset) }
                }
                Divider()
                Button(L("settings.provider_custom")) {
                    ui.addProvider(ExtraProvider(name: "", baseURL: "https://", models: ""))
                }
            }
            .fixedSize()
        }
        .confirmationDialog(L("settings.remove_provider_q", ui.providerToRemove?.name ?? ""),
                            isPresented: Binding(get: { ui.providerToRemove != nil },
                                                 set: { if !$0 { ui.providerToRemove = nil } })) {
            Button(L("settings.remove_provider"), role: .destructive) {
                if let p = ui.providerToRemove { ui.removeProvider(p) }
                ui.providerToRemove = nil
            }
            Button(L("common.cancel"), role: .cancel) { ui.providerToRemove = nil }
        } message: {
            Text(L("settings.remove_provider_note"))
        }
    }

    private func test() {
        ui.testing = true
        ui.testResult = ""
        let config = TranslatorConfig.current()
        Task { @MainActor in
            do {
                let list = try await HintTranslator.listModels(config: config)
                ui.models = list
                // Remember the list, so the model menus work the next time Settings open.
                UserDefaults.standard.set(list, forKey: SettingsUIState.listKey(config.backend))
                ui.testResult = list.isEmpty
                    ? L("settings.connected_but_there_are_no", Defaults.defaultOllamaModel)
                    : L("settings.connected_models", list.count)
                ui.keyOK = true
                // the reader translates again if it was waiting for a key
                NotificationCenter.default.post(name: .hintKeyChanged, object: nil)
            } catch {
                ui.testResult = L("settings.error") + error.localizedDescription
                ui.keyOK = false
            }
            ui.testing = false
        }
    }
}

@MainActor
final class SettingsUIState: ObservableObject {
    @Published var page: SettingsPage = SettingsPage(rawValue: UserDefaults.standard.string(forKey: "settings.page") ?? "") ?? .model {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: "settings.page") }
    }
    @Published var search = ""
    @Published var apiKey = Keychain.get(account: "openAIKey") ?? ""
    @Published var googleKey = Keychain.get(account: GoogleKey.account) ?? ""
    @Published var googleKeySaved = false
    @Published var models: [String] = SettingsUIState.savedList(
        BackendKind(rawValue: UserDefaults.standard.string(forKey: Defaults.backend) ?? "") ?? .ollama)

    static func listKey(_ kind: BackendKind) -> String { "modelList." + kind.rawValue }

    static func savedList(_ kind: BackendKind) -> [String] {
        UserDefaults.standard.stringArray(forKey: listKey(kind)) ?? []
    }

    @Published var testResult = ""
    @Published var testing = false
    /// Result of the last key check: ✓ / ⚠ next to the key field; nil — not checked since the last edit.
    @Published var keyOK: Bool?
    @Published var cacheInfo = ""
    @Published var showFallbackPicker = false
    @Published var voiceStatus = ""
    @Published var myLanguages: [LanguageSkill] = MyLanguages.list

    // Further services
    @Published var providers: [ExtraProvider] = ExtraProviders.load() {
        didSet { ExtraProviders.save(providers) }
    }
    @Published var providerKeys: [String: String] = [:]
    @Published var providerModels: [String: [String]] = [:]
    @Published var providerStatus: [String: String] = [:]
    @Published var providerToRemove: ExtraProvider?
    @Published var confirmRevoiceAll = false

    func key(for p: ExtraProvider) -> String {
        if let k = providerKeys[p.id] { return k }
        return Keychain.get(account: p.keyAccount) ?? ""
    }

    func setKey(_ key: String, for p: ExtraProvider) {
        providerKeys[p.id] = key
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), account: p.keyAccount)
    }

    func addProvider(_ preset: ExtraProvider) {
        var p = preset
        p.id = UUID().uuidString      // every entry has its own key in the Keychain
        providers.append(p)
    }

    func removeProvider(_ p: ExtraProvider) {
        Keychain.set("", account: p.keyAccount)
        providers.removeAll { $0.id == p.id }
    }

    func moveUp(_ p: ExtraProvider) {
        guard let i = providers.firstIndex(where: { $0.id == p.id }), i > 0 else { return }
        providers.swapAt(i, i - 1)
    }

    func moveDown(_ p: ExtraProvider) {
        guard let i = providers.firstIndex(where: { $0.id == p.id }), i < providers.count - 1 else { return }
        providers.swapAt(i, i + 1)
    }

    func loadModels(_ p: ExtraProvider) {
        providerStatus[p.id] = L("settings.checking")
        let config = TranslatorConfig(backend: .openAI, baseURL: p.baseURL, model: "",
                                      apiKey: key(for: p).trimmingCharacters(in: .whitespacesAndNewlines),
                                      disableThinking: false, temperature: 0)
        Task { @MainActor in
            do {
                let list = try await HintTranslator.listModels(config: config)
                providerModels[p.id] = list.filter(FallbackPickerView.isTextModel)
                providerStatus[p.id] = L("settings.connected_models", list.count)
            } catch {
                providerStatus[p.id] = L("settings.error") + error.localizedDescription
            }
        }
    }
}

/// One further service: on/off, name, address, key, models in the order they are tried.
@MainActor
struct ProviderRow: View {
    @Binding var provider: ExtraProvider
    @ObservedObject var ui: SettingsUIState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(isOn: $provider.enabled) { EmptyView() }
                    .labelsHidden()
                    .help(L("settings.provider_enabled"))
                    .accessibilityLabel(L("settings.provider_enabled") + " " + provider.name)
                if isPreset {
                    Text(provider.name).fontWeight(.semibold)     // a known service: its name is fixed
                } else {
                    TextField(L("settings.provider_name"), text: $provider.name, prompt: Text(L("settings.provider_name_hint")))
                }
                statusIcon
                Spacer()
                Button(L("settings.check_provider")) { ui.loadModels(provider) }
                    .controlSize(.small)
                Button { ui.moveUp(provider) } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(.borderless)
                    .disabled(ui.providers.first?.id == provider.id)
                    .help(L("settings.provider_move_up"))
                    .accessibilityLabel(L("settings.provider_move_up"))
                Button { ui.moveDown(provider) } label: { Image(systemName: "arrow.down") }
                    .buttonStyle(.borderless)
                    .disabled(ui.providers.last?.id == provider.id)
                    .help(L("settings.provider_move_down"))
                    .accessibilityLabel(L("settings.provider_move_down"))
                // removing stands apart from moving, in red, and asks first
                Button { ui.providerToRemove = provider } label: { Image(systemName: "trash").foregroundStyle(.red) }
                    .buttonStyle(.borderless)
                    .padding(.leading, 14)
                    .help(L("settings.remove_provider"))
                    .accessibilityLabel(L("settings.remove_provider") + " " + provider.name)
            }
            TextField(L("settings.base_url"), text: $provider.baseURL)
            SecureField(L("settings.api_key"), text: Binding(
                get: { ui.key(for: provider) },
                set: { ui.setKey($0, for: provider) }))
            HStack {
                TextField(L("settings.provider_models"), text: $provider.models,
                          prompt: Text("openai/gpt-oss-120b"))
                Menu(L("settings.choose")) {
                    ForEach(ui.providerModels[provider.id] ?? [], id: \.self) { name in
                        Button(name) { add(name) }
                    }
                }
                .disabled((ui.providerModels[provider.id] ?? []).isEmpty)
                .fixedSize()
                Button(L("settings.load_models")) { ui.loadModels(provider) }
            }
            if let status = ui.providerStatus[provider.id] {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let url = URL(string: provider.baseURL), url.scheme != nil, !KeyPolicy.mayCarryKey(url) {
                Text(L("sec.insecure_url", provider.baseURL)).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
        .opacity(provider.enabled ? 1 : 0.55)
    }

    private var isPreset: Bool {
        ExtraProviders.presets.contains { $0.name == provider.name && $0.baseURL == provider.baseURL }
    }

    /// ✓ models were loaded with the key, ⚠ the last check failed, nothing before a check.
    @ViewBuilder
    private var statusIcon: some View {
        if !(ui.providerModels[provider.id] ?? []).isEmpty {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityLabel(L("settings.key_works"))
        } else if let status = ui.providerStatus[provider.id], status != L("settings.checking") {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                .help(status)
                .accessibilityLabel(L("settings.key_does_not_work"))
        }
    }

    private func add(_ name: String) {
        var list = provider.modelList
        if !list.contains(name) { list.append(name) }
        provider.models = list.joined(separator: ", ")
    }
}

/// Multi-select list of backup models: tick the ones to use; the order of ticking is the order of use.
@MainActor
struct FallbackPickerView: View {
    let models: [String]
    let mainModel: String
    let onDone: ([String]) -> Void
    let onCancel: () -> Void
    @StateObject private var state: FallbackPickerState

    init(models: [String], mainModel: String, selected: [String],
         onDone: @escaping ([String]) -> Void, onCancel: @escaping () -> Void) {
        self.models = models
        self.mainModel = mainModel
        self.onDone = onDone
        self.onCancel = onCancel
        _state = StateObject(wrappedValue: FallbackPickerState(selected: selected))
    }

    /// Models made for images, speech, audio, video, embeddings or live sessions are not useful for translation.
    static func isTextModel(_ name: String) -> Bool {
        let n = name.lowercased()
        let skip = ["image", "imagen", "tts", "audio", "speech", "embedding", "embed", "live", "veo",
                    "omni", "vision", "aqa", "native", "robotics", "computer-use", "learnlm"]
        return !skip.contains { n.contains($0) }
    }

    private var visible: [String] {
        let q = state.search.trimmingCharacters(in: .whitespaces).lowercased()
        let main = mainModel.replacingOccurrences(of: "models/", with: "")
        return models
            .filter { $0 != mainModel && $0 != main }
            .filter { state.showAll || Self.isTextModel($0) }
            .filter { q.isEmpty || $0.lowercased().contains(q) }
            // Newest versions first: gemini-3.8 before gemini-2.5.
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("settings.fallback_models")).font(.headline)
            Text(L("settings.tick_the_models_the_app"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(L("settings.search_e_g_flash"), text: $state.search)
                    .textFieldStyle(.roundedBorder)
                Toggle(L("settings.all_models"), isOn: $state.showAll)
                    .toggleStyle(.checkbox)
                    .help(L("settings.also_show_models_for_images"))
            }
            List {
                ForEach(visible, id: \.self) { name in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { state.selected.contains(name) },
                            set: { on in state.toggle(name, on) })) {
                            Text(name).font(.system(.body, design: .monospaced))
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        if let i = state.selected.firstIndex(of: name) {
                            Text("\(i + 1)")
                                .font(.caption.bold())
                                .padding(.horizontal, 6)
                                .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                        }
                    }
                }
            }
            .frame(minHeight: 280)
            HStack {
                Text(state.selected.isEmpty ? L("settings.nothing_selected") : state.selected.joined(separator: " → "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button(L("common.deselect_all")) { state.selected = [] }
                Button(L("common.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(L("common.done")) { onDone(state.selected) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520, height: 480)
    }
}

@MainActor
final class FallbackPickerState: ObservableObject {
    @Published var selected: [String]
    @Published var search = ""
    @Published var showAll = false

    init(selected: [String]) {
        self.selected = selected
    }

    func toggle(_ name: String, _ on: Bool) {
        if on {
            if !selected.contains(name) { selected.append(name) }
        } else {
            selected.removeAll { $0 == name }
        }
    }
}


/// Pages of the settings window (left column).
enum SettingsPage: String, CaseIterable, Identifiable {
    case model, reading, appearance, interfaceLanguage, languages, voice, cards, vocabulary, hotkeys, log, cache, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .model: return L("settings.translation_model")
        case .reading: return L("settings.reading_and_explanations")
        case .appearance: return L("settings.appearance")
        case .interfaceLanguage: return L("lang.page_title")
        case .languages: return L("settings.my_languages")
        case .voice: return L("settings.voice")
        case .cards: return L("common.cards")
        case .vocabulary: return L("settings.word_list_and_quizlet")
        case .hotkeys: return L("settings.keyboard_shortcuts")
        case .log: return L("common.request_log")
        case .cache: return L("settings.cache_and_diagnostics")
        case .about: return L("legal.title")
        }
    }

    var subtitle: String {
        switch self {
        case .model: return L("settings.source_key_model_and_fallback")
        case .reading: return L("settings.fragment_size_preloading_level_of")
        case .appearance: return L("settings.theme_dark_pdf_pages_translation")
        case .interfaceLanguage: return L("lang.page_subtitle")
        case .languages: return L("settings.languages_you_know_and_learn")
        case .voice: return L("settings.gemini_tts_built_in_kokoro")
        case .cards: return L("settings.cards_in_icloud_drive_review")
        case .vocabulary: return L("settings.what_goes_to_the_word")
        case .hotkeys: return L("settings.keyboard_shortcuts_can_be_reassigned")
        case .log: return L("settings.all_requests_to_models_and")
        case .cache: return L("settings.saved_translations_and_the_log")
        case .about: return L("legal.subtitle")
        }
    }

    var icon: String {
        switch self {
        case .model: return "cpu"
        case .reading: return "book"
        case .appearance: return "paintpalette"
        case .interfaceLanguage: return "character.bubble"
        case .languages: return "globe"
        case .voice: return "speaker.wave.2"
        case .cards: return "rectangle.on.rectangle.angled"
        case .vocabulary: return "text.book.closed"
        case .hotkeys: return "keyboard"
        case .log: return "list.bullet.rectangle"
        case .cache: return "internaldrive"
        case .about: return "info.circle"
        }
    }

    /// Words a search can match besides the title.
    var keywords: String {
        switch self {
        case .model: return L("settings.gemini_ollama_key_api_model") + " " + L("settings.search_synonyms_model")
            + " api key schlüssel clave quota limit 429 rpm"
        case .appearance: return L("settings.theme_dark_light_font_size")
        case .interfaceLanguage: return L("lang.page_keywords") + " language sprache idioma язык json"
        case .reading: return L("settings.fragment_paragraph_preload_level_b1")
        case .languages: return L("settings.language_level_native_german_english")
        case .voice: return L("settings.voice_speech_tts_gemini_kokoro")
        case .cards: return L("settings.cards_icloud_iphone_fsrs_review")
        case .vocabulary: return L("settings.word_list_quizlet_kinds_explanations")
        case .hotkeys: return L("settings.keys_shortcuts_hotkeys")
        case .log: return L("settings.log_requests_answers_errors_statistics")
        case .cache: return L("settings.cache_translations_clear_diagnostics_log") + " " + L("common.request_log")
        case .about: return "about license licence lizenz licencia лицензия версия version apache"
        }
    }

    /// The request log is its own window (⇧⌘L); "Данные" links to it. The page stays for old links only.
    static var visible: [SettingsPage] { allCases.filter { $0 != .log } }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || title.lowercased().contains(q) || keywords.lowercased().contains(q)
            || subtitle.lowercased().contains(q)
    }
}
