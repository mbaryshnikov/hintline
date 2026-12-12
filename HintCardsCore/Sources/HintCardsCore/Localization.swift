import Foundation

/// Interface language: every visible text of Hintline and Hint Cards is looked up by a key
/// (`settings.page.model`, `cards.show_answer`…) in a JSON language file.
///
/// Built in: ru, de, en, es (`Languages/*.json` in this package). More languages: a JSON file of the
/// same shape, loaded in Settings → Язык интерфейса. Missing keys fall back to English, then Russian.
///
///     { "_info": { "code": "uk", "name": "Українська", "englishName": "Ukrainian" },
///       "strings": { "menu.open_pdf": "Відкрити PDF…", "words.added": "Додано: {1} — {2}", … } }
///
/// `{1}`, `{2}`… are the values inserted by the program (a word, a number); `%.1f` is a number with one decimal.
public enum AppLanguage {
    /// "" = as in the system; "de" etc. = built-in; "file:<name>.json" = a loaded file.
    public static let defaultsKey = "app.language"
    public static let builtIn = ["ru", "de", "en", "es"]

    public struct Option: Identifiable, Hashable {
        public let id: String          // value stored under `defaultsKey`
        public let name: String        // in its own language
        public let englishName: String
        public let isCustom: Bool
    }

    /// The language chosen in Settings (raw value).
    public static var choice: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            #if os(macOS)
            // macOS's own menu items (Edit, Window…) follow the app's language list
            let resolved: String? = newValue.isEmpty ? nil : code(of: newValue)
            if let resolved, builtIn.contains(resolved) {
                UserDefaults.standard.set([resolved], forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            }
            #endif
        }
    }

    /// macOS menus (File, Edit, Window…) and the Settings window title follow `AppleLanguages`.
    /// Settings writes it when the language changes; this repeats it at launch, so it also holds for
    /// settings copied from an older version of the app.
    public static func syncSystemMenus() {
        #if os(macOS)
        let d = UserDefaults.standard
        let current = choice
        // "as in the system": macOS picks the language itself, nothing to pin
        let resolved = current.isEmpty ? "" : (code(of: current) ?? "")
        if builtIn.contains(resolved) {
            if d.stringArray(forKey: "AppleLanguages") != [resolved] { d.set([resolved], forKey: "AppleLanguages") }
        } else {
            d.removeObject(forKey: "AppleLanguages")
        }
        #endif
    }

    /// Folder with loaded language files.
    public static var customFolder: URL {
        let fm = FileManager.default
        #if os(macOS)
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline", isDirectory: true)
        #else
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        let dir = base.appendingPathComponent("Languages", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The package's resource bundle, looked up without `Bundle.module` (which stops the app if missing).
    static let resources: Bundle? = {
        let name = "HintCardsCore_HintCardsCore.bundle"
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle(for: Strings.self).resourceURL,
                      Bundle.main.executableURL?.deletingLastPathComponent()]
        for case let base? in places {
            if let b = Bundle(url: base.appendingPathComponent(name)) { return b }
        }
        return nil
    }()

    static func builtInURL(_ code: String) -> URL? {
        for bundle in [resources, Bundle.main].compactMap({ $0 }) {
            if let u = bundle.url(forResource: code, withExtension: "json", subdirectory: "Languages") { return u }
        }
        return nil
    }

    static func url(for choice: String) -> URL? {
        if choice.hasPrefix("file:") { return customFolder.appendingPathComponent(String(choice.dropFirst(5))) }
        return builtInURL(choice)
    }

    struct File: Decodable {
        struct Info: Decodable { var code: String?; var name: String?; var englishName: String? }
        var _info: Info?
        var strings: [String: String]
    }

    static func load(_ url: URL?) -> File? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(File.self, from: data)
    }

    static func code(of choice: String) -> String? {
        if choice.hasPrefix("file:") { return load(url(for: choice))?._info?.code }
        return choice
    }

    /// Built-in languages plus loaded files.
    public static func options() -> [Option] {
        var list: [Option] = builtIn.compactMap { code in
            let info = load(builtInURL(code))?._info
            return Option(id: code, name: info?.name ?? code, englishName: info?.englishName ?? code, isCustom: false)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: customFolder, includingPropertiesForKeys: nil)) ?? []
        for url in files.filter({ $0.pathExtension.lowercased() == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let f = load(url) else { continue }
            list.append(Option(id: "file:" + url.lastPathComponent,
                               name: f._info?.name ?? url.deletingPathExtension().lastPathComponent,
                               englishName: f._info?.englishName ?? "", isCustom: true))
        }
        return list
    }

    public enum ImportError: LocalizedError {
        case notLanguageFile
        public var errorDescription: String? { L("lang.import_bad_file") }
    }

    /// Copies a language file into `customFolder` and returns its option id.
    public static func importFile(_ source: URL) throws -> String {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size < 5_000_000, let f = load(source), !f.strings.isEmpty else { throw ImportError.notLanguageFile }
        // the file name comes only from a plain language code ("uk", "pt-BR"), never from a path
        let code = (f._info?.code ?? "").trimmingCharacters(in: .whitespaces)
        let safe = code.range(of: "^[A-Za-z]{2,3}(-[A-Za-z]{2,4})?$", options: .regularExpression) != nil ? code : "custom"
        let name = safe + ".json"
        let target = customFolder.appendingPathComponent(name)
        // the file is already in the languages folder: nothing to copy (and never delete the source)
        if source.standardizedFileURL.resolvingSymlinksInPath() == target.standardizedFileURL.resolvingSymlinksInPath() {
            return "file:" + name
        }
        let temp = customFolder.appendingPathComponent(".import-" + UUID().uuidString + ".json")
        try FileManager.default.copyItem(at: source, to: temp)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: target)
        }
        return "file:" + name
    }

    /// A template to translate: every key with its English text (and the Russian one under "_ru").
    public static func template() -> Data {
        let en = load(builtInURL("en"))?.strings ?? [:]
        let ru = load(builtInURL("ru"))?.strings ?? [:]
        let keys = Set(en.keys).union(ru.keys)
        var strings: [String: String] = [:]
        for k in keys { strings[k] = en[k] ?? ru[k] ?? "" }
        let obj: [String: Any] = [
            "_info": ["code": "xx", "name": "Language name in that language", "englishName": "Language name in English",
                      "note": "Translate the values, keep the keys. {1}, {2} are inserted by the program; keep them. %.1f is a number."],
            "strings": strings,
        ]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// Language actually used now (resolved once per launch).
    public static var currentCode: String { Strings.shared.code }
}

/// The loaded tables; read once per launch (a language change applies after a restart).
final class Strings: @unchecked Sendable {
    static let shared = Strings()
    let table: [String: String]
    let fallback: [String: String]
    let code: String

    private init() {
        let choice = AppLanguage.choice
        var chosen: AppLanguage.File?
        var code = choice
        if choice.isEmpty {
            // as in the system: first preferred language we have, else English
            let preferred = Locale.preferredLanguages.map { String($0.prefix(2)) }
            code = preferred.first(where: { AppLanguage.builtIn.contains($0) }) ?? "en"
        }
        chosen = AppLanguage.load(AppLanguage.url(for: choice.isEmpty ? code : choice))
        if chosen == nil { code = "en"; chosen = AppLanguage.load(AppLanguage.builtInURL("en")) }
        if choice.hasPrefix("file:") { code = chosen?._info?.code ?? code }
        let en = AppLanguage.load(AppLanguage.builtInURL("en"))?.strings ?? [:]
        let ru = AppLanguage.load(AppLanguage.builtInURL("ru"))?.strings ?? [:]
        // a text from a loaded file must not bring its own %-placeholders: some strings are used as number formats
        table = (chosen?.strings ?? [:]).filter { key, value in
            Self.placeholders(value) == Self.placeholders(en[key] ?? ru[key] ?? value)
        }
        fallback = en.merging(ru) { a, _ in a }
        self.code = code
    }

    func text(_ key: String) -> String { table[key] ?? fallback[key] ?? key }

    /// %-format specifiers in a text ("%.1f", "%@"…); "%%" is a plain percent sign.
    static func placeholders(_ s: String) -> [String] {
        let re = try? NSRegularExpression(pattern: "%(?!%)[-+ 0#]*[0-9]*(?:\\.[0-9]+)?[a-zA-Z@]")
        let ns = s.replacingOccurrences(of: "%%", with: "") as NSString
        return re?.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) } ?? []
    }
}

/// Interface text by key; `{1}`, `{2}`… are replaced by `args`.
public func L(_ key: String, _ args: Any...) -> String {
    var s = Strings.shared.text(key)
    for (i, a) in args.enumerated() {
        s = s.replacingOccurrences(of: "{\(i + 1)}", with: String(describing: a))
    }
    return s
}
