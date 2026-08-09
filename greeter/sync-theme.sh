#!/usr/bin/env bash
# Copy the greeter tree into the live SDDM theme and fix SELinux labels.
# Plain `cp` leaves files as unlabeled_t — the greeter then cannot read them
# and silently falls back to the embedded theme (common after Switch user).
set -euo pipefail
SRC="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
DEST=/usr/share/sddm/themes/zephyrdm

run() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

run mkdir -p "$DEST"
run cp -a "$SRC"/. "$DEST"/
run rm -rf "$DEST/system"
run rm -f "$DEST/preview.sh" "$DEST/install.sh" "$DEST/install-system.sh" "$DEST/sync-theme.sh"

if command -v restorecon >/dev/null 2>&1; then
    run restorecon -Rv "$DEST"
fi

echo "Synced -> $DEST"
ls -Z "$DEST/Main.qml" 2>/dev/null || true
