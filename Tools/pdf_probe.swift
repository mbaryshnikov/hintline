// Checks what PDFKit tells about a PDF's lines: font, size and position (for telling code, headings,
// running heads and captions apart). Prints statistics and the first 30 characters of a line only.
// Usage: swift Tools/pdf_probe.swift book.pdf 24 25
import Foundation
import PDFKit
import AppKit

let args = CommandLine.arguments
guard args.count >= 2, let doc = PDFDocument(url: URL(fileURLWithPath: args[1])) else {
    print("usage: swift Tools/pdf_probe.swift book.pdf [page index …]"); exit(1)
}
let pages = args.count > 2 ? args.dropFirst(2).compactMap { Int($0) } : [0, 1]
print("pages:", doc.pageCount)
for p in pages {
    guard let page = doc.page(at: p), let attr = page.attributedString, let str = page.string else { continue }
    let box = page.bounds(for: .cropBox)
    print("=== page index \(p)  height \(Int(box.height))  string \(str.count) attr \(attr.length)")
    guard let lines = page.selection(for: box)?.selectionsByLine() else { continue }
    for line in lines {
        guard let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
        let b = line.bounds(for: page)
        // font of the first character of this line in the attributed string
        var fontName = "?", size: CGFloat = 0
        let r = (attr.string as NSString).range(of: text)
        if r.location != NSNotFound, let f = attr.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont {
            fontName = f.fontName; size = f.pointSize
        }
        let shown = text.contains("Exemplar") ? "[watermark]" : String(text.prefix(30))
        print(String(format: "y=%4.0f%% x=%4.0f h=%4.1f ", b.minY / box.height * 100, b.minX, b.height),
              fontName.padding(toLength: 34, withPad: " ", startingAt: 0), String(format: "%5.1f", size), "|", shown)
    }
}
