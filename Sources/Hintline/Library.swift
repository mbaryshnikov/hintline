import SwiftUI
import HintCardsCore
import AppKit
import PDFKit
import CryptoKit

/// A book that was opened in the reader before.
struct LibraryItem: Identifiable, Codable, Hashable {
    var path: String
    var title: String
    var lastOpened = Date()
    var lastPage = 0
    /// Paragraph the reader was at in paragraph mode (optional, so older library files still load).
    var lastBlock: Int?
    var pageCount = 0
    var sourceLang = ""
    var targetLang = ""
    /// Pages whose every chunk has a translation (in the cache).
    var translatedPages: [Int] = []
    /// Page shown as the book's picture in the library (nil: the first page).
    var coverPage: Int?

    var id: String { path }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

/// List of opened books with their reading position and languages,
/// stored in ~/Library/Application Support/Hintline/library.json.
/// Translations themselves live in the shared translation cache, so every book
/// opens with what was already translated.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var items: [LibraryItem] = []
    @Published var search = ""

    private let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file),
           let list = try? decoder.decode([LibraryItem].self, from: data) {
            items = list
        } else {
            // First start with the library: take over the last book and the old per-file page memory.
            let pages = UserDefaults.standard.dictionary(forKey: Defaults.lastPages) as? [String: Int] ?? [:]
            items = pages.keys.sorted().map { path in
                LibraryItem(path: path,
                            title: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                            lastPage: pages[path] ?? 0)
            }
        }
    }

    var visible: [LibraryItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    func item(_ path: String) -> LibraryItem? { items.first { $0.path == path } }

    /// Called when a book is opened.
    func opened(_ url: URL, pageCount: Int, title: String) {
        let path = url.path
        if let i = items.firstIndex(where: { $0.path == path }) {
            items[i].lastOpened = Date()
            items[i].pageCount = pageCount
            items[i].title = title
        } else {
            items.append(LibraryItem(path: path, title: title, pageCount: pageCount))   // a new book: end of the shelf
        }
        // opening a book does not move it: books stay where they are
        save()
    }

    func update(_ path: String, _ change: (inout LibraryItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.path == path }) else { return }
        change(&items[i])
        save()
    }

    func markTranslated(_ path: String, page: Int) {
        update(path) { item in
            if !item.translatedPages.contains(page) { item.translatedPages.append(page) }
        }
    }

    func remove(_ path: String) {
        items.removeAll { $0.path == path }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(items) { try? data.write(to: file, options: .atomic) }
    }
}

/// Sidebar with the books opened before: click to switch, the reader continues where you stopped.
@MainActor
struct LibraryView: View {
    @EnvironmentObject private var model: ReaderModel
    @ObservedObject private var library = LibraryStore.shared
    /// Off (default): the library is a shelf of covers; on: cover, title and details in a list.
    @AppStorage("library.showDetails") private var showDetails = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("common.library")).font(.headline)
                Spacer()
                Button {
                    model.showImporter = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help(HotKeys.shared.withCurrentKeys(L("library.open_another_pdf_o")))
                .accessibilityLabel(L("common.open_pdf"))
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            TextField(L("library.search_books"), text: $library.search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            Divider()
            if library.items.isEmpty {
                Text(L("library.books_you_have_opened_will"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
                Spacer()
            } else {
                if showDetails {
                    List {
                        ForEach(library.visible) { item in
                            row(item)
                                .contentShape(Rectangle())
                                .onTapGesture { open(item) }
                                // VoiceOver and keyboard (Full Keyboard Access): the row is a button that opens the book
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { open(item) }
                                .contextMenu { menu(item) }
                        }
                    }
                    .listStyle(.sidebar)
                } else {
                    // a shelf: covers only, the title as a tooltip and for VoiceOver
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 140), spacing: 12)], spacing: 14) {
                            ForEach(library.visible) { item in
                                shelfItem(item)
                                    .contentShape(Rectangle())
                                    .onTapGesture { open(item) }
                                    .help(ReaderModel.cleanTitle(item.title) + "\n" + metaLine(item))
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(ReaderModel.cleanTitle(item.title))
                                    .accessibilityValue(metaLine(item))
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { open(item) }
                                    .contextMenu { menu(item) }
                            }
                        }
                        .padding(12)
                    }
                }
            }
        }
        .frame(minWidth: 220, idealWidth: 260)
    }

    /// "DE→RU", or "DE→DE B1" for the simplified same-language mode.
    static func langLabel(_ item: LibraryItem) -> String {
        let target = Languages.byCode(item.targetLang)
        if let level = target.level {
            let src = item.sourceLang == "auto" ? "" : item.sourceLang.uppercased()
            return "\(src)→\(src.isEmpty ? "" : src + " ")\(level)"
        }
        return "\(item.sourceLang.uppercased())→\(item.targetLang.uppercased())"
    }

    /// "сегодня 11:37", "вчера 20:05" or "08.12.26".
    static func when(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return L("library.today", time) }
        if cal.isDateInYesterday(date) { return L("library.yesterday", time) }
        return date.formatted(date: .numeric, time: .omitted)
    }

    /// "DE→RU · стр. 9/634 · абз. 3 · читали сегодня 11:37" (pages translated: the bar below)
    private func metaLine(_ item: LibraryItem) -> String {
        var parts: [String] = []
        if !item.sourceLang.isEmpty { parts.append(Self.langLabel(item)) }
        parts.append(item.pageCount > 0 ? L("library.p", item.lastPage + 1, item.pageCount) : L("common.p", item.lastPage + 1))
        if let b = item.lastBlock { parts.append(L("library.par", b + 1)) }
        if item.exists { parts.append(L("library.read_at", Self.when(item.lastOpened))) }
        return parts.joined(separator: " · ")
    }

    private func open(_ item: LibraryItem) {
        guard item.exists else {
            model.openError = L("library.file_not_found_it_may", item.path)
            return
        }
        model.open(URL(fileURLWithPath: item.path))
    }

    @ViewBuilder
    private func menu(_ item: LibraryItem) -> some View {
        Button(L("common.open")) { open(item) }
        Button(L("common.show_in_finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
        }
        .disabled(!item.exists)
        Divider()
        if model.fileURL?.path == item.path {
            Button(L("library.cover_current", model.currentPage + 1)) {
                library.update(item.path) { $0.coverPage = model.currentPage }
            }
        }
        Button(L("library.cover_choose")) { chooseCover(item) }
            .disabled(!item.exists)
        if item.coverPage != nil {
            Button(L("library.cover_first")) { library.update(item.path) { $0.coverPage = nil } }
        }
        Divider()
        Button(L("library.remove_from_library")) { library.remove(item.path) }
        Divider()
        Toggle(L("library.show_details"), isOn: $showDetails)
    }

    /// One book on the shelf: a larger cover, the current book outlined, a pause sign when translation stops.
    private func shelfItem(_ item: LibraryItem) -> some View {
        let isCurrent = model.fileURL?.path == item.path
        return BookCover(item: item, width: 96)
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(isCurrent ? Color.yellow : Color.clear, lineWidth: 4))
            .overlay(alignment: .topTrailing) {
                if isCurrent && model.translationStopped {
                    Image(systemName: "pause.circle.fill").foregroundStyle(.white, .secondary).padding(3)
                }
            }
            .opacity(item.exists ? 1 : 0.45)
            .frame(maxWidth: .infinity)
    }

    /// "Страница для обложки…": asks for a page number of this book.
    private func chooseCover(_ item: LibraryItem) {
        let alert = NSAlert()
        alert.messageText = L("library.cover_choose_title")
        alert.informativeText = item.pageCount > 0 ? L("library.cover_choose_info", item.pageCount) : ""
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        field.stringValue = String((item.coverPage ?? 0) + 1)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: L("common.cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces)),
              n >= 1, item.pageCount == 0 || n <= item.pageCount else { return }
        library.update(item.path) { $0.coverPage = n - 1 }
    }

    private func row(_ item: LibraryItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            BookCover(item: item)
            rowText(item)
        }
    }

    private func rowText(_ item: LibraryItem) -> some View {
        let isCurrent = model.fileURL?.path == item.path
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if isCurrent && model.translationStopped {
                    Image(systemName: "pause.circle.fill")
                        .foregroundStyle(.secondary)
                        .help(L("library.translation_stopped"))
                }
                Text(ReaderModel.cleanTitle(item.title))
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .lineLimit(2)
                    .foregroundStyle(item.exists ? Color.primary : Color.secondary)
            }
            Text(metaLine(item))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if item.pageCount > 0 {
                ProgressView(value: Double(min(item.translatedPages.count, item.pageCount)),
                             total: Double(item.pageCount))
                    .scaleEffect(x: 1, y: 0.6, anchor: .center)
                    .help(L("library.pages_translated_of", item.translatedPages.count, item.pageCount))
            }
            if !item.exists {
                Text(L("library.file_not_found")).font(.caption2).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 3)
    }
}


/// The picture of a book in the library: a small image of its cover page (the first page, or the one
/// chosen in the row's menu). Made once in the background and kept in Application Support/Hintline/Covers.
@MainActor
struct BookCover: View {
    let item: LibraryItem
    var width: CGFloat = 40
    @ObservedObject private var covers = CoverStore.shared

    var body: some View {
        let page = item.coverPage ?? 0
        Group {
            if let image = covers.image(path: item.path, page: page) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: item.exists ? "book.closed" : "questionmark.folder")
                    .font(width > 60 ? .largeTitle : .title2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: width, height: width * 1.4)
        .clipShape(RoundedRectangle(cornerRadius: width > 60 ? 4 : 3))
        .overlay(RoundedRectangle(cornerRadius: width > 60 ? 4 : 3).stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
        .accessibilityHidden(true)
    }
}

@MainActor
final class CoverStore: ObservableObject {
    static let shared = CoverStore()
    @Published private var images: [String: NSImage] = [:]
    private var loading: Set<String> = []

    private let folder: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline/Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// The picture if it is ready; otherwise starts making it and returns nil (the view updates later).
    func image(path: String, page: Int) -> NSImage? {
        let key = Self.key(path, page)
        if let image = images[key] { return image }
        guard !loading.contains(key), FileManager.default.fileExists(atPath: path) else { return nil }
        loading.insert(key)
        let file = folder.appendingPathComponent(key + ".png")
        Task.detached(priority: .utility) {
            let image = NSImage(contentsOf: file) ?? Self.render(path: path, page: page, saveTo: file)
            await MainActor.run {
                self.loading.remove(key)
                if let image { self.images[key] = image }
            }
        }
        return nil
    }

    /// File name: a hash of the book's path and the page (the same book always finds its picture).
    nonisolated static func key(_ path: String, _ page: Int) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined() + "-\(page)-v2"      // v2: larger pictures for the shelf
    }

    nonisolated private static func render(path: String, page: Int, saveTo file: URL) -> NSImage? {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)),
              let p = doc.page(at: min(max(page, 0), max(doc.pageCount - 1, 0))) else { return nil }
        let image = p.thumbnail(of: CGSize(width: 300, height: 420), for: .cropBox)
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: file, options: .atomic)
        }
        return image
    }
}
