# Hintline

**[English](#english) · [Русский](#русский)** · Full user guide (Russian): [docs/guide.ru.md](docs/guide.ru.md)

# English

**Read any PDF book in a foreign language with a hint in every line** — a free macOS app,
with flashcards on the iPhone (**Hint Cards**).

## What it does

Open a PDF book in a language you are learning. The book stays on the left; on the right Hintline
shows the current paragraph **as an interlinear reader**: every short phrase of the
original is followed by its translation in parentheses (with a literal word-for-word hint where it helps),
then the same paragraph again without any hints, then short notes on grammar, idioms and tricky words.
One click puts a word into your word list and turns it into a **flashcard**; you review the cards with
spaced repetition (FSRS) on the Mac and on the iPhone.

## What makes it different

- **Your own book becomes an interlinear reader.** Not a fixed library of adapted texts: any PDF you own — a novel,
  a textbook, a manual — in any language pair, or "the same language, simpler" (B1/B2).
- **Read → hear → remember** in one place: the adapted paragraph, a natural voice that runs on the Mac
  without internet (Supertonic-3, Kokoro), and cards that come from what you actually read — saved in
  the dictionary form, with the sentence from the book as the example.
- **Technical books are read by their layout:** program code and labels inside figures stay in the PDF
  and are not translated, running heads and watermarks are left out, headings stay headings.
- **Self-check mode:** the translations are hidden until you click a phrase.
- **No servers of ours, no subscription.** You use your own AI key (Google AI Studio by default, any
  OpenAI-compatible service, or a local Ollama). Each paragraph is sent once and cached for good; when a
  model is slow or out of quota, the next one in your queue takes over ("Don't wait →").
- **Open source** (Apache 2.0), interface in English, German, Russian and Spanish.

## Install (Apple silicon Mac, macOS 15 or later)

1. Download `Hintline-X.Y.Z-macOS-arm64.zip` from [Releases](../../releases/latest).
2. Double-click the zip and drag **Hintline** into **Applications**.
3. Open Hintline. macOS says it cannot verify the app: click **Done** (not "Move to Trash").
4. Open **System Settings → Privacy & Security**, scroll down to the Hintline message, click **Open Anyway**,
   confirm and enter your password. Once per new version.
   *Why:* the app is not notarized by Apple (that needs a paid developer membership). The source is open,
   and you can build it yourself (below).
5. In the app: **Settings (⌘,) → Translation model** → paste a Google AI Studio key
   (free: https://aistudio.google.com/apikey).

**Verify the download (optional):** `shasum -a 256 Hintline-*.zip` must match `SHA256SUMS.txt` of the release.

### Troubleshooting
- **"App is damaged" / no "Open Anyway" button:** run
  `xattr -dr com.apple.quarantine "/Applications/Hintline.app"`, then open the app again.
- **Keychain prompt after an update:** click "Always Allow" (the API key is stored in your Keychain).
- **"Waiting for the request limit…" / HTTP 429:** Google's free quota is used up. Wait, or add fallback
  models / another service in Settings → Translation model.
- **No voice the first time:** the voice model is downloading (≈170–400 MB), an internet connection is needed once.
- Intel Macs and macOS 14 or older are not supported.

## Your key, your data
- Hintline has **no servers of its own** and no telemetry. Page text goes only to the AI service you choose.
- The key is stored in the macOS Keychain on this Mac. Translations, the word list and the request log stay in
  `~/Library/Application Support/Hintline` and `~/Library/Logs/Hintline`; cards are in your iCloud Drive.
- **About Google's free tier:** the agreement is between you and Google. On the free tier Google may use your
  requests to improve its models. Google's Gemini API terms allow apps for users in the EEA, the UK and
  Switzerland only on the paid tier (billing enabled). If that applies to you, enable billing, or use another
  service or a local model. This is not legal advice.

## Build from source
You need an Apple silicon Mac with macOS 15+ and Xcode 26 or newer (tested with Xcode 27; the Command Line Tools of the same version are enough).

    git clone https://github.com/mbaryshnikov/hintline.git
    cd hintline
    ./build_app.sh

The first build downloads the speech library and its dependencies (5–15 minutes, a few GB in `.build`).
The script installs the app into Applications; an app you built yourself opens without Gatekeeper prompts.
`./build_app.sh --no-install` only builds `Hintline.app` in the folder.

## iPhone and iPad: Hint Cards
Hint Cards shows and reviews the same cards on the iPhone. Without a paid Apple developer membership it can
only be installed from source with Xcode; see [docs/iphone.md](docs/iphone.md).

## Uninstall

`bash scripts/uninstall.sh` removes the app and everything it keeps on the Mac: settings, keys in the Keychain,
saved translations, audio, downloaded voices, the log. Your word list (and its backups), the cards and the
books themselves stay. The script shows the list and asks first; `--dry-run` only shows it.

## License
Apache License 2.0 — see [LICENSE](LICENSE). The names "Hintline" and "Hint Cards" and the icons are not
covered by it (see [NOTICE](NOTICE)). Third-party software and models: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

# Русский

**Читайте любую PDF-книгу на иностранном языке с подсказкой в каждой строке** — бесплатная программа
для macOS с карточками на iPhone (**Hint Cards**).

## Что делает программа

Откройте PDF-книгу на языке, который учите. Книга остаётся слева, а справа Hintline показывает текущий
абзац **как книгу для обучающего чтения**: после каждой короткой фразы оригинала — перевод в скобках
(где полезно — с дословной подсказкой), затем тот же абзац ещё раз без подсказок и короткие пояснения
к грамматике, устойчивым выражениям и трудным словам. Одним щелчком слово уходит в словарь и становится
**карточкой**; карточки повторяются по методу интервальных повторений (FSRS) на Mac и на iPhone.

## Чем она особенная

- **Ваша собственная книга становится книгой для обучающего чтения.** Не готовая библиотека адаптаций, а любой ваш PDF —
  роман, учебник, документация — на любой паре языков или «тот же язык, проще» (B1/B2).
- **Прочитал → услышал → запомнил** в одном месте: адаптированный абзац, живой голос, который работает на Mac
  без интернета (Supertonic-3, Kokoro), и карточки из того, что вы реально читаете, — в словарной форме,
  с предложением из книги в качестве примера.
- **Технические книги читаются по вёрстке:** код и надписи на рисунках остаются в PDF и не переводятся,
  колонтитулы и водяные знаки не мешают, заголовки остаются заголовками.
- **Режим самопроверки:** переводы скрыты, пока вы не щёлкнете по фразе.
- **Никаких наших серверов и подписок.** Вы пользуетесь своим ключом ИИ (по умолчанию Google AI Studio, любой
  OpenAI-совместимый сервис или локальная Ollama). Каждый абзац отправляется один раз и сохраняется навсегда;
  если модель медлит или упёрлась в лимит, работу подхватывает следующая в вашей очереди («Не ждать →»).
- **Открытый код** (Apache 2.0), интерфейс на русском, немецком, английском и испанском.

## Установка (Mac с Apple M1 или новее, macOS 15 или новее)

1. Скачайте `Hintline-X.Y.Z-macOS-arm64.zip` со страницы [Releases](../../releases/latest).
2. Откройте zip двойным щелчком и перетащите **Hintline** в папку **Программы**.
3. Запустите Hintline. macOS скажет, что не может проверить приложение: нажмите **Готово** (не «В Корзину»).
4. Откройте **Системные настройки → Конфиденциальность и безопасность**, прокрутите вниз до сообщения
   о Hintline, нажмите **Открыть всё равно**, подтвердите и введите пароль. Один раз для каждой новой версии.
   *Почему так:* приложение не нотаризовано Apple (для этого нужен платный аккаунт разработчика).
   Исходный код открыт, программу можно собрать самому (ниже).
5. В программе: **Настройки (⌘,) → Модель перевода** → вставьте ключ Google AI Studio
   (бесплатно: https://aistudio.google.com/apikey).

**Проверить файл (по желанию):** `shasum -a 256 Hintline-*.zip` должен совпасть с `SHA256SUMS.txt` релиза.

### Если что-то не так
- **«Приложение повреждено» / нет кнопки «Открыть всё равно»:** выполните в Терминале
  `xattr -dr com.apple.quarantine "/Applications/Hintline.app"` и откройте программу снова.
- **После обновления спрашивает доступ к Связке ключей:** нажмите «Всегда разрешать» (там хранится ключ API).
- **«Жду лимит запросов…» / ошибка 429:** бесплатный лимит Google исчерпан. Подождите или добавьте запасные модели
  и другие сервисы: Настройки → Модель перевода.
- **Голос молчит в первый раз:** скачивается модель голоса (≈170–400 МБ), один раз нужен интернет.
- Mac на Intel и macOS 14 и старше не поддерживаются.

## Ваш ключ, ваши данные
- У Hintline **нет своих серверов** и нет телеметрии. Текст страниц уходит только выбранному вами сервису ИИ.
- Ключ хранится в Связке ключей этого Mac. Переводы, словарь и журнал запросов лежат в
  `~/Library/Application Support/Hintline` и `~/Library/Logs/Hintline`, карточки — в вашем iCloud Drive.
- **О бесплатном тарифе Google:** договор с Google заключаете вы. На бесплатном тарифе Google может использовать
  запросы для улучшения своих моделей. Условия Gemini API допускают приложения для пользователей из ЕС,
  Великобритании и Швейцарии только на платном тарифе (с подключённой оплатой). Если это про вас — подключите
  оплату или выберите другой сервис или локальную модель. Это не юридическая консультация.

## Сборка из исходников
Нужен Mac с Apple Silicon, macOS 15+ и Xcode 26 или новее (проверено на Xcode 27; достаточно Command Line Tools той же версии).

    git clone https://github.com/mbaryshnikov/hintline.git
    cd hintline
    ./build_app.sh

Первая сборка скачивает библиотеку голосов и её зависимости (5–15 минут, несколько ГБ в `.build`).
Скрипт ставит программу в «Программы»; собранное у себя приложение открывается без предупреждений Gatekeeper.
`./build_app.sh --no-install` — только собрать `Hintline.app` в папке проекта.

## iPhone и iPad: Hint Cards
Hint Cards показывает и повторяет те же карточки на iPhone. Без платного аккаунта разработчика Apple его можно
поставить только из исходников через Xcode — см. [docs/iphone.md](docs/iphone.md).

## Удаление

`bash scripts/uninstall.sh` удаляет программу и всё, что она хранит на Mac: настройки, ключи в Связке ключей,
сохранённые переводы, звук, скачанные голоса, журнал. Словарь (и его резервные копии), карточки и сами книги
остаются. Сначала скрипт показывает список и спрашивает; `--dry-run` — только показать.

## Лицензия
Apache License 2.0 — см. [LICENSE](LICENSE). Названия «Hintline» и «Hint Cards» и иконки под неё не подпадают
(см. [NOTICE](NOTICE)). Сторонние компоненты и модели: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
