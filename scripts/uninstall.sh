#!/bin/bash
# Removes Hintline from this Mac: the app and its components — settings, API keys, saved translations,
# audio, downloaded voices, logs, the library list. KEPT: your word list and lookups (vocabulary*.json,
# lookups.json), their backups, the cards (iCloud Drive "Hintline", also used by Hint Cards on
# the iPhone) and the books themselves (PDF files are never touched). Nothing is removed before you confirm.
#
#   bash scripts/uninstall.sh            asks before removing
#   bash scripts/uninstall.sh --dry-run  only shows what would be removed
set -u
DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1

IDS=("io.github.mbaryshnikov.hintline")
L="$HOME/Library"
PATHS=(
  "/Applications/Hintline.app"
  "$HOME/Applications/Hintline.app"
  "$L/Logs/Hintline"                         # request log
  "$L/Caches/Hintline"                       # old translation cache
)
for id in "${IDS[@]}"; do
  PATHS+=("$L/Preferences/$id.plist" "$L/Caches/$id" "$L/HTTPStorages/$id" "$L/HTTPStorages/$id.binarycookies"
          "$L/Saved Application State/$id.savedState" "$L/WebKit/$id")
done
# app data except the word list, lookups and backups: library, translations, audio, …
SUPPORT="$L/Application Support/Hintline"
if [ -d "$SUPPORT" ]; then
  for f in "$SUPPORT"/* "$SUPPORT"/.[!.]*; do
    [ -e "$f" ] || continue
    case "$(basename "$f")" in vocabulary*.json|lookups.json|Backups) ;; *) PATHS+=("$f") ;; esac
  done
fi
# built-in voices (Kokoro, Supertonic) downloaded by the app
if [ -d "$L/Caches/qwen3-speech" ]; then
  while IFS= read -r d; do PATHS+=("$d"); done < <(find "$L/Caches/qwen3-speech" -maxdepth 3 -type d \
      \( -iname '*kokoro*' -o -iname '*supertonic*' \) -prune 2>/dev/null)
fi

echo "Hintline — удаление с этого Mac"
echo
FOUND=()
for p in "${PATHS[@]}"; do
  if [ -e "$p" ]; then FOUND+=("$p"); echo "  $(du -sh "$p" 2>/dev/null | cut -f1)	$p"; fi
done
KEYS=$(security dump-keychain 2>/dev/null | grep -c '"svce"<blob>="Hintline"' || true)
[ "${KEYS:-0}" -gt 0 ] && echo "  ключи API в Связке ключей: $KEYS"
[ ${#FOUND[@]} -eq 0 ] && [ "${KEYS:-0}" -eq 0 ] && echo "  (ничего не найдено)"
echo
echo "Остаются: словарь и его копии ($SUPPORT: vocabulary*.json, lookups.json, Backups),"
echo "          карточки в iCloud Drive / «Hintline» и сами книги PDF."
echo
if [ $DRY -eq 1 ]; then echo "Проверка (--dry-run): ничего не удалено."; exit 0; fi

read -r -p "Удалить программу и её компоненты (список выше)? Это нельзя отменить. [y/N] " a
[[ "$a" =~ ^[YyДд]$ ]] || { echo "Отменено, ничего не удалено."; exit 0; }

osascript -e 'quit app "Hintline"' >/dev/null 2>&1; sleep 1
for id in "${IDS[@]}"; do defaults delete "$id" >/dev/null 2>&1; done
for p in "${FOUND[@]}"; do rm -rf "$p" && echo "удалено: $p"; done
while security delete-generic-password -s Hintline >/dev/null 2>&1; do echo "удалён ключ из Связки ключей"; done
[ -d "$L/Caches/qwen3-speech" ] && rmdir "$L/Caches/qwen3-speech"/* "$L/Caches/qwen3-speech" 2>/dev/null
echo
echo "Готово. Папку с исходниками (например ~/Hintline) скрипт не трогает — удалите её сами, если не нужна."
echo "Словарь, карточки и книги на месте: после новой установки программа подхватит их сама."
echo "На iPhone: удерживайте значок Hint Cards → «Удалить приложение» (карточки в iCloud останутся)."
