#!/usr/bin/env bash
# Render docs/diagrams/*.svg to share copies next to the source:
#   <name>.png  2x scale, for WhatsApp / chat previews
#   <name>.pdf  one page sized to the diagram, for decks and printing
#
# The .svg stays the source of truth (and the file GitHub renders); the PNG and
# PDF are build output and are git-ignored. Needs a Chrome/Chromium binary; set
# CHROME to override.
set -euo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
chrome=${CHROME:-$(command -v google-chrome || command -v chromium || true)}
[ -n "$chrome" ] || {
  echo "no Chrome/Chromium found; set CHROME=/path/to/chrome" >&2
  exit 1
}

status=0
for svg in "$dir"/*.svg; do
  [ -e "$svg" ] || continue

  # Root viewBox is the canvas size in CSS px: viewBox="0 0 <w> <h>".
  read -r w h < <(grep -o 'viewBox="0 0 [0-9]* [0-9]*"' "$svg" | head -1 |
    awk -F'[" ]+' '{print $4, $5}')
  if [ -z "${w:-}" ] || [ -z "${h:-}" ]; then
    echo "skip $(basename "$svg"): no root viewBox" >&2
    status=1
    continue
  fi

  # A page wrapper is required for PDF: loading the SVG directly prints it at
  # its intrinsic size on a Letter/A4 page and clips it.
  page=$(mktemp --suffix=.html)
  cat >"$page" <<HTML
<!doctype html><meta charset="utf-8">
<style>
  @page { size: ${w}px ${h}px; margin: 0 }
  html, body { margin: 0; padding: 0; background: #fff }
  img { display: block; width: ${w}px; height: ${h}px }
</style>
<img src="file://${svg}" alt="">
HTML

  out=${svg%.svg}
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --no-sandbox \
    --force-device-scale-factor=2 --window-size="$w,$h" \
    --screenshot="$out.png" "file://$page" >/dev/null 2>&1
  "$chrome" --headless=new --disable-gpu --no-sandbox --no-pdf-header-footer \
    --print-to-pdf="$out.pdf" "file://$page" >/dev/null 2>&1
  rm -f "$page"

  printf '%-10s %s x%s  %s\n' "$(basename "$out").png" "$w" 2 \
    "($(du -h "$out.png" | cut -f1))"
  printf '%-10s %s x1  %s\n' "$(basename "$out").pdf" "$w" \
    "($(du -h "$out.pdf" | cut -f1))"
done
exit "$status"
