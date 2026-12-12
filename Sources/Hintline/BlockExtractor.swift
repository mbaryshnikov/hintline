import Foundation
import PDFKit
import AppKit

/// A piece of a block on one PDF page (character range in `PDFPage.string`), used for highlighting.
struct BlockPart: Hashable {
    let page: Int
    let range: NSRange
}

/// A paragraph (or a few short ones) of the book, independent of page breaks.
struct TextBlock: Identifiable, Hashable {
    let id: Int
    let text: String
    let parts: [BlockPart]
    /// Technical books: the section heading just before this paragraph ("1.5 Ein künstliches …"),
    /// shown above it in the pane and never sent for translation as part of the paragraph.
    var heading: String? = nil
    var firstPage: Int { parts.first?.page ?? 0 }
}

/// Reads the whole PDF into a continuous list of paragraphs, joining paragraphs that a page break cut
/// in two, and remembers where every paragraph lies on the pages (for highlighting and clicking).
///
/// Technical books (figure captions or code listings found) are read by their layout too:
/// code (monospaced lines) and labels inside figures stay in the PDF only, running heads, page numbers
/// and watermarks are left out, headings go above the paragraph, captions are blocks of their own.
/// Fiction is read exactly as before (the same paragraphs, so saved translations stay valid).
enum BlockExtractor {

    private struct Line {
        let page: Int
        let range: NSRange
        let text: String
        /// Font size of the line's first letter (0 when unknown).
        var size: CGFloat = 0
        /// Vertical position on the page: 0 bottom … 1 top of the crop box (outside: < 0 or > 1).
        var y: CGFloat = 0.5
        /// All letters have (nearly) the same width: program code.
        var mono = false
    }

    private enum Kind { case text, heading, caption, skip }

    /// Builds the blocks. `target` is the preferred block length: short paragraphs (dialogue) are
    /// grouped up to it, very long ones are split at a sentence end after about twice that size.
    /// `progress` is called on the main actor with 0…1.
    @MainActor
    static func blocks(of doc: PDFDocument, target: Int,
                       progress: @escaping (Double) -> Void) async -> [TextBlock] {
        // 1. Lines of every page with their ranges, size, position and whether they look like code.
        var pagesLines: [[Line]] = []
        for p in 0..<doc.pageCount {
            if p % 25 == 0 {
                progress(Double(p) / Double(max(doc.pageCount, 1)) * 0.8)
                await Task.yield()
                if Task.isCancelled { return [] }
            }
            guard let page = doc.page(at: p), let str = page.string else { pagesLines.append([]); continue }
            let ns = str as NSString
            let attr = page.attributedString
            // a few PDFs give an attributed string of another length: then sizes are not trusted
            let sizesOK = attr?.length == ns.length
            let box = page.bounds(for: .cropBox)
            var lines: [Line] = []
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { sub, range, _, _ in
                let text = (sub ?? "").trimmingCharacters(in: .whitespaces)
                var line = Line(page: p, range: range, text: text)
                if !text.isEmpty {
                    // the size most letters of the line have (a bullet "•" or an initial is set larger)
                    if sizesOK, let attr {
                        var bySize: [CGFloat: Int] = [:]
                        attr.enumerateAttribute(.font, in: range, options: []) { value, r, _ in
                            if let font = value as? NSFont { bySize[font.pointSize, default: 0] += r.length }
                        }
                        line.size = bySize.max { $0.value < $1.value }?.key ?? 0
                    }
                    if let b = page.selection(for: range)?.bounds(for: page), box.height > 0 {
                        line.y = (b.midY - box.minY) / box.height
                    }
                    line.mono = isMonospaced(page, ns, range)
                }
                lines.append(line)
            }
            pagesLines.append(lines)
        }

        var all = pagesLines.flatMap { $0 }
        // up to three short code lines between code lines ("x = 1", "weights.append(w)") are code too,
        // even if too short to measure: same size as the code around them
        var i = 0
        while i < all.count {
            guard all[i].mono else { i += 1; continue }
            var j = i + 1
            while j < all.count, !all[j].mono, j - i <= 4 { j += 1 }
            if j < all.count, all[j].mono, j - i > 1, j - i <= 4,
               (i + 1..<j).allSatisfy({ !all[$0].text.isEmpty && abs(all[$0].size - all[i].size) < 0.3 }) {
                for k in (i + 1)..<j { all[k].mono = true }
            }
            i = j
        }
        // the first or last line of a listing that could not be measured ('print("{}\t{}…")'): next to code,
        // in the code's size (not the body's) and with the signs of code in it
        let codeSigns = CharacterSet(charactersIn: "(){}[]=_#\\\"'")
        for i in all.indices where !all[i].mono && !all[i].text.isEmpty
            && all[i].text.rangeOfCharacter(from: codeSigns) != nil
            && !isCaption(all[i].text) && !".!?…".contains(all[i].text.last ?? " ") {
            let near = [i - 1, i + 1].filter { all.indices.contains($0) && all[$0].mono }
            if let n = near.first, abs(all[i].size - all[n].size) < 0.3 { all[i].mono = true }
        }
        let profile = Profile(all, pageCount: pagesLines.count)

        // 2. Running headers / footers: the same first or last line on many pages (as before) —
        //    and, in technical books, lines repeated at the same height or across the whole book.
        var edgeCount: [String: Int] = [:]
        for lines in pagesLines {
            let nonEmpty = lines.filter { !$0.text.isEmpty }
            for l in [nonEmpty.first, nonEmpty.last].compactMap({ $0 }) {
                edgeCount[normalizeEdge(l.text), default: 0] += 1
            }
        }
        let threshold = max(3, Int(Double(pagesLines.count) * 0.2))
        let headers = Set(edgeCount.filter { $0.value >= threshold && !$0.key.isEmpty }.map(\.key))
        let repeated = profile.technical ? furniture(pagesLines, profile: profile) : []

        func kind(_ l: Line) -> Kind {
            guard profile.technical else { return .text }
            if l.y > 1.0 || l.y < 0 { return .skip }                       // outside the visible page
            if repeated.contains(furnitureKey(l)) || repeated.contains(normalizeEdge(l.text)) { return .skip }
            if l.mono && l.text.count >= 2 { return .skip }                // program code: only in the PDF
            if isCaption(l.text) { return .caption }
            if profile.isHeading(l) { return .heading }
            if profile.isFigureLabel(l) { return .skip }                   // labels inside a drawing
            return .text
        }

        let lengths = all.map(\.text.count).filter { $0 >= 25 }.sorted()
        let median = lengths.isEmpty ? 60 : lengths[lengths.count / 2]

        // 3. Paragraphs across page breaks.
        struct Para { var text: String; var parts: [BlockPart]; var heading: String?; var alone: Bool }
        var paragraphs: [Para] = []
        var text = ""
        var parts: [BlockPart] = []
        var heading = ""            // heading lines waiting for the next paragraph
        var caption = false         // the paragraph being collected is a figure caption

        func flush() {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty {
                let h = heading.trimmingCharacters(in: .whitespaces)
                paragraphs.append(Para(text: t, parts: parts, heading: (h.isEmpty || caption) ? nil : h, alone: caption))
                if !caption { heading = "" }
            }
            text = ""
            parts = []
            caption = false
        }

        func addPart(_ line: Line) {
            if let last = parts.last, last.page == line.page {
                parts[parts.count - 1] = BlockPart(page: line.page, range: NSUnionRange(last.range, line.range))
            } else {
                parts.append(BlockPart(page: line.page, range: line.range))
            }
        }

        var previousKind = Kind.text
        for line in all {
            let t = line.text
            if t.isEmpty { if !caption { flush() }; continue }
            if TextExtractor.isNoise(t) || headers.contains(normalizeEdge(t)) { continue }
            let k = kind(line)
            switch k {
            case .skip:
                // code or a drawing ends the paragraph before it (it never runs on around them)
                if previousKind != .skip { flush() }
                previousKind = k
                continue
            case .heading:
                if previousKind != .heading { flush(); heading = "" }
                heading = join(heading, t)
                previousKind = k
                continue
            case .caption:
                flush()
                caption = true
            case .text:
                // a caption runs over its lines until a paragraph of the body starts
                if caption, previousKind != .caption || profile.isBody(line) { flush() }
            }
            previousKind = caption ? .caption : .text
            if TextExtractor.isSceneBreak(t) { flush(); continue }
            if !text.isEmpty, TextExtractor.endsSentence(text), TextExtractor.startsDialogue(t) { flush() }

            text = join(text, t)
            addPart(line)

            if caption { continue }
            let isShort = Double(t.count) < Double(median) * 0.75
            if isShort && TextExtractor.endsSentence(t) { flush(); continue }
            // A very long paragraph is split after a full sentence, so a block stays digestible.
            if text.count >= target * 2 && TextExtractor.endsSentence(t) { flush() }
        }
        flush()
        progress(0.9)

        // 4. Group short paragraphs (dialogue lines) into one block up to the target length.
        //    A heading starts a new block; a caption is always a block of its own.
        var blocks: [TextBlock] = []
        var bText = ""
        var bParts: [BlockPart] = []
        var bHeading: String?
        var bAlone = false
        func flushBlock() {
            if !bText.isEmpty { blocks.append(TextBlock(id: blocks.count, text: bText, parts: bParts, heading: bHeading)) }
            bText = ""
            bParts = []
            bHeading = nil
            bAlone = false
        }
        for p in paragraphs {
            if bText.isEmpty {
                bText = p.text; bParts = p.parts; bHeading = p.heading; bAlone = p.alone
            } else if !bAlone, !p.alone, p.heading == nil,
                      bText.count + p.text.count + 1 <= target && (bText.count < target / 2 || p.text.count < target / 3) {
                bText += "\n" + p.text
                for part in p.parts {
                    if let last = bParts.last, last.page == part.page {
                        bParts[bParts.count - 1] = BlockPart(page: part.page, range: NSUnionRange(last.range, part.range))
                    } else {
                        bParts.append(part)
                    }
                }
            } else {
                flushBlock()
                bText = p.text; bParts = p.parts; bHeading = p.heading; bAlone = p.alone
            }
        }
        flushBlock()
        progress(1)
        return blocks
    }

    // MARK: Layout of the book

    /// What the body text of the book looks like, and whether it is a technical book at all.
    private struct Profile {
        /// The size most of the text is set in (by letters, lines of 25+ letters).
        let body: CGFloat
        let technical: Bool

        init(_ lines: [Line], pageCount: Int) {
            var bySize: [Int: Int] = [:]            // size in tenths of a point → letters
            for l in lines where l.size > 0 && l.text.count >= 25 { bySize[Int((l.size * 10).rounded()), default: 0] += l.text.count }
            body = CGFloat(bySize.max { $0.value < $1.value }?.key ?? 0) / 10
            let captions = lines.filter { BlockExtractor.isCaption($0.text) }.count
            let code = lines.filter(\.mono).count
            let texts = max(lines.filter { !$0.text.isEmpty }.count, 1)
            // numbered captions "Abbildung 1.2 …" (fiction has none), sizes known, and code is the exception:
            // in a typewriter-like PDF every line measures as code, and that must not hide the book
            technical = body > 0 && pageCount >= 10 && captions >= 5 && Double(code) < Double(texts) * 0.4
        }

        func isBody(_ l: Line) -> Bool { l.size > 0 && abs(l.size - body) <= body * 0.04 }

        /// Larger than the body (also small section heads: 10.2 pt over a 9.7 pt body), short, not running on.
        func isHeading(_ l: Line) -> Bool {
            l.size > body * 1.045 && l.text.count <= 120 && !l.text.hasSuffix(",")
        }

        /// Short words in another size than the body that do not form a sentence: "Königinnen", "in mm".
        func isFigureLabel(_ l: Line) -> Bool {
            guard l.size > 0, !isBody(l), l.text.count < 40, !TextExtractor.endsSentence(l.text) else { return false }
            return l.text.split(separator: " ").count <= 4
        }
    }

    /// "Abbildung 1.1 …", "Abb. 3", "Figure 2-4", "Tabelle 1.2", "Listing 4.1", "Рисунок 5".
    static func isCaption(_ s: String) -> Bool {
        s.range(of: #"^(Abbildung|Abb\.|Bild|Figure|Fig\.|Tabelle|Tab\.|Table|Listing|Example|Beispiel|Рис\.|Рисунок|Таблица|Листинг|Пример)\s*\d+([.\-–]\d+)*\b"#,
                options: .regularExpression) != nil
    }

    /// Running heads, page footers and watermarks of a technical book: the same text at the same height
    /// on several pages (at least 4 and 1.5% of them), or the same longer text on a quarter of all pages.
    private static func furniture(_ pages: [[Line]], profile: Profile) -> Set<String> {
        var atHeight: [String: Set<Int>] = [:]
        var anywhere: [String: Set<Int>] = [:]
        for lines in pages {
            for l in lines where (!l.text.isEmpty && !profile.isBody(l)) || l.y > 0.85 || l.y < 0.15 {
                guard !l.text.isEmpty else { continue }
                atHeight[furnitureKey(l), default: []].insert(l.page)
            }
            for l in lines where l.text.count >= 12 {
                anywhere[normalizeEdge(l.text), default: []].insert(l.page)
            }
        }
        // the top line of a page (a running head with the current section) repeated on two pages
        var topLine: [String: Set<Int>] = [:]
        for lines in pages {
            if let top = lines.filter({ !$0.text.isEmpty && $0.y > 0.8 }).max(by: { $0.y < $1.y }) {
                topLine[furnitureKey(top), default: []].insert(top.page)
            }
        }
        let few = max(4, Int(Double(pages.count) * 0.015))
        var result = Set(atHeight.filter { $0.value.count >= few }.map(\.key))
        result.formUnion(topLine.filter { $0.value.count >= 2 }.map(\.key))
        result.formUnion(anywhere.filter { $0.value.count >= max(10, pages.count / 4) }.map(\.key))
        return result
    }

    /// Text without digits plus the height in 2% steps: "1 Einleitung" on top of every left page.
    private static func furnitureKey(_ l: Line) -> String {
        normalizeEdge(l.text) + "@" + String(Int((l.y * 50).rounded()))
    }

    /// Program code: every character of the line advances by the same width, as in a monospaced font.
    /// Measured on the glyph positions (distance from one character to the next, across spaces not), so it
    /// works even when PDFKit shows the font under another name; ink widths would differ ("i" vs "m").
    private static func isMonospaced(_ page: PDFPage, _ ns: NSString, _ range: NSRange) -> Bool {
        var steps: [CGFloat] = []
        var previous: CGFloat?
        var i = range.location
        let end = min(range.location + range.length, ns.length)
        while i < end && steps.count < 30 {
            let c = ns.character(at: i)
            let isSpace = c == 32 || c == 9 || c == 0xA0
            let b = page.characterBounds(at: i)
            if isSpace {
                previous = nil              // spaces may be set wider ("Prop-Monospaced" fonts): not measured
            } else if b.width > 0 || b.height > 0 {
                if let p = previous {
                    let d = b.minX - p
                    if d > 0 { steps.append(d) } else { steps.removeAll() }     // a jump back: next line part
                }
                previous = b.minX
            }
            i += 1
        }
        if evenWords(page, ns, range) { return true }
        guard steps.count >= 6 else { return false }
        let sorted = steps.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return false }
        // nearly every step equals the median (a few may differ: tabs, kerning of quotes)
        let even = steps.filter { abs($0 - median) <= median * 0.08 }.count
        return Double(even) >= Double(steps.count) * 0.85
    }

    /// Second measure, robust to glyph side bearings: the average step inside each word (first to last
    /// letter). In a monospaced font every word gives the same step; in a book font "ill" and "mm" differ.
    private static func evenWords(_ page: PDFPage, _ ns: NSString, _ range: NSRange) -> Bool {
        var steps: [CGFloat] = []
        var start: (index: Int, x: CGFloat)?
        var last: (index: Int, x: CGFloat)?
        func close() {
            if let s = start, let l = last, l.index - s.index >= 3, l.x > s.x {
                steps.append((l.x - s.x) / CGFloat(l.index - s.index))
            }
            start = nil; last = nil
        }
        let end = min(range.location + range.length, ns.length)
        var i = range.location
        while i < end {
            let c = ns.character(at: i)
            if c == 32 || c == 9 || c == 0xA0 { close() } else {
                let b = page.characterBounds(at: i)
                if b.width > 0 || b.height > 0 {
                    if start == nil { start = (i, b.minX) }
                    last = (i, b.minX)
                }
            }
            i += 1
        }
        close()
        guard steps.count >= 3, let lo = steps.min(), let hi = steps.max(), lo > 0 else { return false }
        return hi / lo <= 1.06
    }

    private static func normalizeEdge(_ s: String) -> String {
        // Page numbers inside running heads differ from page to page: ignore digits.
        s.lowercased().filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces)
    }

    private static func join(_ a: String, _ b: String) -> String {
        guard !a.isEmpty else { return b }
        if a.hasSuffix("-"), a.count > 1, a.dropLast().last?.isLetter == true, let first = b.first {
            return first.isLowercase ? String(a.dropLast()) + b : a + b
        }
        return a + " " + b
    }
}
