#!/usr/bin/env bash
# Steam Controller lizard-mode mapper.
#
# The old timed logger treated stick drift and trackpad motion as button
# presses, because in lizard mode the stick *is* the arrow keys and the right
# pad *is* a mouse. This script now runs mapsteam instead: it waits for a
# deliberate press, ignores arrow-key noise on face/menu buttons, and writes
# JSON.
#
# Usage:
#   ./capture-steam.sh              # guided session -> steam-lizard-map.json
#   ./capture-steam.sh --raw        # old noisy gpprobe stream (debug only)

set -uo pipefail

ROOT="$(dirname "$(readlink -f "$0")")"
ID="${ID:-28de:1304}"
OUT="${OUT:-$ROOT/steam-lizard-map.json}"

if pgrep -x steam >/dev/null 2>&1; then
    echo "WARNING: Steam is running. It takes the pad out of lizard mode."
    echo "         Quit Steam before mapping."
    echo
    read -rp "Continue anyway? [y/N] " reply
    [[ "$reply" == [yY] ]] || exit 1
fi

if [[ "${1:-}" == "--raw" ]]; then
    PROBE="$ROOT/gpprobe"
    [[ -x "$PROBE" ]] || { echo "gpprobe not found; run 'make' first" >&2; exit 1; }
    echo "Raw stream (includes stick/trackpad motion). Ctrl-C to stop."
    echo "Prefer plain ./capture-steam.sh for building the map."
    exec "$PROBE" --capture "$ID" --keys-only
fi

MAPPER="$ROOT/mapsteam"
[[ -x "$MAPPER" ]] || { echo "mapsteam not found; run 'make' first" >&2; exit 1; }

echo "Mapping $ID -> $OUT"
echo "For each prompt: press the control once, or Enter to skip."
echo "Stick/trackpad motion is ignored except on the dpad/pad steps."
echo
exec "$MAPPER" --id "$ID" --out "$OUT"
