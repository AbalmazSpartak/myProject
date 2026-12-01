#!/bin/bash
# Снимок экрана подключённого iPhone (iOS 17+). Использование: scripts/phone_snap.sh <название>
# Файлы: ~/LexiStreamSnaps/<дата-время>-<название>.png
set -euo pipefail
NAME="${1:-screen}"
UDID=$(idevice_id -l | head -n 1)
OUT_DIR="$HOME/LexiStreamSnaps"
mkdir -p "$OUT_DIR"
FILE="$OUT_DIR/$(date +%Y%m%d-%H%M%S)-${NAME}.png"
pymobiledevice3 developer dvt screenshot --udid "$UDID" "$FILE" >/dev/null 2>&1
echo "$FILE"
