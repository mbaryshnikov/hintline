import SwiftUI
import HintCardsCore
import AppKit

/// Window with every request to the model: what was sent, what came back, and per-model statistics.
@MainActor
struct LogView: View {
    @ObservedObject private var log = RequestLog.shared
    /// Inside the settings window: narrower columns, no window minimum.
    var embedded = false
    /// "all" · "today" · "errors" · "429" (kept between openings, like the summary being open)
    @AppStorage("log.filter") private var filter = "all"
    @AppStorage("log.summaryOpen") private var summaryOpen = false

    private var shown: [LogEntry] {
        switch filter {
        case "today": return log.entries.filter { Calendar.current.isDateInToday($0.date) }
        case "errors": return log.entries.filter { !$0.ok }
        case "429": return log.entries.filter { $0.status == 429 }
        default: return log.entries
        }
    }

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm:ss"
        return f
    }()

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            // the summary is folded by default: the list of requests is what people come for
            DisclosureGroup(isExpanded: $summaryOpen) { stats.padding(.top, 6) } label: {
                Text(log.firstDate.map { L("log.summary_by_model_all_time", Self.dayFormat.string(from: $0)) }
                     ?? L("log.summary_by_model_all_time_2")).font(.headline)
            }
            .padding(12)
            Divider()
            Picker("", selection: $filter) {
                Text(L("log.filter_all")).tag("all")
                Text(L("log.filter_today")).tag("today")
                Text(L("log.filter_errors")).tag("errors")
                Text("429").tag("429")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(8)
            HSplitView {
                List(selection: $log.selected) {
                    if shown.isEmpty {
                        Text(L("log.filter_nothing")).foregroundStyle(.secondary)
                    }
                    ForEach(shown) { entry in
                        row(entry).tag(entry.id)
                    }
                }
                .frame(minWidth: embedded ? 240 : 320, idealWidth: embedded ? 280 : 380)

                detail
                    .frame(minWidth: embedded ? 340 : 420)
            }
            Divider()
            HStack {
                Text(L("log.total_the_list_shows_the", log.sizeDescription, log.entries.count))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("log.log_files_in_finder")) { log.revealInFinder() }
                Button(L("common.clear_log")) { log.confirmAndClear() }
            }
            .padding(8)
        }
        .frame(minWidth: embedded ? 600 : 900, minHeight: embedded ? 400 : 520)
    }

    // MARK: Statistics per model

    private var stats: some View {
        let rows = log.stats
        return VStack(alignment: .leading, spacing: 6) {
            if rows.isEmpty {
                Text(L("log.no_requests_yet")).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                    GridRow {
                        Text(L("common.model")); Text(L("log.requests")); Text(L("log.succeeded")); Text("429"); Text(L("log.avg_time")); Text(L("log.output_tokens"))
                    }
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    ForEach(rows) { s in
                        GridRow {
                            Text(s.model).lineLimit(1)
                            Text("\(s.total)")
                            Text("\(s.ok)").foregroundStyle(s.ok == 0 ? Color.red : Color.primary)
                            Text("\(s.rateLimited)").foregroundStyle(s.rateLimited > 0 ? Color.orange : Color.primary)
                            Text(s.ok > 0 ? String(format: L("log.s"), s.avgSeconds) : "—")
                            Text(s.ok > 0 ? L("log.per_answer", s.outputTokens / max(s.ok, 1)) : "—")
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: List row

    private func row(_ e: LogEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon(e))
                .foregroundStyle(color(e))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(Self.timeFormat.string(from: e.date)).monospacedDigit()
                    Text(e.model).bold().lineLimit(1)
                }
                Text(summary(e))
                    .font(.caption).foregroundStyle(.secondary)
                if let p = e.problem {
                    Text(p).font(.caption).foregroundStyle(color(e)).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func icon(_ e: LogEntry) -> String {
        if e.ok { return "checkmark.circle.fill" }
        if e.status == 429 { return "hourglass.circle.fill" }
        return "xmark.octagon.fill"
    }

    private func color(_ e: LogEntry) -> Color {
        if e.ok { return .green }
        if e.status == 429 { return .orange }
        return .red
    }

    private func summary(_ e: LogEntry) -> String {
        var parts = ["HTTP \(e.status)", String(format: L("log.s"), e.seconds)]
        if let p = e.promptTokens { parts.append(L("log.in", p)) }
        if let o = e.outputTokens { parts.append(L("log.out", o)) }
        if let r = e.reasoningTokens, r > 0 { parts.append(L("log.reasoning", r)) }
        if let f = e.finishReason { parts.append("finish: \(f)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let id = log.selected, let e = log.entries.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(e.model) — \(summary(e))").font(.headline).textSelection(.enabled)
                    Text(e.url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if let p = e.problem {
                        Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(color(e))
                    }
                    block(L("log.request_what_was_sent"), e.requestBody)
                    block(L("log.server_response_as_received"), e.responseBody.isEmpty ? L("log.empty") : e.responseBody)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text(L("log.select_a_request_on_the"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.bold())
                Spacer()
                Button(L("log.copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .controlSize(.small)
            }
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        }
    }
}

/// The log window, created with AppKit (no SwiftUI environment values needed).
@MainActor
enum LogWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: LogView()))
            w.title = L("common.request_log")
            w.setContentSize(NSSize(width: 1050, height: 680))
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameUsingName("HintlineLogWindow")
            w.setFrameAutosaveName("HintlineLogWindow")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Menu / toolbar button that opens the log window.
@MainActor
struct OpenLogButton: View {
    var body: some View {
        Button {
            LogWindow.show()
        } label: {
            Label(L("common.request_log"), systemImage: "list.bullet.rectangle")
        }
        .hotKey(.log)
        .help(L("log.what_was_sent_to_the", HotKeys.shared.display(.log)))
    }
}

/// Toolbar indicator: which model answered last (green ok · orange 429 · red error), or the chosen one.
/// A click opens the request log.
@MainActor
struct ModelIndicator: View {
    @ObservedObject private var log = RequestLog.shared
    @AppStorage(Defaults.backend) private var backend = BackendKind.openAI.rawValue
    @AppStorage(Defaults.openAIModel) private var openAIModel = Defaults.defaultOpenAIModel
    @AppStorage(Defaults.ollamaModel) private var ollamaModel = Defaults.defaultOllamaModel

    private var recent: LogEntry? {
        guard let e = log.entries.first, Date().timeIntervalSince(e.date) < 15 * 60 else { return nil }
        return e
    }

    private static func short(_ name: String) -> String {
        var n = name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
        if let hash = n.lastIndex(of: "#") { n = String(n[n.index(after: hash)...]) }   // "url#model" of a further service
        return n
    }

    var body: some View {
        let chosen = BackendKind(rawValue: backend) == .ollama ? ollamaModel : openAIModel
        let name = Self.short(recent?.model ?? chosen)
        let color: Color = recent.map { $0.ok ? .green : ($0.status == 429 ? .orange : .red) } ?? .secondary
        Button { LogWindow.show() } label: {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(name).font(.caption).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: 170)
        }
        .help(recent == nil ? L("toolbar.model_chosen", name)
              : L("toolbar.model_last", name, recent?.ok == true ? "OK" : "HTTP \(recent?.status ?? 0)"))
        .accessibilityLabel(L("toolbar.model_chosen", name))
    }
}
