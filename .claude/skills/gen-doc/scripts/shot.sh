#!/usr/bin/env bash
# Screenshot an HTML page the way a reader first meets it: shot.sh [--tall] <page.html|url> [out-prefix]
# Writes <prefix>-first.png (first screen, 1400x1300), <prefix>-full.png (1400x6000) and
# <prefix>-dark.png (first screen, dark theme). Look at all three with the Read tool.
# --tall: long pages. Instead of -full.png, renders 1400 x ${SHOT_TALL_H:-40000} once and writes <prefix>-part-N.png
#         crops of 4000 px each, dropping blank parts at the end (needs python3 + PIL). It warns if the page
#         runs past the window; raise SHOT_TALL_H then.
# Tip: append ?query test hooks to file:// URLs (e.g. an animation's ?mv=<scene>:<t>), and run any hand-written
# chromium call under bash: zsh does not word-split a "$FLAGS" variable, so flags like --force-dark-mode get lost.
set -euo pipefail
tall=0
if [ "${1:-}" = --tall ]; then tall=1; shift; fi
src=${1:?usage: shot.sh [--tall] <page.html|url> [out-prefix]}
prefix=${2:-${CLAUDE_SCRATCH:-/tmp}/gen-doc-shot}
case "$src" in http*|file:*) url=$src ;; *) url="file://$(realpath "$src")" ;; esac
chrome=$(command -v chromium || command -v chromium-browser || command -v google-chrome || true)
[ -n "$chrome" ] || { echo "no chromium found" >&2; exit 2; }
run() { timeout 120 "$chrome" --headless --no-sandbox --disable-gpu --hide-scrollbars --virtual-time-budget=1500 "$@" >/dev/null 2>&1; }
run --window-size=1400,1300 --screenshot="$prefix-first.png" "$url"
if [ $tall = 1 ]; then
  run --window-size=1400,"${SHOT_TALL_H:-40000}" --screenshot="$prefix-tall.png" "$url"
  python3 - "$prefix" <<'EOF'
import sys
from PIL import Image
p = sys.argv[1]
im = Image.open(p + "-tall.png").convert("RGB")
H, step, n = im.height, 4000, 0
for top in range(0, H, step):
    part = im.crop((0, top, im.width, min(H, top + step)))
    lo, hi = part.convert("L").getextrema()
    if hi - lo < 4:          # uniform: past the end of the page
        break
    n += 1
    part.save(f"{p}-part-{n}.png")
print(f"{n} parts")
if n * step >= H:
    lo, hi = im.crop((0, H - 200, im.width, H)).convert("L").getextrema()
    if hi - lo >= 4:
        print(f"warning: content reaches the bottom of the {H}px window; raise SHOT_TALL_H", file=sys.stderr)
EOF
  rm -f "$prefix-tall.png"
else
  run --window-size=1400,6000 --screenshot="$prefix-full.png" "$url"
fi
run --window-size=1400,1300 --force-dark-mode --blink-settings=preferredColorScheme=0 --screenshot="$prefix-dark.png" "$url"
ls -1 "$prefix"-*.png
