# Hint Cards on iPhone and iPad / Hint Cards на iPhone и iPad

*Русский — ниже.*

Hint Cards shows and reviews the cards that Hintline on the Mac creates in iCloud Drive → "Hintline".
Without a paid Apple developer membership it can only be installed from source with Xcode. Apple's limits for a
free Apple ID: the app works for **7 days**, then you install it again from Xcode (cards and progress are kept);
at most 3 self-built apps per device.

**You need:** a Mac with Xcode 27 (macOS 26.6 or newer), a USB cable, a free Apple ID, an iPhone/iPad with iOS 18+.

## Install
1. **Get the source:** `git clone https://github.com/mbaryshnikov/hintline.git`
   (or "Code → Download ZIP" on GitHub, then unzip).
2. **Xcode:** open `iOS/HintCards/HintCards.xcodeproj`. The first time Xcode may offer to download the
   **iOS platform** (several GB) — accept and wait. Xcode → Settings → Accounts → "+" → add your Apple ID.
3. **Signing:** click the blue **HintCards** project at the top left → target **HintCards** → **Signing & Capabilities**:
   - **Team:** your name ("Personal Team");
   - **Bundle Identifier:** make it unique, e.g. `com.yourname.hintcards` (the one in the project is taken).
4. **Connect the iPhone** with the cable and unlock it. On the iPhone tap **Trust** and enter the passcode.
5. **Developer Mode** (appears only after step 4): iPhone Settings → Privacy & Security → **Developer Mode** → on.
   The iPhone restarts; after the restart confirm "Turn On".
6. In Xcode choose your iPhone at the top of the window (next to "HintCards") and press **▶**.
7. **First launch only:** the iPhone says "Untrusted Developer". Settings → General → **VPN & Device Management**
   → your Apple ID → **Trust**. Then open Hint Cards.
8. In Hint Cards tap **Choose folder** → iCloud Drive → **Hintline**. The folder appears after Hintline on
   the Mac has saved its first word. (Choosing "iCloud Drive" itself also works — the app finds the folder inside.)
9. Optional: Settings tab → Sound → **Download voice (≈400 MB)** for the Supertonic voice on the phone, over Wi-Fi.

## After 7 days / updating
The app stops opening. Connect the iPhone, open the project in Xcode and press ▶ again — nothing is lost.
To update: `git pull` in the project folder (or download the ZIP again), then ▶.

## If Xcode shows an error
- **"Failed to register bundle identifier" / "No profiles for …"** — the Bundle Identifier is taken: change it (step 3).
- **"Signing requires a development team"** — choose the Team (step 3).
- **"…is not available / Developer Mode disabled"** — step 5.
- **"Could not launch… untrusted developer"** — step 7.
- **"Maximum number of apps for free development profiles"** — delete one of your other self-built apps from the iPhone.
- **iPhone not listed** — unlock it, tap Trust, try another cable or port.

---

## По-русски

Hint Cards показывает и повторяет карточки, которые Hintline на Mac создаёт в iCloud Drive → «Hintline».
Без платного аккаунта разработчика Apple программу можно поставить только из исходников через Xcode. Ограничения
Apple для бесплатного Apple ID: программа работает **7 дней**, потом её нужно снова поставить из Xcode (карточки и
прогресс сохраняются); не больше 3 собранных самостоятельно программ на устройстве.

**Нужно:** Mac с Xcode 27 (macOS 26.6 или новее), USB-кабель, бесплатный Apple ID, iPhone/iPad с iOS 18+.

## Установка
1. **Исходники:** `git clone https://github.com/mbaryshnikov/hintline.git`
   (или на GitHub «Code → Download ZIP» и распаковать).
2. **Xcode:** откройте `iOS/HintCards/HintCards.xcodeproj`. В первый раз Xcode может предложить скачать
   **платформу iOS** (несколько ГБ) — согласитесь и дождитесь. Xcode → Settings → Accounts → «+» → ваш Apple ID.
3. **Подпись:** слева вверху синий проект **HintCards** → цель **HintCards** → **Signing & Capabilities**:
   - **Team:** ваше имя («Personal Team»);
   - **Bundle Identifier:** свой, уникальный, например `com.ivanov.hintcards` (тот, что в проекте, занят).
4. **Подключите iPhone** кабелем и разблокируйте. На iPhone нажмите **«Доверять»** и введите код-пароль.
5. **Режим разработчика** (появляется только после шага 4): Настройки iPhone → Конфиденциальность и безопасность →
   **Режим разработчика** → включить. iPhone перезагрузится; после перезагрузки подтвердите «Включить».
6. В Xcode вверху окна (рядом с «HintCards») выберите свой iPhone и нажмите **▶**.
7. **Только в первый раз:** iPhone скажет «Ненадёжный разработчик». Настройки → Основные →
   **VPN и управление устройством** → ваш Apple ID → **Доверять**. Потом откройте Hint Cards.
8. В Hint Cards: **Выбрать папку** → iCloud Drive → **Hintline**. Папка появляется, когда Hintline на Mac
   сохранит первое слово. (Можно выбрать и сам «iCloud Drive» — программа найдёт папку внутри.)
9. По желанию: вкладка «Настройки» → «Звук» → **Скачать голос (≈400 МБ)** — голос Supertonic прямо на телефоне, по Wi-Fi.

## Через 7 дней / обновление
Программа перестаёт открываться. Подключите iPhone, откройте проект в Xcode и снова нажмите ▶ — ничего не потеряется.
Обновить: `git pull` в папке проекта (или скачать ZIP заново), затем ▶.

## Если Xcode показывает ошибку
- **«Failed to register bundle identifier» / «No profiles for …»** — Bundle Identifier занят: поменяйте его (шаг 3).
- **«Signing requires a development team»** — выберите Team (шаг 3).
- **«…is not available / Developer Mode disabled»** — шаг 5.
- **«Could not launch… untrusted developer»** — шаг 7.
- **«Maximum number of apps for free development profiles»** — удалите с iPhone одну из других самостоятельно собранных программ.
- **iPhone нет в списке** — разблокируйте его, нажмите «Доверять», попробуйте другой кабель или разъём.
