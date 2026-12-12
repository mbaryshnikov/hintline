# Changelog

## Unreleased
- Translation pane: the original paragraph folds and unfolds with one click on "Original" (remembered for
  all paragraphs; folded, one grey line stays as a reminder). ⌥⌘O still hides it completely.

## Unreleased — technical books
- Reading by paragraph understands the layout of technical books (found by figure captions or code):
  program code and labels inside drawings stay in the PDF only (not translated, skipped by ⌥↓),
  running heads, page footers and watermarks are left out, a section heading is shown above its
  paragraph instead of being glued into it, a figure caption is a short block of its own.
  Code is recognised by equal letter widths, so it works even when PDFKit renames the font.
  Fiction is read exactly as before.
- Library: every book shows a small picture of its cover page; right click → "Cover: current page",
  "Page for the cover…" or "Cover: first page". Pictures are made once and kept in Application Support.
  By default the library is a shelf of covers only (title as a tooltip); "Show title and details" in the
  menu switches back to the list.
  Books keep their places: opening a book no longer moves it to the top; a new book goes to the end.
- `scripts/uninstall.sh`: removes the app and its components (settings, keys, translations, audio, voices,
  log), keeps the word list, its backups, the cards and the books; asks first, `--dry-run` only shows.
- "Don't wait →" in the waiting line: stop waiting for a slow model and ask the next one in the
  translation queue at once (the skipped model rests for 3 minutes; the log notes it).

## 0.2.0 — 9 December 2026

### UX wave 3
- Word list as a table: sort by any column, select several rows, ⌫ deletes (with a question), ⌘Z brings back.
- Request log: the summary folds away, filters All / Today / Errors / 429; Settings no longer has a log page,
  "Cache and diagnostics" is now "Data".
- Customizable toolbar (right click → Customize Toolbar) with a model indicator: the model that answered last
  (green / orange 429 / red), a click opens the log. The log button is off by default (Window menu, ⇧⌘L).
- Translation queue in Settings: the main service first, backup models with ↑ ↓ and remove, further services
  with ↑ ↓, ✓/⚠ status and "Check"; preset names are fixed.
- Explanations: kind tags in one column (no staircase), at least 11 pt and readable in the dark theme;
  ★, 🔊 and ✓/+ on the right; a one-time legend for ★ and ✓; rare notes in the secondary colour.
- Cards on the Mac: keys on the buttons ("1 Again" … "4 Easy", "Show answer (Space)"); long editor fields
  full width from the left; no full iCloud path, "Show in Finder" instead.
- Settings: search opens a single result at once and knows synonyms (API, key, quota, limit); "My languages"
  as an even grid, removing asks first; font pickers not cut, size arrows next to the value; one voice layout
  for Gemini, built-in and macOS (book language and English on top, others folded; the macOS voice is the
  folded fallback unless chosen); "replace long example recordings (N)" asks first; 15 unused strings removed.
- Menus: Word list, Cards and Log in the Window menu; no window tabs; help on ⌘? (⇧⌘/); Help → "Getting started
  (3 steps)", website, "Report a problem"; the standard About panel with version and build.
- Cheat sheet: key caps only for real shortcuts, gestures as text with a mouse icon; one "Reading" section.
- Library: "read today 11:37" in the meta line, no stray hyphens from PDF titles, no "4 tr." (the bar shows it).
- Window subtitle shows the printed page number when the PDF has one ("p. 1 (PDF 9 of 634)"); the pane header
  no longer repeats the page. Default text size 16 for new installs. VoiceOver: hidden self-check translations.
- iPhone: no more stutter after an answer — answers are written to iCloud a few seconds later in one go, the
  audio session stays on during a review and is switched only off the main thread (Xcode "Hang Risk" gone).
- Removed: the unfinished "own voice" experiment (kept aside for later), unused code and strings.
- iPhone/iPad: system search in the card list with "No results"; ▶ to hear the Supertonic voice; "Hint Cards"
  under the icon; VoiceOver reads question before answer; iPad: list on the left, editor on the right.

### UX wave 2
- One vocabulary: "translation service" and "model"; "explanations" everywhere; one "To word list and cards" menu.
- Pause/resume translation in the toolbar; a single waiting banner, only for what is on screen, without "models/";
  VoiceOver announces key problems and limits.
- Settings → Cards split into sync / sound / pictures / bulk actions; mass actions in red and confirmed;
  clearing paragraph audio asks first; removing a service is a red trash icon set apart.
- Settings: a page opens at its top, search jumps to the first matching page.
- View menu switches show ✓; shortcuts named in texts follow the user's own keys.
- The toast stays while the mouse is over it (10 s with "Undo"); hiding the library gives its width to the book.
- About: formatted licences, version, link to the source code. VoiceOver names for icon buttons and library rows.
- iPhone: tap the card to see the answer, haptics, "Finish" and "Back to overview", the direction switch only in
  Settings, word size follows the system text size, no lost edits on swipe-down, iCloud state on tap,
  a warning two days before the free signing ends.

### UX wave 1
- First launch: a two-step start screen (Google key, then a book), a "Get a key…" link, a clear
  "no key / key rejected" banner instead of an HTTP 401 in every fragment; translation resumes once the key works.
- Settings → Translation model: "Google Gemini (free key)" / "Another service" / "Ollama on this Mac";
  key check with ✓/⚠; technical options under "Advanced".
- macOS menus follow the interface language; book titles instead of raw file names in the word list and cards.
- Explanations added to the word list become cards with the dictionary form, a short translation and the
  explanation as a note; the form from the book stays in the example.
- Deleting a word asks first; shortcuts ⇧⌘E (explanations → word list) and ⌃⌘T (Apple Translate);
  ⌥↑/⌥↓ keep their text-editing meaning in text fields; larger click targets in the translation pane.
- iPhone: tabs at the bottom, settings as a scrolling form, explicit voice download (size, progress, Wi-Fi check,
  cancel, delete), sound plays in silent mode but no longer stops music, folder check, 44 pt touch targets,
  image buttons in the editor fixed, a rewritten install guide.

## 0.1.0 — first public version (December 2026)
- Hintline for macOS: interlinear reading of any PDF by paragraphs, OCR, translation cache, word list.
- AI services: Google AI Studio by default, any OpenAI-compatible service, a list of backup services
  (Groq, OpenRouter, NVIDIA, Ollama…), fallback on limits, overload and silence (90 s).
- Built-in voices: Supertonic-3 (default for German) and Kokoro; Gemini TTS optional.
- Flashcards (FSRS) on Mac and iPhone (Hint Cards), synced via iCloud Drive; card editor, pictures, self-check.
- Interface in English, German, Russian, Spanish.
