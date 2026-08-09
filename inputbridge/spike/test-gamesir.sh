#!/usr/bin/env bash
# Verify GameSir (xpad) is visible the way gpfwd expects — not X11 xinput.
set -euo pipefail

echo "== GameSir / xpad probe =="
echo "Note: Linux uses the kernel xpad driver + evdev nodes."
echo "      X11 'xinput' is unrelated (that's the X Input extension)."
echo

dongle="$(readlink -f /dev/input/by-id/*GameSir*event-joystick 2>/dev/null | head -1 || true)"
if [[ -z "${dongle:-}" ]]; then
    echo "FAIL: no GameSir *event-joystick symlink under /dev/input/by-id" >&2
    exit 1
fi

name="$(cat /sys/class/input/$(basename "$dongle")/device/name 2>/dev/null || echo '?')"
driver="$(udevadm info -q property -n "$dongle" 2>/dev/null | sed -n 's/^ID_USB_DRIVER=//p')"
echo "node:   $dongle"
echo "name:   $name"
echo "driver: ${driver:-unknown}"

if [[ "$driver" != "xpad" ]]; then
    echo "WARN: expected ID_USB_DRIVER=xpad (GameSir Xbox-compatible dongle)" >&2
fi

echo
echo "== gpfwd classification (gpprobe) =="
SPIKE="$(cd "$(dirname "$0")" && pwd)"
if [[ ! -x "$SPIKE/gpprobe" ]]; then
    make -C "$SPIKE" gpprobe
fi
# Root can open all nodes; without root we still see uaccess-readable gamepads.
out="$("$SPIKE/gpprobe" 2>/dev/null || true)"
echo "$out" | grep -E 'GAMEPAD|Generic X-Box|GameSir|3537' || true
if ! echo "$out" | grep -q 'Generic X-Box pad'; then
    echo "FAIL: gpprobe did not classify Generic X-Box pad as GAMEPAD" >&2
    echo "$out" | tail -30
    exit 1
fi
echo
echo "OK: GameSir enumerates as Generic X-Box pad and classifies as GAMEPAD."
echo "    gpfwd must be running at the greeter for it to reach QML (see"
echo "    zephyrdm-input.service / /var/log/zephyrdm-gpfwd.log)."
