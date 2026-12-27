#!/usr/bin/env bash
set -euo pipefail

choice="$(printf 'screen\narea\nwindow\n' | tofi \
  --prompt-text 'screenshot: ' \
  --width 190 \
  --height 112 \
  --padding-top 10 \
  --padding-bottom 10 \
  --padding-left 14 \
  --padding-right 14)" || exit 0
case "$choice" in
  screen|area|window) ;;
  *) exit 0 ;;
esac

mkdir -p "$HOME/Desktop"
file="$HOME/Desktop/screenshot_$(date +%Y-%m-%d_%H-%M-%S).png"

# Give tofi a brief moment to close before capturing
sleep 0.2
exec grimshot --notify savecopy "$choice" "$file"
