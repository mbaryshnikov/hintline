import Foundation
import SwiftUI

/// Cards and progress kept as JSON files in one folder (normally iCloud Drive/Hintline):
/// `de.json`, `en.json`, … plus `audio/` and `images/`. Mac and iPhone write the same files: before every save
/// the file is read again and both devices' changes are merged card by card (see CardSync.swift).
@MainActor
public final class CardStore: ObservableObject {

    @Published public private(set) var folder: URL?
    @Published public private(set) var decks: [String: DeckFile] = [:]
    @Published public var language: String = UserDefaults.standard.string(forKey: "cards.language") ?? "" {
        didSet { UserDefaults.standard.set(language, forKey: "cards.language") }
    }
    @Published public private(set) var status: String = ""
    /// iCloud state of the deck files, for the sync badge.
    @Published public private(set) var sync: SyncState = .synced
    /// Languages with changes that could not be written yet (file not downloaded / not readable).
    private var pendingLangs = Set<String>()
    private var retryTask: Task<Void, Never>?
    private var syncCheckTask: Task<Void, Never>?
    /// Cards removed last (for "Undo"); their files are deleted a little later.
    @Published public private(set) var canUndoRemove = false
    private var lastRemoved: [(card: Card, progress: CardProgress?)] = []
    private var fileDeletion: Task<Void, Never>?
    private var filesToDelete: [URL] = []
    /// Bumped whenever decks change, so open screens refresh.
    @Published public private(set) var revision = 0

    // Study settings: kept in UserDefaults and in `settings.json` next to the decks,
    // so the Mac and the iPhone share them through iCloud (the last change wins).

    /// New cards per day (per language).
    @Published public var newPerDay: Int = {
        let v = UserDefaults.standard.integer(forKey: "cards.newPerDay"); return v == 0 ? 15 : v
    }() { didSet { UserDefaults.standard.set(newPerDay, forKey: "cards.newPerDay"); settingsChanged() } }

    /// 0.85 light · 0.90 normal · 0.93 intensive.
    @Published public var retention: Double = {
        let v = UserDefaults.standard.double(forKey: "cards.retention"); return v == 0 ? 0.9 : v
    }() { didSet { UserDefaults.standard.set(retention, forKey: "cards.retention"); settingsChanged() } }

    /// "recall": meaning → word (default) · "recognize": word → meaning.
    @Published public var direction: String = UserDefaults.standard.string(forKey: "cards.direction") ?? "recall" {
        didSet { UserDefaults.standard.set(direction, forKey: "cards.direction"); settingsChanged() }
    }

    /// Play the word as soon as the card shows.
    @Published public var autoplay: Bool = UserDefaults.standard.object(forKey: "cards.autoplay") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoplay, forKey: "cards.autoplay"); settingsChanged() }
    }

    struct SharedSettings: Codable {
        var newPerDay: Int
        var retention: Double
        var direction: String
        var autoplay: Bool
        var updated: Date
        var device: String?
    }

    private var applyingShared = false
    static let settingsFile = "settings.json"

    public var fsrs: FSRS { FSRS(retention: retention) }

    public let deviceName: String

    public init(folder: URL?, deviceName: String) {
        self.folder = folder
        self.deviceName = deviceName
        reload()
    }

    // MARK: Folder

    #if os(macOS)
    /// iCloud Drive/Hintline on the Mac (falls back to ~/Documents/Hintline without iCloud Drive).
    public static func defaultMacFolder() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let base = FileManager.default.fileExists(atPath: iCloud.path)
            ? iCloud : home.appendingPathComponent("Documents", isDirectory: true)
        return base.appendingPathComponent("Hintline", isDirectory: true)
    }
    #endif

    public func setFolder(_ url: URL?) {
        folder = url
        reload()
    }

    public var audioFolder: URL? { folder?.appendingPathComponent("audio", isDirectory: true) }

    /// The file of a card's sound or picture. Only "audio/<name>" or "images/<name>" inside the cards folder
    /// are accepted: a deck file from elsewhere must never point the app at other folders.
    public func url(forRelative path: String?) -> URL? {
        guard let path, !path.isEmpty, let folder else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, ["audio", "images"].contains(parts[0]) else { return nil }
        let name = parts[1]
        guard !name.isEmpty, !name.hasPrefix("."), name.count <= 200,
              name.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return nil }
        let url = folder.appendingPathComponent(parts[0], isDirectory: true).appendingPathComponent(name)
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        guard url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root + "/") else { return nil }
        return url
    }

    /// Deletes one ordinary file (never a folder) of the cards folder.
    func removeFile(_ url: URL?) {
        guard let url else { return }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// A card id turned into a harmless file name part (ids come from files written elsewhere).
    public static func safeName(_ id: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = String(id.unicodeScalars.filter { allowed.contains($0) }.map(Character.init))
        return cleaned.isEmpty ? "card" : String(cleaned.prefix(80))
    }

    /// Language codes used as file names: "de", "en", "pt-BR"…
    static func isValidLanguage(_ code: String) -> Bool {
        code.range(of: "^[a-z]{2,3}(-[A-Za-z]{2,4})?$", options: .regularExpression) != nil
    }

    // MARK: Load / save

    public var languages: [String] { decks.keys.sorted() }

    public func reload() {
        flushSaves()          // answers not yet written must not be lost by reading the files again
        guard let folder else { decks = [:]; status = L("cards.no_folder_chosen"); return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var found: [String: DeckFile] = [:]
        var waiting = 0
        for raw in names {
            // iCloud placeholders look like ".de.json.icloud" until downloaded
            var name = raw
            let placeholder = name.hasPrefix(".") && name.hasSuffix(".icloud")
            if placeholder { name = String(name.dropFirst().dropLast(".icloud".count)) }
            guard name.hasSuffix(".json") else { continue }
            let lang = String(name.dropLast(5))
            guard Self.isValidLanguage(lang), name != Self.settingsFile else {
                if name == Self.settingsFile, placeholder {
                    try? fm.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(name))
                }
                continue
            }
            let url = folder.appendingPathComponent(name)
            if placeholder {
                try? fm.startDownloadingUbiquitousItem(at: url)
                waiting += 1
            }
            if let deck = Self.read(url) { found[lang] = deck }
        }
        // changes made here that are not written yet: merge them into what was read, or keep them
        for lang in pendingLangs {
            guard let mine = decks[lang] else { continue }
            if let disk = found[lang] { found[lang] = DeckMerge.merge(mine: mine, disk: disk) } else { found[lang] = mine }
        }
        decks = found
        loadSharedSettings()
        if language.isEmpty || decks[language] == nil { language = languages.first ?? "" }
        status = waiting > 0 ? L("cards.loading_from_icloud", waiting) : ""
        revision += 1
        for lang in pendingLangs { save(lang) }
        if waiting > 0 { scheduleRetry() }
        refreshSyncState()
    }

    /// Tries again in a few seconds (a file is still downloading or could not be written).
    private func scheduleRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self else { return }
            self.retryTask = nil
            self.reload()
        }
    }

    /// Looks at the iCloud state of the deck files; checks again while something is uploading.
    public func refreshSyncState() {
        guard let folder else { sync = .local; return }
        if !pendingLangs.isEmpty { sync = .waiting; return }
        var files = languages.map { folder.appendingPathComponent($0 + ".json") }
        files.append(folder.appendingPathComponent(Self.settingsFile))
        let states = files.filter { CloudFile.exists($0) }.map(CloudFile.state)
        if let failed = states.first(where: { if case .failed = $0 { return true }; return false }) {
            sync = failed
        } else if states.contains(.waiting) {
            sync = .waiting
        } else if states.contains(.syncing) {
            sync = .syncing
        } else if !states.isEmpty, states.allSatisfy({ $0 == .local }) {
            sync = .local
        } else {
            sync = .synced
        }
        if sync == .syncing || sync == .waiting {
            syncCheckTask?.cancel()
            syncCheckTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                self?.refreshSyncState()
            }
        }
    }

    static func read(_ url: URL) -> DeckFile? {
        var result: DeckFile?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
            guard let data = try? Data(contentsOf: u) else { return }
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            result = try? dec.decode(DeckFile.self, from: data)
        }
        return result
    }

    /// Writes a deck: reads the file again, merges the other device's changes, writes the result.
    /// A file that is not downloaded yet or cannot be read is never overwritten; the changes wait.
    func save(_ lang: String) {
        guard let folder, Self.isValidLanguage(lang), var deck = decks[lang] else { return }
        deck.updated = Date()
        decks[lang] = deck
        let url = folder.appendingPathComponent(lang + ".json")
        if CloudFile.exists(url) && !CloudFile.isAvailable(url) {
            CloudFile.startDownload(url)
            pendingLangs.insert(lang)
            sync = .waiting
            revision += 1
            scheduleRetry()
            return
        }
        var merged = deck
        var failure: String?
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &err) { u in
            let diskData = try? Data(contentsOf: u)
            if let diskData, !diskData.isEmpty {
                let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
                guard let disk = try? dec.decode(DeckFile.self, from: diskData) else {
                    failure = L("sync.unreadable", lang + ".json")
                    return
                }
                merged = DeckMerge.merge(mine: deck, disk: disk)
            }
            guard let data = DeckMerge.encode(merged, keepingUnknownFrom: diskData) else { failure = "JSON"; return }
            do { try data.write(to: u, options: .atomic) } catch { failure = error.localizedDescription }
        }
        if failure == nil, let err { failure = err.localizedDescription }
        if let failure {
            status = L("cards.could_not_save", failure)
            pendingLangs.insert(lang)
            sync = .failed(failure)
            scheduleRetry()
        } else {
            decks[lang] = merged
            pendingLangs.remove(lang)
            if status.hasPrefix(L("cards.could_not_save", "")) { status = "" }
            refreshSyncState()
        }
        revision += 1
    }

    // MARK: Shared settings

    private func loadSharedSettings() {
        guard let folder else { return }
        let url = folder.appendingPathComponent(Self.settingsFile)
        if CloudFile.exists(url) && !CloudFile.isAvailable(url) {
            CloudFile.startDownload(url)   // the other device's settings are coming: do not overwrite them
            return
        }
        var shared: SharedSettings?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
            guard let data = try? Data(contentsOf: u) else { return }
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            shared = try? dec.decode(SharedSettings.self, from: data)
        }
        guard let s = shared else {
            if !CloudFile.exists(url) { saveSharedSettings() }   // first device writes its own
            return
        }
        applyingShared = true
        if newPerDay != s.newPerDay { newPerDay = s.newPerDay }
        if retention != s.retention { retention = s.retention }
        if direction != s.direction { direction = s.direction }
        if autoplay != s.autoplay { autoplay = s.autoplay }
        applyingShared = false
    }

    private func settingsChanged() {
        guard !applyingShared else { return }
        saveSharedSettings()
    }

    private func saveSharedSettings() {
        guard let folder else { return }
        let s = SharedSettings(newPerDay: newPerDay, retention: retention, direction: direction,
                               autoplay: autoplay, updated: Date(), device: deviceName)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(s) else { return }
        let url = folder.appendingPathComponent(Self.settingsFile)
        if CloudFile.exists(url) && !CloudFile.isAvailable(url) { return }
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
            try? data.write(to: u, options: .atomic)
        }
    }

    // MARK: Editing

    /// Adds or updates cards (matched by id). Progress of existing cards is kept.
    public func upsert(_ cards: [Card]) {
        var touched = Set<String>()
        let now = Date()
        for var card in cards where Self.isValidLanguage(card.lang) {
            card.modified = now
            var deck = decks[card.lang] ?? DeckFile(lang: card.lang)
            deck.deleted?[card.id] = nil
            if let i = deck.cards.firstIndex(where: { $0.id == card.id }) {
                deck.cards[i] = card
            } else {
                deck.cards.append(card)
                deck.progress[card.id] = CardProgress()
            }
            decks[card.lang] = deck
            touched.insert(card.lang)
        }
        touched.forEach(save)
        if language.isEmpty, let first = touched.first { language = first }
    }

    /// Removes cards. Their sound and picture files are deleted after a few seconds, so "Undo" can bring them back.
    public func remove(ids: Set<String>) {
        flushFileDeletion()
        var removed: [(card: Card, progress: CardProgress?)] = []
        let now = Date()
        for (lang, var deck) in decks where deck.cards.contains(where: { ids.contains($0.id) }) {
            for card in deck.cards where ids.contains(card.id) {
                removed.append((card, deck.progress[card.id]))
                for path in [card.audio, card.exampleAudio, card.image] {
                    if let u = url(forRelative: path) { filesToDelete.append(u) }
                }
                var d = deck.deleted ?? [:]
                d[card.id] = now
                deck.deleted = d
            }
            deck.cards.removeAll { ids.contains($0.id) }
            ids.forEach { deck.progress[$0] = nil }
            decks[lang] = deck
            save(lang)
        }
        guard !removed.isEmpty else { return }
        lastRemoved = removed
        canUndoRemove = true
        fileDeletion = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            self?.flushFileDeletion()
        }
    }

    /// Deletes the files of removed cards now (the undo time is over).
    private func flushFileDeletion() {
        fileDeletion?.cancel()
        fileDeletion = nil
        for u in filesToDelete { removeFile(u) }
        filesToDelete = []
        lastRemoved = []
        canUndoRemove = false
    }

    /// Brings back the cards removed last, with their progress, sound and picture.
    public func undoRemove() {
        fileDeletion?.cancel()
        fileDeletion = nil
        filesToDelete = []
        let items = lastRemoved
        lastRemoved = []
        canUndoRemove = false
        var langs = Set<String>()
        let now = Date()
        for item in items {
            var card = item.card
            card.modified = now
            var deck = decks[card.lang] ?? DeckFile(lang: card.lang)
            deck.deleted?[card.id] = nil
            deck.cards.append(card)
            var p = item.progress ?? CardProgress()
            p.changed = now
            deck.progress[card.id] = p
            decks[card.lang] = deck
            langs.insert(card.lang)
        }
        langs.forEach(save)
    }

    // MARK: Editor support

    /// Draws a picture for a card from a text description (set by Hintline on the Mac; nil on iPhone).
    public static var imageGenerator: (@Sendable (String) async throws -> Data)?
    /// Looks the card's word up in the dictionary (Hintline on the Mac, with the translation model) and
    /// returns the card with its dictionary form: singular noun with article, infinitive, forms, short meaning.
    /// nil on iPhone.
    public static var dictionaryForm: (@MainActor (Card) async throws -> Card)?
    /// Called after cards were created or edited in the editor (Hintline voices them).
    public static var onCardsEdited: (@MainActor ([Card]) -> Void)?

    public var imagesFolder: URL? { folder?.appendingPathComponent("images", isDirectory: true) }

    /// Saves a card from the editor. Sound of a changed word or example is deleted (it no longer matches).
    public func saveEdited(_ card: Card) {
        var c = card
        if let old = self.card(card.id) {
            // sound is not edited in the editor: take the latest (voicing may have finished meanwhile)
            c.audio = old.audio
            c.exampleAudio = old.exampleAudio
            if old.headword != c.headword, let u = url(forRelative: old.audio) {
                removeFile(u); c.audio = nil
            }
            if old.example != c.example, let u = url(forRelative: old.exampleAudio) {
                removeFile(u); c.exampleAudio = nil
            }
        }
        upsert([c])
        Self.onCardsEdited?([c])
    }

    /// Stores a picture (already prepared as JPEG) for a card and returns its relative path.
    public func storeImage(_ jpeg: Data, cardID: String) -> String? {
        guard let dir = imagesFolder else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = Self.safeName(cardID) + "-" + String(Int(Date().timeIntervalSince1970)) + ".jpg"   // new name: iCloud picks up the change
        let file = dir.appendingPathComponent(name)
        var err: NSError?
        var ok = false
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &err) { u in
            ok = (try? jpeg.write(to: u, options: .atomic)) != nil
        }
        return ok ? "images/" + name : nil
    }

    public func deleteFile(_ relative: String?) {
        removeFile(url(forRelative: relative))
    }

    /// Forget the learning history of a card: it becomes new again.
    public func resetProgress(cardID: String) {
        for (lang, var deck) in decks where deck.cards.contains(where: { $0.id == cardID }) {
            var p = CardProgress()
            p.changed = Date()
            deck.progress[cardID] = p
            decks[lang] = deck
            save(lang)
        }
    }

    /// Deletes the example sound of these cards (to voice it again, e.g. the shorter example).
    public func clearExampleAudio(cardIDs: Set<String>) {
        for (lang, var deck) in decks where deck.cards.contains(where: { cardIDs.contains($0.id) }) {
            for i in deck.cards.indices where cardIDs.contains(deck.cards[i].id) {
                removeFile(url(forRelative: deck.cards[i].exampleAudio))
                deck.cards[i].exampleAudio = nil
                deck.cards[i].modified = Date()
            }
            decks[lang] = deck
            save(lang)
        }
    }

    /// Deletes both recordings (word and example) of these cards, e.g. to voice them again in another voice.
    public func clearAllAudio(cardIDs: Set<String>) {
        for (lang, var deck) in decks where deck.cards.contains(where: { cardIDs.contains($0.id) }) {
            for i in deck.cards.indices where cardIDs.contains(deck.cards[i].id) {
                removeFile(url(forRelative: deck.cards[i].audio))
                removeFile(url(forRelative: deck.cards[i].exampleAudio))
                deck.cards[i].audio = nil
                deck.cards[i].exampleAudio = nil
                deck.cards[i].modified = Date()
            }
            decks[lang] = deck
            save(lang)
        }
    }

    /// The card exists, or was deleted on purpose (then it must not be created again from the word list).
    public func knowsCard(_ id: String) -> Bool {
        card(id) != nil || decks.values.contains { $0.deleted?[id] != nil }
    }

    public func card(_ id: String) -> Card? {
        for deck in decks.values { if let c = deck.cards.first(where: { $0.id == id }) { return c } }
        return nil
    }

    public func setAudio(cardID: String, term: String?, example: String?) {
        for (lang, var deck) in decks {
            guard let i = deck.cards.firstIndex(where: { $0.id == cardID }) else { continue }
            if let term { deck.cards[i].audio = term }
            if let example { deck.cards[i].exampleAudio = example }
            deck.cards[i].modified = Date()
            decks[lang] = deck
            save(lang)
            return
        }
    }

    // MARK: Review

    public func progress(_ card: Card) -> CardProgress {
        decks[card.lang]?.progress[card.id] ?? CardProgress()
    }

    /// New cards already introduced today in this language.
    func newIntroducedToday(_ lang: String) -> Int {
        guard let deck = decks[lang] else { return 0 }
        let start = Calendar.current.startOfDay(for: Date())
        var firstSeen: [String: Date] = [:]
        for r in deck.history where firstSeen[r.card] == nil || r.at < firstSeen[r.card]! { firstSeen[r.card] = r.at }
        return firstSeen.values.filter { $0 >= start }.count
    }

    /// Cards to show now: due reviews first (most overdue first), then new cards (★ first) within today's limit.
    public func queue(for lang: String, now: Date = Date()) -> [Card] {
        guard let deck = decks[lang] else { return [] }
        let p = deck.progress
        let due = deck.cards
            .filter { (p[$0.id]?.state ?? .new) != .new && (p[$0.id]?.due ?? now) <= now }
            .sorted { (p[$0.id]?.due ?? now) < (p[$1.id]?.due ?? now) }
        let allowance = max(0, newPerDay - newIntroducedToday(lang))
        let fresh = deck.cards
            .filter { (p[$0.id]?.state ?? .new) == .new }
            .sorted { ($0.priority ?? 2, $1.created) > ($1.priority ?? 2, $0.created) }
            .prefix(allowance)
        return due + fresh
    }

    public func answer(_ card: Card, rating: Int, milliseconds: Int, now: Date = Date()) {
        guard var deck = decks[card.lang] else { return }
        let before = deck.progress[card.id] ?? CardProgress()
        var next = fsrs.next(before, rating: rating, now: now)
        next.changed = now
        deck.progress[card.id] = next
        let record = ReviewRecord(card: card.id, rating: rating, at: now, ms: milliseconds, device: deviceName)
        deck.history.append(record)
        decks[card.lang] = deck
        lastAnswer = (card.lang, card.id, before, record.key)
        scheduleSave(card.lang)
    }

    /// Answers are written to iCloud a moment after the last one, not on every tap: writing the deck
    /// (read, merge, write through iCloud) blocked the screen and clipped the next card's word.
    private var pendingSaves: [String: Task<Void, Never>] = [:]

    private func scheduleSave(_ lang: String) {
        pendingSaves[lang]?.cancel()
        pendingSaves[lang] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pendingSaves[lang] = nil
            self.save(lang)
        }
    }

    /// Writes answers that are still waiting (end of a review, app to the background, reading iCloud again).
    public func flushSaves() {
        let langs = Array(pendingSaves.keys)
        pendingSaves.values.forEach { $0.cancel() }
        pendingSaves = [:]
        langs.forEach { save($0) }
    }

    private var lastAnswer: (lang: String, id: String, before: CardProgress, recordKey: String)?

    /// Takes back the last answer.
    @discardableResult
    public func undoLastAnswer() -> Card? {
        guard let last = lastAnswer, var deck = decks[last.lang] else { return nil }
        var before = last.before
        before.changed = Date()
        deck.progress[last.id] = before
        if let i = deck.history.lastIndex(where: { $0.key == last.recordKey }) { deck.history.remove(at: i) }
        deck.undone = (deck.undone ?? []) + [last.recordKey]   // so the other copy does not bring it back
        decks[last.lang] = deck
        lastAnswer = nil
        scheduleSave(last.lang)
        return deck.cards.first { $0.id == last.id }
    }

    // MARK: Statistics

    public struct DayStats { public var remembered = 0; public var forgotten = 0; public var seconds = 0 }

    public func today(_ lang: String) -> DayStats {
        var s = DayStats()
        let start = Calendar.current.startOfDay(for: Date())
        for r in decks[lang]?.history ?? [] where r.at >= start {
            if r.rating == 1 { s.forgotten += 1 } else { s.remembered += 1 }
            s.seconds += r.ms / 1000
        }
        return s
    }

    public func counts(_ lang: String) -> (total: Int, new: Int, due: Int) {
        guard let deck = decks[lang] else { return (0, 0, 0) }
        let now = Date()
        let newCount = deck.cards.filter { (deck.progress[$0.id]?.state ?? .new) == .new }.count
        let dueCount = deck.cards.filter {
            let p = deck.progress[$0.id]; return p != nil && p!.state != .new && p!.due <= now
        }.count
        return (deck.cards.count, newCount, dueCount)
    }
}
