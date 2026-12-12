#!/bin/bash
# A/B test of German voices. Copy one paragraph of the book (⌘C) first, then run:
#   bash ~/Hintline/Tools/tts_ab.sh            — all engines, fresh text from the clipboard
#   bash ~/Hintline/Tools/tts_ab.sh supertonic — only these engines, same text as last time
cd ~/Hintline
TEXT=Tools/ab_text.txt
OUT=~/Desktop/TTS-AB
ENGINES="${1:-kokoro,magpie,supertonic}"
if [ -z "$1" ] || [ ! -s "$TEXT" ]; then pbpaste > "$TEXT"; fi
if [ ! -s "$TEXT" ]; then echo "Буфер обмена пуст: скопируйте абзац (⌘C) и запустите снова."; exit 1; fi
echo "Текст для теста: $(wc -w < "$TEXT") слов"
echo "Сборка теста…"
HINTLINE_TTSAB=1 swift build -c release --product tts-ab 2>&1 | tail -5 || exit 1
# MLX (used inside Magpie) needs its Metal shader library next to the program
BUILD_DIR="$PWD/.build" bash .build/checkouts/speech-swift/scripts/build_mlx_metallib.sh release || exit 1
# Each engine in its own process: a crash inside one model does not stop the others.
for E in ${ENGINES//,/ }; do
  if [ "$E" = "supertonic" ]; then
    # Neural Engine first; if that crashes too, the CPU
    .build/release/tts-ab "$TEXT" "$OUT" supertonic \
      || { echo "Supertonic на Neural Engine упал — пробую на CPU…"; SUPERTONIC_UNITS=cpu .build/release/tts-ab "$TEXT" "$OUT" supertonic; } \
      || echo "Supertonic не запустился ни так, ни так."
  else
    .build/release/tts-ab "$TEXT" "$OUT" "$E" || echo "$E упал, иду дальше."
  fi
done
open "$OUT"
