#!/usr/bin/env bash
# Preview the ZephyrDM greeter without logging out.
#
# Starts gpfwd alongside the greeter so GameSir / Steam Controller lizard
# input is grabbed and forwarded as keys the QML theme already handles.
#
#   ./preview.sh

set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$ROOT/.." && pwd)"
SPIKE="$REPO/inputbridge/spike"
GREETER="$(command -v sddm-greeter-qt6 || command -v sddm-greeter || true)"

if [[ -z "$GREETER" ]]; then
    echo "sddm-greeter-qt6 not found. Install sddm." >&2
    exit 1
fi

# Quit Steam so the puck stays in lizard mode and gpfwd can grab it.
if pgrep -x steam >/dev/null 2>&1; then
    echo "WARNING: Steam is running — it steals the Steam Controller."
    echo "         Quit Steam for lizard-mode input in the preview."
fi

make -C "$SPIKE" gpfwd >/dev/null

GPFWD_LOG="${GPFWD_LOG:-/tmp/zephyr-gpfwd.log}"
"$SPIKE/gpfwd" >"$GPFWD_LOG" 2>&1 &
GPFWD_PID=$!
# shellcheck disable=SC2064
trap 'kill "$GPFWD_PID" 2>/dev/null || true' EXIT

sleep 0.3
if ! kill -0 "$GPFWD_PID" 2>/dev/null; then
    echo "gpfwd failed to start:" >&2
    cat "$GPFWD_LOG" >&2
    exit 1
fi

echo "Theme : $ROOT"
echo "gpfwd : pid $GPFWD_PID  (log $GPFWD_LOG)"
echo "Running: $GREETER --test-mode --theme $ROOT"
echo
echo "Controllers: GameSir (xpad) and Steam Controller (lizard) via gpfwd."
echo "Hotkeys: F1 gamepad · F2 keyboard · F3 theme"
echo "Quit Steam if the Steam Controller does nothing."
echo
exec "$GREETER" --test-mode --theme "$ROOT" "$@"
