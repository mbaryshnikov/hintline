#!/bin/bash
# Builds "Hintline.app" in this folder and installs it into /Applications.
# Requires Xcode 26 or newer (tested with Xcode 27), Apple Silicon, macOS 15+.
#   ./build_app.sh               build and install
#   ./build_app.sh --no-install  only build (used by the GitHub workflow)
# Environment (optional):
#   HINTLINE_BUNDLE_ID        app identifier (default io.github.mbaryshnikov.hintline)
#   HINTLINE_VERSION          version shown in About (default: the VERSION file)
#   HINTLINE_REQUIRE_KOKORO=1 fail instead of building without the built-in voices
set -euo pipefail
cd "$(dirname "$0")"
BUNDLE_ID="${HINTLINE_BUNDLE_ID:-io.github.mbaryshnikov.hintline}"
VERSION="${HINTLINE_VERSION:-$(cat VERSION 2>/dev/null || echo 0.0.0)}"
VERSION="${VERSION#v}"

# The new Swift Build backend (XCBuild) fails on some setups with
# "Could not initialize build system … parsing property list"; the native build system avoids it.
FLAGS=(-c release --build-system native)
# First with the built-in natural voice (Kokoro). The first build downloads the speech library (a few minutes).
# The whole compiler output also goes to build.log.
: > build.log
if swift build "${FLAGS[@]}" 2>&1 | tee -a build.log; [ "${PIPESTATUS[0]}" -eq 0 ]; then
    echo "Собрано со встроенным живым голосом (Kokoro)."
else
    # An error in our own code (not in the speech libraries) is not a reason to drop the voices.
    # Usually it is a stale build cache after files were added: clean once and build again.
    if grep -E "^$PWD/(Sources|HintCardsCore)/.*: error:" build.log >/dev/null; then
        echo ""
        echo "⚠️  Ошибка в коде самой программы, а не в голосах. Очищаю кэш сборки и собираю заново…"
        swift package clean
        echo "===== после очистки =====" >> build.log
        if ! swift build "${FLAGS[@]}" 2>&1 | tee -a build.log; [ "${PIPESTATUS[0]}" -ne 0 ]; then
            echo ""
            echo "❌ Не собралось и после очистки. Старая программа осталась прежней. Ошибки — выше и в build.log."
            exit 1
        fi
    else
    if [ -n "${HINTLINE_REQUIRE_KOKORO:-}" ]; then
        echo "❌ Со встроенными голосами не собралось (HINTLINE_REQUIRE_KOKORO=1). Ошибки — в build.log."
        exit 1
    fi
    echo ""
    echo "⚠️  Со встроенным голосом не собралось — пробую без него (чтение голосом macOS). Причина — выше и в build.log."
    export HINTLINE_NO_KOKORO=1
    # separate build folder: leftovers of the Kokoro build would break this one
    FLAGS+=(--scratch-path .build-nokokoro)
    echo "===== без Kokoro =====" >> build.log
    if ! swift build "${FLAGS[@]}" 2>&1 | tee -a build.log; [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo ""
        echo "❌ Не собралось. Старая программа осталась прежней. Полный текст ошибок — в файле build.log."
        exit 1
    fi
    fi
fi
BINDIR="$(swift build "${FLAGS[@]}" --show-bin-path)"
BIN="$BINDIR/Hintline"

APP="Hintline.app"
if [ -z "${HINTLINE_NO_KOKORO:-}" ]; then MIN_MACOS=15.0; else MIN_MACOS=14.0; fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ru.lproj"
cp "$BIN" "$APP/Contents/MacOS/Hintline"
# Resource bundles of the libraries (configs, dictionaries).
# Empty .lproj folders: macOS then shows its own menus (Edit, Window…) in the chosen interface language.
for l in ru de en es; do mkdir -p "$APP/Contents/Resources/$l.lproj"; done
for bundle in "$BINDIR"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

# App icon: Resources/AppIcon.png (1024×1024) → AppIcon.icns with the macOS tools sips and iconutil.
if [ -f Resources/AppIcon.png ]; then
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        sips -z $((size*2)) $((size*2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Hintline</string>
    <key>CFBundleDisplayName</key><string>Hintline</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>Hintline</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
    <key>CFBundleDevelopmentRegion</key><string>ru</string>
    <key>CFBundleLocalizations</key><array><string>ru</string><string>de</string><string>en</string><string>es</string></array>
    <key>CFBundleAllowMixedLocalizations</key><true/>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>${MIN_MACOS:-13.0}</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key><true/>
    </dict>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>PDF</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# Sign with your stable "Apple Development" certificate (created by Xcode once you signed in with your Apple ID
# and built something). Then macOS remembers granted permissions (Keychain key, folders) between rebuilds.
# Without the certificate: ad-hoc signature — every rebuild looks like a new app and permissions are asked again.
# (|| true: without a certificate grep finds nothing — that must not stop the script under "set -e")
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'Apple Development' | sed -E 's/.*"(.+)".*/\1/' || true)"
if [ -n "$IDENTITY" ]; then
    echo "Подписываю сертификатом: $IDENTITY"
    codesign --force --deep --sign "$IDENTITY" "$APP" \
        || { echo "Подпись сертификатом не удалась — подпись ad-hoc."; codesign --force --deep --sign - "$APP"; }
else
    echo "Сертификата Apple Development нет — подпись ad-hoc (разрешения будут спрашиваться после каждой сборки)."
    codesign --force --deep --sign - "$APP"
fi
echo "Собрано: $(pwd)/$APP"

# Install into /Applications (or ~/Applications if /Applications is not writable).
# Run "./build_app.sh --no-install" to only build.
if [ "${1:-}" != "--no-install" ]; then
    osascript -e 'quit app "Hintline"' >/dev/null 2>&1 || true
    sleep 1
    DEST="/Applications"
    if [ ! -w "$DEST" ]; then
        DEST="$HOME/Applications"
        mkdir -p "$DEST"
    fi
    rm -rf "$DEST/$APP"
    ditto "$APP" "$DEST/$APP"
    touch "$DEST/$APP"                      # refresh the Finder/Dock icon
    # Tell macOS about the new app right away (Launchpad / app list / "Open With"), and index it in Spotlight.
    LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    [ -x "$LSREG" ] && "$LSREG" -f "$DEST/$APP" >/dev/null 2>&1 || true
    mdimport "$DEST/$APP" >/dev/null 2>&1 || true
    echo "Установлено: $DEST/$APP"
    echo "Запуск: open \"$DEST/$APP\"  (или через Launchpad / Spotlight: Hintline)"
fi
