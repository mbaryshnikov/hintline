import Foundation
import HintCardsCore
import AppKit

/// One request to the model and what came back. The API key is never recorded.
struct LogEntry: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var backend: String
    var model: String
    var url: String
    var requestBody: String
    var status: Int = 0
    var responseBody: String = ""
    var seconds: Double = 0
    var finishReason: String?
    var promptTokens: Int?
    var outputTokens: Int?
    var reasoningTokens: Int?
    /// What the reader concluded: nil = usable answer, otherwise the problem.
    var problem: String?

    var ok: Bool { status == 200 && problem == nil }
}

/// Every request is appended to ~/Library/Logs/Hintline/requests-YYYY-MM-DD.jsonl and the whole
/// history is read back at start, so the log and the per-model summary survive restarts and reinstalls.
/// The window keeps the latest entries in memory; the summary covers all of them.
@MainActor
final class RequestLog: ObservableObject {
    static let shared = RequestLog()

    /// Most recent first, at most `memoryLimit` (older ones stay in the files and in the summary).
    @Published private(set) var entries: [LogEntry] = []
    @Published var selected: UUID?
    /// Shown in the reader while the app waits for a rate limit.
    @Published var waitStatus: String?
    /// Requests in flight (see RequestStatus).
    @Published var active: [RequestStatus.Item] = []
    /// Stop actions of the requests in flight, and those the reader chose not to wait for.
    var cancels: [UUID: @Sendable () -> Void] = [:]
    var skipped: Set<UUID> = []
    /// Light-weight facts about every request ever logged, for the summary.
    @Published private(set) var history: [UUID: Summary] = [:]

    struct Summary {
        var model: String
        var date: Date
        var status: Int
        var ok: Bool
        var seconds: Double
        var outputTokens: Int
    }

    private let memoryLimit = 1000

    let directory: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Hintline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Days the log files are kept (older ones are deleted at launch).
    static let keepDays = 14

    init() {
        pruneOldFiles()
        loadHistory()
    }

    /// The log holds book text and model answers: keep only the last two weeks.
    private func pruneOldFiles() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let limit = Calendar.current.date(byAdding: .day, value: -Self.keepDays, to: Date()) else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("requests-") && file.pathExtension == "jsonl" {
            let day = file.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "requests-", with: "")
            if let date = f.date(from: day), date < limit { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Read all log files; a request marked later as a problem appears twice, the last line wins.
    private func loadHistory() {
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("requests-") && $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var latest: [UUID: LogEntry] = [:]
        var summaries: [UUID: Summary] = [:]
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                guard let e = try? decoder.decode(LogEntry.self, from: Data(line.utf8)) else { continue }
                summaries[e.id] = Self.summary(e)
                latest[e.id] = e
            }
        }
        history = summaries
        entries = Array(latest.values.sorted { $0.date > $1.date }.prefix(memoryLimit))
    }

    private static func summary(_ e: LogEntry) -> Summary {
        Summary(model: e.model, date: e.date, status: e.status, ok: e.ok,
                seconds: e.seconds, outputTokens: e.outputTokens ?? 0)
    }

    func add(_ entry: LogEntry) {
        entries.insert(entry, at: 0)
        if entries.count > memoryLimit { entries.removeLast(entries.count - memoryLimit) }
        history[entry.id] = Self.summary(entry)
        write(entry)
    }

    /// Mark the latest entry of a request as unusable once the translator has looked at it.
    func markProblem(_ id: UUID, _ problem: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].problem = problem
        history[id] = Self.summary(entries[i])
        write(entries[i])
    }

    /// Delete the whole history: memory and files on disk.
    func clearAll() {
        entries = []
        history = [:]
        selected = nil
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "jsonl" { try? FileManager.default.removeItem(at: f) }
    }

    /// Asks first, then deletes everything.
    func confirmAndClear() {
        let alert = NSAlert()
        alert.messageText = L("log.delete_the_whole_request_log")
        alert.informativeText = L("log.all_entries_and_log_files", history.count)
        alert.addButton(withTitle: L("common.delete"))
        alert.addButton(withTitle: L("common.cancel"))
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn { clearAll() }
    }

    var sizeDescription: String {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return L("log.requests_2", history.count) + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    var firstDate: Date? { history.values.map(\.date).min() }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }

    private func write(_ entry: LogEntry) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let file = directory.appendingPathComponent("requests-\(formatter.string(from: entry.date)).jsonl")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }

    /// Per-model summary for comparing models, over the whole history.
    struct ModelStats: Identifiable {
        let model: String
        var total = 0
        var ok = 0
        var rateLimited = 0
        var seconds: Double = 0
        var outputTokens = 0
        var id: String { model }
        var avgSeconds: Double { ok > 0 ? seconds / Double(ok) : 0 }
    }

    var stats: [ModelStats] {
        var dict: [String: ModelStats] = [:]
        for e in history.values {
            // "models/gemini-3.6-flash" and "gemini-3.6-flash" are the same model.
            let name = e.model.replacingOccurrences(of: "models/", with: "")
            var s = dict[name] ?? ModelStats(model: name)
            s.total += 1
            if e.ok { s.ok += 1; s.seconds += e.seconds; s.outputTokens += e.outputTokens }
            if e.status == 429 { s.rateLimited += 1 }
            dict[name] = s
        }
        return dict.values.sorted { $0.total > $1.total }
    }
}

/// Record a log entry from any thread; returns its id.
func logRequest(_ entry: LogEntry) async -> UUID {
    await MainActor.run { RequestLog.shared.add(entry) }
    return entry.id
}

/// What the requests in flight are doing right now, for the status line under the translation.
/// Every request adds its own line and removes only that line, so parallel requests (the current
/// paragraph and the next ones) never erase each other's status.
enum RequestStatus {
    enum Kind: Equatable {
        case answer(String)   // waiting for this model's answer
        case limit(String)    // waiting for this model's per-minute limit
    }

    struct Item: Identifiable, Equatable {
        let id: UUID
        let kind: Kind
        let since: Date
        let until: Date
    }

    static func begin(_ kind: Kind, until: Date) async -> UUID {
        let item = Item(id: UUID(), kind: kind, since: Date(), until: until)
        await MainActor.run { RequestLog.shared.active.append(item) }
        return item.id
    }

    static func end(_ id: UUID) {
        Task { @MainActor in
            RequestLog.shared.active.removeAll { $0.id == id }
            RequestLog.shared.cancels[id] = nil
        }
    }

    /// How to stop the request behind a waiting line (set while its answer is awaited).
    static func setCancel(_ id: UUID, _ cancel: @escaping @Sendable () -> Void) async {
        await MainActor.run { RequestLog.shared.cancels[id] = cancel }
    }

    /// "Не ждать": stop waiting for this model; the request goes on to the next model in the queue.
    @MainActor
    static func skip(_ id: UUID) {
        RequestLog.shared.skipped.insert(id)
        RequestLog.shared.cancels[id]?()
    }

    static func wasSkipped(_ id: UUID) async -> Bool {
        await MainActor.run { RequestLog.shared.skipped.remove(id) != nil }
    }
}

/// Things learned about models while talking to them, kept between launches.
enum ModelQuirks {
    private static let noEffortKey = "modelsWithoutReasoningEffort"

    static func acceptsEffort(_ model: String) -> Bool {
        !(UserDefaults.standard.stringArray(forKey: noEffortKey) ?? []).contains(model)
    }

    static func rememberNoEffort(_ model: String) {
        var list = UserDefaults.standard.stringArray(forKey: noEffortKey) ?? []
        guard !list.contains(model) else { return }
        list.append(model)
        UserDefaults.standard.set(list, forKey: noEffortKey)
    }
}

func logProblem(_ id: UUID, _ problem: String) async {
    await MainActor.run { RequestLog.shared.markProblem(id, problem) }
}
