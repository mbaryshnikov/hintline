import Foundation
import PDFKit
import NaturalLanguage
import Vision

/// Turns one PDF page into reading chunks (roughly paragraph-sized pieces of text).
enum TextExtractor {

    /// Text of the page: the PDF text layer, or Vision OCR when the page is a scan.
    static func rawText(of page: PDFPage, ocrLanguage: String?) async -> (text: String, usedOCR: Bool) {
        let layer = page.string ?? ""
        if layer.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 {
            return (layer, false)
        }
        guard let image = render(page) else { return (layer, false) }
        var text = await ocr(image, languages: ocrLanguage.map { [$0] } ?? [])
        if text.isEmpty, ocrLanguage != nil {
            text = await ocr(image, languages: [])   // language not supported → try default
        }
        return (text.isEmpty ? layer : text, !text.isEmpty)
    }

    static func chunks(from raw: String, targetLength: Int) -> [String] {
        let paras = paragraphs(from: raw)
        return group(paras, target: max(200, targetLength), maxLength: max(400, targetLength * 2))
    }

    // MARK: - Paragraph reconstruction

    static func paragraphs(from raw: String) -> [String] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00AD}", with: "")      // soft hyphen
        let lines = normalized
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        // Typical full line length, used to recognise the short last line of a paragraph.
        let lengths = lines.map(\.count).filter { $0 >= 25 }.sorted()
        let median = lengths.isEmpty ? 60 : lengths[lengths.count / 2]

        var result: [String] = []
        var current = ""

        func flush() {
            let p = current.trimmingCharacters(in: .whitespaces)
            if !p.isEmpty { result.append(p) }
            current = ""
        }

        for (i, line) in lines.enumerated() {
            if line.isEmpty { flush(); continue }
            if isNoise(line) { continue }
            if isSceneBreak(line) { flush(); continue }

            // Dialogue line that starts after a finished sentence → new paragraph.
            if !current.isEmpty, endsSentence(current), startsDialogue(line) { flush() }

            current = join(current, line)

            let next = i + 1 < lines.count ? lines[i + 1] : ""
            let isShort = Double(line.count) < Double(median) * 0.75
            if isShort && endsSentence(line) && !next.isEmpty { flush() }
        }
        flush()
        return result
    }

    private static func join(_ a: String, _ b: String) -> String {
        guard !a.isEmpty else { return b }
        if a.hasSuffix("-"), a.count > 1, a.dropLast().last?.isLetter == true, let first = b.first {
            // "Sicher-" + "heit" → "Sicherheit";  "Sicherheits-" + "Amt" → "Sicherheits-Amt"
            return first.isLowercase ? String(a.dropLast()) + b : a + b
        }
        return a + " " + b
    }

    static func endsSentence(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        return ".!?…:»«\"“”)–—".contains(last)
    }

    static func startsDialogue(_ s: String) -> Bool {
        guard let first = s.first else { return false }
        return "»„\"“–—".contains(first)
    }

    static func isNoise(_ s: String) -> Bool {
        // Bare page numbers.
        s.allSatisfy { $0.isNumber || $0 == " " }
    }

    static func isSceneBreak(_ s: String) -> Bool {
        let t = s.replacingOccurrences(of: " ", with: "")
        return !t.isEmpty && t.allSatisfy { "*#~•·-".contains($0) }
    }

    // MARK: - Grouping into chunks

    private static func group(_ paras: [String], target: Int, maxLength: Int) -> [String] {
        var out: [String] = []
        var buffer = ""

        func flush() {
            if !buffer.isEmpty { out.append(buffer) }
            buffer = ""
        }

        for p in paras {
            if p.count > maxLength {
                flush()
                out.append(contentsOf: splitBySentences(p, target: target))
            } else if buffer.isEmpty {
                buffer = p
            } else if buffer.count + p.count + 1 <= target {
                buffer += "\n" + p      // short paragraphs (dialogue) go together
            } else {
                flush()
                buffer = p
            }
        }
        flush()
        return out
    }

    private static func splitBySentences(_ text: String, target: Int) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            sentences.append(String(text[range]).trimmingCharacters(in: .whitespaces))
            return true
        }
        var out: [String] = []
        var buffer = ""
        for s in sentences where !s.isEmpty {
            if buffer.isEmpty {
                buffer = s
            } else if buffer.count + s.count + 1 <= target {
                buffer += " " + s
            } else {
                out.append(buffer)
                buffer = s
            }
        }
        if !buffer.isEmpty { out.append(buffer) }
        return out
    }

    // MARK: - OCR for scanned pages

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        // a page of absurd size must not eat the memory: at most about 3000 px on the long side
        let scale = min(2.5, 3000 / max(bounds.width, bounds.height))
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func ocr(_ image: CGImage, languages: [String]) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                if !languages.isEmpty { request.recognitionLanguages = languages }
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try? handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }
}
