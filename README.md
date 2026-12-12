# Hintline

**[English](#english) · [Русский](#русский)**

## English

**Read real books in the language you're learning, with a translation right where you need it.**

Hintline is a free, open-source Mac app. Open any PDF book you own. The page stays on the left. On the right, Hintline shows the paragraph you're on, with a short translation in brackets after every phrase, so you can keep reading instead of reaching for a dictionary. Words you want to keep become flashcards, and you can review them on your Mac or on your iPhone with **Hint Cards**.

Here is what a paragraph from a German novel looks like with English hints:

```
Als Lena aufwachte, (When Lena woke up,) regnete es in Strömen. (it was pouring;
lit. it was raining in streams.) Sie zog die Decke über den Kopf (She pulled the
blanket over her head) und beschloss, (and decided) einfach liegen zu bleiben.
(to just stay in bed.)

Als Lena aufwachte, regnete es in Strömen. Sie zog die Decke über den Kopf und
beschloss, einfach liegen zu bleiben.

★ in Strömen regnen – to pour with rain
  liegen bleiben – to stay in bed, stay lying down
```

First the paragraph with hints. Then the same paragraph again without them, so you can read it on your own (fold it away if you don't need it). Then short notes on grammar, idioms and tricky words. A ★ marks the ones worth learning at your level.

### What it does

- **Puts a hint after every phrase.** Short chunks of the original, each followed by its translation. Idioms also get a literal version, so you see how the phrase is built.
- **Keeps you in the language if you want.** Choose "Same language, simpler" and Hintline explains each phrase in plain German, English and so on, at level A2, B1 or B2, instead of translating it.
- **Makes flashcards from what you actually read.** One click adds a word or a note to your word list. The card gets the dictionary form, a short translation, and the sentence from your book as the example.
- **Brings back each card just before you'd forget it.** Reviews are scheduled with FSRS, a spaced-repetition method. Cards sync between your Mac and iPhone through your own iCloud Drive and come with audio. A card can also have a picture: add one you already have, draw one for free with Image Playground (needs Apple Intelligence), or have Gemini draw it (paid plan, about 3 cents a picture).
- **Reads the paragraph aloud.** Built-in voices (Supertonic-3 and Kokoro) run on your Mac without internet.
- **Lets you test yourself.** In self-check mode the translations stay hidden until you click a phrase.
- **Handles scanned books too.** Pages without a text layer are recognised with macOS's built-in text recognition (OCR) in page-by-page mode.

The full user guide (in Russian for now) is in [docs/guide.ru.md](docs/guide.ru.md).

### What makes it different

- **Your book, not a ready-made shelf.** Graded readers give you a fixed set of adapted texts. Hintline works with any PDF you already have: a novel, a textbook, a manual, in any pair of languages.
- **It reads technical books by their layout.** Program code and the labels inside figures stay as they are in the PDF and aren't translated. Running heads and watermarks are left out, and headings stay headings.
- **No servers of ours, no subscription.** Translations come from an AI service you pick, with your own key. Each paragraph is sent once and saved on your Mac, so turning back a page costs nothing.
- **It doesn't make you wait.** If a model is slow or has hit its limit, the next one in your list takes over. Or click **Don't wait →** to switch to the next one right away.
- **A shelf of covers, four interface languages.** Your library shows each book by its cover, and the app speaks English, German, Russian and Spanish.

### Install

You need a Mac with Apple silicon (M1 or later) and macOS 15 or later.

1. Download `Hintline-X.Y.Z-macOS-arm64.zip` from [Releases](../../releases/latest).
2. Double-click the zip and drag **Hintline** into **Applications**.
3. Open Hintline. macOS will say it can't verify the app. Click **Done** (not "Move to Trash").
4. Go to **System Settings → Privacy & Security**, scroll down to the message about Hintline and click **Open Anyway**. Confirm with your password. You only do this once per version.
5. In Hintline, open **Settings (⌘,) → Translation model** and paste a Google AI Studio key. You can get one for free at https://aistudio.google.com/apikey.

Why step 4? Apple only vouches for apps from paid developer accounts, and Hintline doesn't have one. The code is open, and you can build the app yourself (see below).

To check the download, run `shasum -a 256 Hintline-*.zip` and compare the result with `SHA256SUMS.txt` on the release page.

**If something goes wrong**

- *"Hintline is damaged" or no "Open Anyway" button:* run this in Terminal, then open the app again:
  `xattr -dr com.apple.quarantine "/Applications/Hintline.app"`
- *A Keychain prompt after an update:* click **Always Allow**. That's where your key is stored.
- *"Waiting for the request limit…" or error 429:* Google's free quota is used up for now. Wait a little, or add backup models or another service in **Settings → Translation model**.
- *No voice the first time:* the voice is downloading (about 170–400 MB). You need internet once.

### Your key and your data

- Hintline has no servers of its own and sends no usage data. The text of your book goes only to the AI service you choose.
- Google AI Studio is the default. You can also use any service that speaks the OpenAI API (OpenRouter, Groq and many others), or a model running on your own Mac with Ollama, which keeps everything offline.
- Your key is stored in the macOS Keychain. Translations and your word list are in `~/Library/Application Support/Hintline`, the request log in `~/Library/Logs/Hintline`, and your cards in `iCloud Drive/Hintline`.
- **About Google's free tier:** your agreement is with Google, not with us. On the free tier, Google may use your requests to improve its models. Google's Gemini API terms allow apps for users in the EEA, the UK and Switzerland only on the paid tier. If that's you, turn on billing, or use another service or a local model. This isn't legal advice.

### Build from source

You need an Apple silicon Mac with Xcode 27 or later (it runs on macOS 26.6 or later). The app you build runs on macOS 15 and later.

```
git clone https://github.com/mbaryshnikov/hintline.git
cd hintline
./build_app.sh
```

The first build downloads the speech library and takes 5–15 minutes. The script installs the app into Applications, and an app you built yourself opens without any warnings. To build without installing, use `./build_app.sh --no-install`.

### iPhone and iPad: Hint Cards

Hint Cards shows and reviews the same cards as your Mac. For now you can only install it from source with Xcode; [docs/iphone.md](docs/iphone.md) walks you through it.

### Uninstall

Run `bash scripts/uninstall.sh`. It removes the app and everything it keeps on your Mac: settings, keys, saved translations, audio, voices and the log. Your word list, your cards and your books stay. The script shows what it will delete and asks first; add `--dry-run` to just see the list.

### License

Apache License 2.0, see [LICENSE](LICENSE). The names "Hintline" and "Hint Cards" and the icons aren't covered by it (see [NOTICE](NOTICE)). Third-party software and models are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Русский

**Читайте на иностранном языке настоящие книги, а не адаптации. Hintline ставит перевод в скобках сразу после каждой фразы.**

Это бесплатная программа для Mac. Откройте в ней любую свою PDF-книгу: слева книга, справа текущий абзац с подсказками. Трудные слова одним щелчком становятся карточками, а повторять их можно и на iPhone, в приложении **Hint Cards**.

### Как выглядит абзац

```
Als ich am Bahnhof ankam, (Когда я добрался до вокзала,) war der Zug schon weg.
(поезд уже ушёл.) Ich musste also warten (Так что пришлось ждать) – zwei Stunden
lang. (целых два часа; букв. «два часа длиной».)

Als ich am Bahnhof ankam, war der Zug schon weg. Ich musste also warten – zwei
Stunden lang.

★ ankommen – прибывать, добираться (ich kam an, bin angekommen)
  also – здесь «значит, так что», а не «также»
```

Сначала абзац с подсказками. Под ним тот же абзац без скобок — прочитайте его ещё раз целиком (если мешает, его можно свернуть). Ниже — пояснения к грамматике, идиомам и трудным словам. Звёздочка ★ отмечает частое слово, которое стоит выучить.

### Что умеет

- **Переводит любую вашу книгу.** Роман, учебник, документацию — на любой паре языков. Можно и без перевода: программа объяснит фразу на том же языке, только проще (A2, B1 или B2).
- **Объясняет то, что выше вашего уровня.** Укажите свои языки и уровень — и программа не будет пояснять очевидное.
- **Делает карточки из прочитанного.** Щелчок по слову или пояснению — и оно в словаре и в карточках. В карточке словарная форма (у существительных артикль и множественное число), перевод и пример — предложение из вашей книги. Слово можно озвучить и добавить к нему картинку — тремя способами: взять готовую, нарисовать бесплатно в Image Playground (нужен Apple Intelligence) или заказать рисунок у Gemini (платно, около 3 центов за картинку).
- **Показывает слово снова как раз тогда, когда вы начнёте его забывать.** Так работает алгоритм интервальных повторений FSRS: что помните хорошо, всплывает реже, что путаете — чаще. На Mac и на iPhone карточки общие — через ваш iCloud Drive.
- **Читает вслух.** Голоса Supertonic-3 и Kokoro работают прямо на Mac, без интернета. Есть и голос Gemini — живее, но нужен интернет.
- **Проверяет вас.** В режиме самопроверки переводы скрыты: сначала попробуйте понять фразу сами, потом щёлкните и сверьтесь.
- **Справляется со сканами.** Если в PDF нет текста, а только картинки страниц, программа распознаёт его сама (в режиме «По страницам»).

### Чем отличается

- **Технические книги не превращаются в кашу.** Код и надписи на рисунках остаются в PDF и не переводятся. Колонтитулы и водяные знаки программа пропускает, заголовки показывает заголовками.
- **Ключ ИИ — ваш, серверов — никаких.** Hintline отправляет текст напрямую сервису, который вы выбрали: Google AI Studio, OpenRouter, Groq, другому сервису с OpenAI-совместимым API или локальной Ollama на вашем Mac. Подписки нет.
- **Не нужно ждать.** Если модель тормозит или исчерпала лимит, за абзац берётся следующая модель из вашего списка. Кнопка «Не ждать →» переключает сразу.
- **Каждый абзац — один запрос.** Программа сохраняет перевод на вашем Mac. Вернулись к странице — она открывается мгновенно и бесплатно.
- **Открытый код** (Apache 2.0). Интерфейс на русском, английском, немецком и испанском.

Подробно обо всём — в [руководстве](docs/guide.ru.md).

### Установка

Нужен Mac на Apple M1 или новее с macOS 15 или новее. Mac на Intel не подойдёт.

1. Скачайте `Hintline-X.Y.Z-macOS-arm64.zip` со страницы [Releases](../../releases/latest).
2. Распакуйте архив и перетащите **Hintline** в «Программы».
3. Запустите Hintline. macOS скажет, что не может проверить приложение. Нажмите **Готово** (не «В Корзину»).
4. Откройте **Системные настройки → Конфиденциальность и безопасность**, прокрутите вниз до строки про Hintline и нажмите **Открыть всё равно**. Введите пароль. Это нужно один раз для каждой новой версии.
5. Получите бесплатный ключ на https://aistudio.google.com/apikey и вставьте его в программе: **Настройки (⌘,) → Модель перевода**.

Почему macOS ругается: чтобы Apple заверила программу, нужен платный аккаунт разработчика. Код открыт — можете проверить его или собрать программу сами (ниже).

Проверить архив (по желанию): `shasum -a 256 Hintline-*.zip` должен совпасть с `SHA256SUMS.txt` в релизе.

### Если что-то пошло не так

- **«Приложение повреждено» или нет кнопки «Открыть всё равно».** Выполните в Терминале
  `xattr -dr com.apple.quarantine "/Applications/Hintline.app"` и запустите программу снова.
- **После обновления программа просит доступ к Связке ключей.** Нажмите «Всегда разрешать»: там лежит ваш ключ.
- **«Жду лимит запросов…» или ошибка 429.** Кончился бесплатный лимит Google. Подождите или добавьте запасные модели и сервисы в Настройки → Модель перевода.
- **Голос молчит в первый раз.** Программа скачивает голос (170–400 МБ). Интернет нужен только для этого.

### Ваш ключ и ваши данные

- У Hintline нет своих серверов, и программа не отправляет никакой статистики. Текст книги уходит только сервису ИИ, который вы выбрали.
- Ключ хранится в Связке ключей вашего Mac.
- Переводы и словарь лежат в `~/Library/Application Support/Hintline`, журнал запросов — в `~/Library/Logs/Hintline`, карточки — в iCloud Drive, в папке Hintline.
- **Про бесплатный тариф Google.** Договор с Google заключаете вы, а не Hintline. На бесплатном тарифе Google может использовать ваши запросы, чтобы улучшать свои модели. А если вы живёте в ЕЭЗ (это ЕС плюс Исландия, Лихтенштейн и Норвегия), Великобритании или Швейцарии, условия Gemini API требуют платного тарифа. Тогда подключите оплату в Google, выберите другой сервис или локальную модель. Это не юридическая консультация.

### Сборка из исходников

Нужны Mac на Apple silicon и Xcode 27 или новее (он работает на macOS 26.6 и новее; хватит и Command Line Tools той же версии). Собранная программа работает на macOS 15 и новее.

    git clone https://github.com/mbaryshnikov/hintline.git
    cd hintline
    ./build_app.sh

Первая сборка скачивает библиотеку голосов — это 5–15 минут и несколько гигабайт в папке `.build`. Скрипт сам кладёт программу в «Программы», и macOS открывает её без предупреждений. Только собрать, не устанавливая: `./build_app.sh --no-install`.

### iPhone и iPad: Hint Cards

Hint Cards показывает те же карточки, что и Mac, и по ним можно заниматься в дороге. В App Store приложения пока нет: поставить его можно только из исходников через Xcode, с бесплатным Apple ID. Apple ограничивает такие сборки: раз в 7 дней приложение нужно ставить заново (карточки и прогресс сохраняются). Нужен iPhone или iPad с iOS 18 или новее. Как всё сделать — в [docs/iphone.md](docs/iphone.md).

### Удаление

    bash scripts/uninstall.sh

Скрипт удалит программу и всё, что она хранит на Mac: настройки, ключи, переводы, звук, голоса, журнал. Словарь с резервными копиями, карточки и сами книги останутся. Перед удалением скрипт покажет список и спросит. Только посмотреть список: `--dry-run`.

### Лицензия

Apache License 2.0, см. [LICENSE](LICENSE). Названия «Hintline» и «Hint Cards» и иконки под лицензию не подпадают (см. [NOTICE](NOTICE)). Сторонние компоненты и модели — в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
