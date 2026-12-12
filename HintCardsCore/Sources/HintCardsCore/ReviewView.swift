import SwiftUI

/// One study session in one language.
@MainActor
public final class ReviewSession: ObservableObject {
    let store: CardStore
    let lang: String
    @Published var queue: [Card] = []
    @Published var showingAnswer = false
    @Published var finished = false
    @Published var doneCount = 0
    private var shownAt = Date()

    init(store: CardStore, lang: String) {
        self.store = store
        self.lang = lang
        refill()
    }

    var current: Card? { queue.first }

    /// Takes the latest version of the queued cards (after editing); deleted ones leave the queue.
    func refreshCards() {
        let fresh = queue.compactMap { store.card($0.id) }
        if fresh != queue { queue = fresh }
        if queue.isEmpty { refill() }
    }

    func refill(includeSoon: Bool = false) {
        var q = store.queue(for: lang, now: includeSoon ? Date().addingTimeInterval(20 * 60) : Date())
        // keep the order stable and avoid showing the card that was just answered first, if possible
        if q.count > 1, let last = lastAnswered, q.first?.id == last { q.append(q.removeFirst()) }
        queue = q
        finished = q.isEmpty
        showingAnswer = false
        shownAt = Date()
    }

    private var lastAnswered: String?

    var recognize: Bool { store.direction == "recognize" }

    func reveal() {
        guard let card = current, !showingAnswer else { return }
        showingAnswer = true
        if !recognize, store.autoplay {
            play(card, example: false)
        }
    }

    /// In "word → meaning" the word is heard when the card appears.
    func cardShown() {
        guard recognize, let card = current,
              store.autoplay else { return }
        play(card, example: false)
    }

    func rate(_ g: Int) {
        guard let card = current, showingAnswer else { return }
        let ms = Int(Date().timeIntervalSince(shownAt) * 1000)
        store.answer(card, rating: g, milliseconds: min(ms, 120_000))
        lastAnswered = card.id
        doneCount += 1
        queue.removeFirst()
        if queue.isEmpty { refill() }
        showingAnswer = false
        shownAt = Date()
        CardAudio.shared.stop()
    }

    func undo() {
        guard let card = store.undoLastAnswer() else { return }
        queue.removeAll { $0.id == card.id }
        queue.insert(card, at: 0)
        doneCount = max(0, doneCount - 1)
        finished = false
        showingAnswer = true
    }

    func play(_ card: Card, example: Bool) {
        let file = store.url(forRelative: example ? card.exampleAudio : card.audio)
        CardAudio.shared.play(file: file, fallbackText: example ? card.shortExample : card.headword, lang: card.lang)
    }

    var soonCount: Int {
        let soon = Date().addingTimeInterval(20 * 60)
        guard let deck = store.decks[lang] else { return 0 }
        return deck.progress.values.filter { ($0.state == .learning || $0.state == .relearning) && $0.due <= soon }.count
    }
}

struct ReviewView: View {
    @ObservedObject var session: ReviewSession
    @ObservedObject var store: CardStore
    var onEdit: (Card) -> Void = { _ in }
    /// "Закончить": back to the overview (the session can be left at any moment).
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let card = session.current, !session.finished {
                ScrollView {
                    VStack(spacing: 18) {
                        front(card)
                            .accessibilitySortPriority(2)      // VoiceOver: the question first, then the answer
                        if session.showingAnswer {
                            Divider().padding(.horizontal, 40)
                            back(card)
                                .accessibilitySortPriority(1)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    // a tap anywhere on the card shows the answer (buttons inside keep their own action)
                    .contentShape(Rectangle())
                    .onTapGesture { session.reveal() }
                }
                .sensoryFeedback(.selection, trigger: session.showingAnswer)
                .sensoryFeedback(.impact(weight: .light), trigger: session.doneCount)
                .onAppear { session.cardShown() }
                .onDisappear {
                    // review closed: write the answers and give the sound back
                    store.flushSaves()
                    CardAudio.shared.endSession()
                }
                .onChange(of: card.id) { session.cardShown() }
                Divider()
                controls(card)
            } else {
                finishedView
            }
        }
    }

    private var header: some View {
        HStack {
            if let onClose {
                Button { CardAudio.shared.stop(); onClose() } label: { Image(systemName: "xmark").touchTarget() }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help(L("cards.finish_session"))
                    .accessibilityLabel(L("cards.finish_session"))
            }
            Text(CardStyle.languageName(session.lang)).font(.headline)
            Spacer()
            if !session.queue.isEmpty {
                Text(L("cards.left", session.queue.count)).foregroundStyle(.secondary)
            }
            #if os(macOS)
            // on the phone this is easy to hit by accident (and it changes the Mac too): it is in Settings there
            Button {
                store.direction = store.direction == "recall" ? "recognize" : "recall"
                session.showingAnswer = false
                session.cardShown()
            } label: {
                Label(store.direction == "recall" ? "RU → \(session.lang.uppercased())" : "\(session.lang.uppercased()) → RU",
                      systemImage: "arrow.left.arrow.right")
                    .labelStyle(.titleAndIcon).font(.caption)
            }
            .buttonStyle(.bordered)
            .help(L("cards.swap_card_sides"))
            .accessibilityLabel(store.direction == "recall" ? L("cards.now_recall_the_word_swap") : L("cards.now_recognise_the_meaning_swap"))
            #endif
            if let card = session.current, !session.finished {
                Button { onEdit(card) } label: { Image(systemName: "pencil").touchTarget() }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("e", modifiers: [])
                    .help(L("editor.edit_card") + " (E)")
                    .accessibilityLabel(L("editor.edit_card"))
            }
            Button {
                session.undo()
            } label: { Image(systemName: "arrow.uturn.backward").touchTarget() }
            .buttonStyle(.borderless)
            .help(L("cards.undo_the_last_answer"))
            .accessibilityLabel(L("cards.undo_the_last_answer"))
            .disabled(session.doneCount == 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ViewBuilder
    private func front(_ card: Card) -> some View {
        if session.recognize { recognizeFront(card) } else { recallFront(card) }
    }

    @ViewBuilder
    private func back(_ card: Card) -> some View {
        if session.recognize { recognizeBack(card) } else { recallBack(card) }
    }

    /// Word → meaning: the German word with its example; the meaning is hidden.
    @ViewBuilder
    private func recognizeFront(_ card: Card) -> some View {
        if let k = CardStyle.kindTitle(card.kind) {
            Text(k.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        HStack(spacing: 12) {
            Headword(card: card)
            Button { session.play(card, example: false) } label: {
                Image(systemName: "speaker.wave.2.fill").font(.title3).touchTarget()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("cards.listen_to_the_word"))
        }
        if let ex = card.shortExample {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ex).font(.body.italic()).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { session.play(card, example: true) } label: { Image(systemName: "speaker.wave.2").touchTarget() }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("cards.listen_to_the_example"))
            }
        }
    }

    @ViewBuilder
    private func recognizeBack(_ card: Card) -> some View {
        CardPicture(url: store.url(forRelative: card.image))
        Text(card.meaning).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
        VStack(spacing: 4) {
            if let p = card.plural, !p.isEmpty { Text(L("cards.pl") + p) }
            if let f = card.forms, !f.isEmpty { Text(f) }
            if let g = card.governs, !g.isEmpty { Text(g) }
        }
        .font(.callout).foregroundStyle(.secondary)
        if let tr = card.shortExampleTranslation, !tr.isEmpty {
            Text(tr).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        details(card)
    }

    @ViewBuilder
    private func recallFront(_ card: Card) -> some View {
        if let k = CardStyle.kindTitle(card.kind) {
            Text(k.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        CardPicture(url: store.url(forRelative: card.image))
        Text(card.meaning)
            .font(.title2.weight(.semibold))
            .multilineTextAlignment(.center)
        if let cloze = card.clozeExample {
            Text(cloze).font(.body.italic()).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        if card.lang == "de", card.pos == "noun", !session.showingAnswer {
            Text("der · die · das ?").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func recallBack(_ card: Card) -> some View {
        HStack(spacing: 12) {
            Headword(card: card)
            Button { session.play(card, example: false) } label: {
                Image(systemName: "speaker.wave.2.fill").font(.title3).touchTarget()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("cards.listen_to_the_word"))
        }
        VStack(spacing: 4) {
            if let p = card.plural, !p.isEmpty { Text(L("cards.pl") + p) }
            if let f = card.forms, !f.isEmpty { Text(f) }
            if let g = card.governs, !g.isEmpty { Text(g) }
        }
        .font(.callout).foregroundStyle(.secondary)
        if let ex = card.shortExample {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ex).font(.body).multilineTextAlignment(.center)
                Button { session.play(card, example: true) } label: { Image(systemName: "speaker.wave.2").touchTarget() }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("cards.listen_to_the_example"))
            }
            if let tr = card.shortExampleTranslation, !tr.isEmpty {
                Text(tr).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        details(card)
    }

    /// Explanation, ★ and source — on the back in both directions.
    @ViewBuilder
    private func details(_ card: Card) -> some View {
        if let e = card.explanation, !e.isEmpty, e != card.meaning {
            Text(e).font(.callout).multilineTextAlignment(.leading)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.12)))
        }
        HStack(spacing: 6) {
            if card.priority == 3 { Image(systemName: "star.fill").foregroundStyle(.orange) }
            if let b = card.book, !b.isEmpty {
                Text(b + (card.page.map { L("cards.p", $0) } ?? "")).lineLimit(1)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func controls(_ card: Card) -> some View {
        if session.showingAnswer {
            let p = store.progress(card)
            HStack(spacing: 8) {
                rateButton(L("cards.again"), 1, p, .red, "1")
                rateButton(L("cards.hard"), 2, p, .orange, "2")
                rateButton(L("cards.good"), 3, p, .green, "3")
                rateButton(L("cards.easy"), 4, p, .blue, "4")
            }
            .padding(12)
        } else {
            Button {
                session.reveal()
            } label: {
                #if os(macOS)
                Text(L("cards.show_answer_space")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                #else
                Text(L("cards.show_answer")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                #endif
            }
            .buttonStyle(.borderedProminent)
            .tint(CardStyle.accent)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityHint(L("cards.ax_reveal_hint"))
            .padding(12)
        }
    }

    private func rateButton(_ title: String, _ g: Int, _ p: CardProgress, _ color: Color, _ key: Character) -> some View {
        Button {
            session.rate(g)
        } label: {
            VStack(spacing: 2) {
                #if os(macOS)
                // the key shown on the button: 1–4 work without the mouse
                (Text(String(key)).foregroundColor(.secondary).monospacedDigit() + Text(" " + title)).font(.headline)
                #else
                Text(title).font(.headline)
                #endif
                Text(store.fsrs.preview(p, rating: g)).font(.caption2)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 4)
        }
        .buttonStyle(.bordered)
        .tint(color)
        .keyboardShortcut(KeyEquivalent(key), modifiers: [])
        .accessibilityLabel(L("cards.next_showing_in", title, store.fsrs.preview(p, rating: g)))
    }

    private var finishedView: some View {
        let s = store.today(session.lang)
        return VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(CardStyle.accent)
            Text(L("cards.thats_all_for_now")).font(.title2.weight(.semibold))
            Text(L("cards.today_recalled_forgotten_min", s.remembered, s.forgotten, max(1, s.seconds / 60)))
                .foregroundStyle(.secondary)
            if session.soonCount > 0 {
                Button(L("cards.review_more_due_soon", session.soonCount)) { session.refill(includeSoon: true) }
                    .buttonStyle(.bordered)
            }
            if let onClose {
                Button(L("cards.back_to_overview")) { onClose() }
                    .buttonStyle(.borderedProminent)
                    .tint(CardStyle.accent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
