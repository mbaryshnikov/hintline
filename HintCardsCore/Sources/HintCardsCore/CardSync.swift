import Foundation

/// Two devices, one file: before every save the deck is read again from iCloud and the changes of both
/// devices are merged card by card (instead of the whole file being overwritten by an older copy).
enum DeckMerge {
    /// Merges what this device has (`mine`) with what is in the file now (`disk`).
    static func merge(mine: DeckFile, disk: DeckFile) -> DeckFile {
        var out = mine
        // deletions from both sides
        var deleted = disk.deleted ?? [:]
        for (id, at) in mine.deleted ?? [:] { deleted[id] = max(at, deleted[id] ?? .distantPast) }

        // cards: union; for the same card the newer change wins
        var byID: [String: Card] = [:]
        var order: [String] = []
        for c in disk.cards { if byID[c.id] == nil { order.append(c.id) }; byID[c.id] = c }
        for c in mine.cards {
            if let other = byID[c.id] {
                if (c.modified ?? c.created) >= (other.modified ?? other.created) { byID[c.id] = c }
            } else {
                byID[c.id] = c; order.append(c.id)
            }
        }
        // a card deleted after its last change stays deleted
        out.cards = order.compactMap { id in
            guard let c = byID[id] else { return nil }
            if let at = deleted[id], at >= (c.modified ?? c.created) { return nil }
            return c
        }
        // a deletion that was later undone (card changed after it) no longer counts
        for c in out.cards where deleted[c.id] != nil { deleted[c.id] = nil }
        out.deleted = deleted.isEmpty ? nil : deleted

        // progress: the newer change wins
        var progress = disk.progress
        for (id, p) in mine.progress {
            if let q = progress[id] {
                if stamp(p) >= stamp(q) { progress[id] = p }
            } else {
                progress[id] = p
            }
        }
        let alive = Set(out.cards.map(\.id))
        progress = progress.filter { alive.contains($0.key) }
        for id in alive where progress[id] == nil { progress[id] = CardProgress() }
        out.progress = progress

        // history: union minus answers taken back
        let undone = Set((disk.undone ?? []) + (mine.undone ?? []))
        var seen = Set<String>()
        out.history = (disk.history + mine.history)
            .filter { !undone.contains($0.key) && seen.insert($0.key).inserted }
            .sorted { $0.at < $1.at }
        out.undone = undone.isEmpty ? nil : Array(undone).sorted().suffix(500).map { $0 }
        out.updated = max(mine.updated, disk.updated)
        return out
    }

    private static func stamp(_ p: CardProgress) -> Date { p.changed ?? p.lastReview ?? .distantPast }

    /// Writes `deck` as JSON, keeping fields this version does not know (from a newer app on another device).
    static func encode(_ deck: DeckFile, keepingUnknownFrom diskData: Data?) -> Data? {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(deck),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let diskData, let disk = try? JSONSerialization.jsonObject(with: diskData) as? [String: Any] {
            // top-level fields of a newer format
            let knownTop: Set<String> = ["format", "lang", "updated", "cards", "progress", "history", "deleted", "undone"]
            for (k, v) in disk where !knownTop.contains(k) && obj[k] == nil { obj[k] = v }
            // unknown fields of each card
            var diskCards: [String: [String: Any]] = [:]
            for c in disk["cards"] as? [[String: Any]] ?? [] { if let id = c["id"] as? String { diskCards[id] = c } }
            if var cards = obj["cards"] as? [[String: Any]] {
                for i in cards.indices {
                    guard let id = cards[i]["id"] as? String, let old = diskCards[id] else { continue }
                    for (k, v) in old where !Card.knownKeys.contains(k) { cards[i][k] = v }
                }
                obj["cards"] = cards
            }
        }
        return try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

/// State of a file in iCloud, for the sync badge.
public enum SyncState: Equatable {
    case local          // the folder is not in iCloud
    case synced
    case syncing        // uploading or downloading
    case waiting        // a file is not downloaded yet; changes wait
    case failed(String)

    public var symbol: String {
        switch self {
        case .local: return "internaldrive"
        case .synced: return "checkmark.icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .waiting: return "exclamationmark.icloud"
        case .failed: return "xmark.icloud"
        }
    }

    public var text: String {
        switch self {
        case .local: return L("sync.local")
        case .synced: return L("sync.synced")
        case .syncing: return L("sync.syncing")
        case .waiting: return L("sync.waiting")
        case .failed(let why): return L("sync.failed", why)
        }
    }
}

enum CloudFile {
    /// Is the file present and readable on this device (not an iCloud placeholder)?
    static func isAvailable(_ url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let v = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
            if let status = v?.ubiquitousItemDownloadingStatus, status == .notDownloaded { return false }
            return true
        }
        return false
    }

    /// The file exists somewhere (here or as a placeholder of a file in iCloud).
    static func exists(_ url: URL) -> Bool {
        let placeholder = url.deletingLastPathComponent()
            .appendingPathComponent("." + url.lastPathComponent + ".icloud")
        let fm = FileManager.default
        return fm.fileExists(atPath: url.path) || fm.fileExists(atPath: placeholder.path)
    }

    static func startDownload(_ url: URL) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// Upload / download state of one file.
    static func state(_ url: URL) -> SyncState {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey,
                                         .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey,
                                         .ubiquitousItemUploadingErrorKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return exists(url) ? .waiting : .synced }
        guard v.isUbiquitousItem == true else { return .local }
        if let err = v.ubiquitousItemUploadingError { return .failed(err.localizedDescription) }
        if v.ubiquitousItemDownloadingStatus == .notDownloaded { return .waiting }
        if v.ubiquitousItemIsUploading == true || v.ubiquitousItemIsDownloading == true || v.ubiquitousItemIsUploaded == false {
            return .syncing
        }
        return .synced
    }
}
