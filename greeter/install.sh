#!/usr/bin/env bash
# Install the ZephyrDM SDDM theme, activate it, and enable greeter gamepad input.
#
# What this does:
#   1. Copy greeter/ → /usr/share/sddm/themes/zephyrdm
#   2. Write /etc/sddm.conf.d/99-zephyrdm.conf  (Current=zephyrdm)
#   3. Point display-manager.service at SDDM; enable sddm, disable plasmalogin
#   4. Build & install gpfwd + greeter-inputd (controllers work at the login screen)
#   5. Enable zephyrdm-input.service (runs gpfwd only while the greeter is up)
#   6. Install udev rules + restorecon when SELinux is present
#      (ad-hoc copies: use greeter/sync-theme.sh so labels stay usr_t)
#
# Usage:
#   ./install.sh
#   ./install.sh --yes
#
# Re-run after theme or input-bridge changes.
# Needs root — uses pkexec (GUI) or sudo.

set -euo pipefail

SRC="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
REPO="$(cd "$SRC/.." && pwd)"
SPIKE="$REPO/inputbridge/spike"
DEST=/usr/share/sddm/themes/zephyrdm
LIBEXEC=/usr/libexec/zephyrdm
DROPIN_DIR=/etc/sddm.conf.d
DROPIN="$DROPIN_DIR/99-zephyrdm.conf"
SERVICE_SRC="$SRC/system/zephyrdm-input.service"
INPUTD_SRC="$SRC/system/zephyrdm-greeter-inputd"
UDEV_SRC="$SRC/system/70-zephyrdm-input.rules"
ASSUME_YES=0

for arg in "$@"; do
    case "$arg" in
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help)
            sed -n '2,22p' "$0" | sed 's/^# \?//'
            exit 0
            ;;
        *)
            echo "unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

if [[ ! -f "$SRC/Main.qml" || ! -f "$SRC/metadata.desktop" ]]; then
    echo "error: $SRC does not look like the ZephyrDM greeter tree" >&2
    exit 1
fi

if [[ "$(id -u)" -ne 0 ]]; then
    if command -v pkexec >/dev/null 2>&1 && [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
        exec pkexec "$SRC/install.sh" ${ASSUME_YES:+--yes}
    fi
    exec sudo "$SRC/install.sh" ${ASSUME_YES:+--yes}
fi

if [[ "$ASSUME_YES" -ne 1 ]]; then
    echo "This will:"
    echo "  • install theme     -> $DEST"
    echo "  • set active theme  -> $DROPIN"
    echo "  • install gpfwd     -> $LIBEXEC (greeter controller support)"
    echo "  • enable zephyrdm-input.service"
    echo "  • enable SDDM / disable plasmalogin"
    echo
    read -r -p "Continue? [y/N] " reply
    [[ "$reply" == [yY] ]] || exit 1
fi

if ! rpm -q sddm >/dev/null 2>&1 && ! command -v sddm-greeter-qt6 >/dev/null 2>&1; then
    echo "error: SDDM does not appear to be installed" >&2
    exit 1
fi

echo "== building gpfwd"
if [[ ! -d "$SPIKE" ]]; then
    echo "error: missing $SPIKE" >&2
    exit 1
fi
# Build as the invoking user when possible (root tree may lack write to spike)
if [[ -n "${PKEXEC_UID:-}" ]]; then
    build_user="$(getent passwd "$PKEXEC_UID" | cut -d: -f1)"
elif [[ -n "${SUDO_USER:-}" ]]; then
    build_user="$SUDO_USER"
else
    build_user=""
fi
if [[ -n "$build_user" && "$build_user" != root ]]; then
    runuser -u "$build_user" -- make -C "$SPIKE" -B gpfwd
else
    make -C "$SPIKE" -B gpfwd
fi
[[ -x "$SPIKE/gpfwd" ]] || { echo "error: gpfwd build failed" >&2; exit 1; }

echo "== installing theme -> $DEST"
rm -rf "$DEST"
mkdir -p "$DEST"
cp -a "$SRC"/. "$DEST"/
rm -rf "$DEST/system"
rm -f "$DEST/preview.sh" "$DEST/install.sh" "$DEST/install-system.sh"

if command -v restorecon >/dev/null 2>&1; then
    restorecon -Rv "$DEST" || true
fi

echo "== installing greeter input helper -> $LIBEXEC"
mkdir -p "$LIBEXEC"
install -m 0755 "$SPIKE/gpfwd" "$LIBEXEC/gpfwd"
install -m 0755 "$INPUTD_SRC" "$LIBEXEC/zephyrdm-greeter-inputd"
if command -v restorecon >/dev/null 2>&1; then
    restorecon -Rv "$LIBEXEC" || true
fi

echo "== smoke-testing gpfwd (GameSir / xpad)"
smoke="$(mktemp)"
# Brief scan+grab; must list Generic X-Box pad and must NOT list LIZARD.
if timeout 1 "$LIBEXEC/gpfwd" >"$smoke" 2>&1 || [[ $? -eq 124 ]]; then
    cat "$smoke"
    if ! grep -q 'Generic X-Box pad' "$smoke"; then
        echo "warning: GameSir (Generic X-Box pad) not seen by gpfwd — is the dongle plugged in?" >&2
    fi
    if grep -q 'LIZARD' "$smoke"; then
        echo "error: gpfwd still grabbing Steam lizard nodes" >&2
        rm -f "$smoke"
        exit 1
    fi
    if grep -q 'Microsoft X-Box 360 pad' "$smoke"; then
        echo "error: gpfwd grabbed Steam virtual pad (28de:*)" >&2
        rm -f "$smoke"
        exit 1
    fi
else
    echo "warning: gpfwd smoke test failed to start" >&2
    cat "$smoke" >&2 || true
fi
rm -f "$smoke"

echo "== installing systemd unit"
install -m 0644 "$SERVICE_SRC" /etc/systemd/system/zephyrdm-input.service
systemctl daemon-reload
systemctl enable zephyrdm-input.service >/dev/null
# Start now only if sddm is already the active DM (harmless if not)
systemctl restart zephyrdm-input.service 2>/dev/null || systemctl start zephyrdm-input.service 2>/dev/null || true

echo "== installing udev rules"
install -m 0644 "$UDEV_SRC" /etc/udev/rules.d/70-zephyrdm-input.rules
udevadm control --reload 2>/dev/null || true
udevadm trigger --subsystem-match=input 2>/dev/null || true

# Optional: let user sddm read joysticks if a future in-process bridge needs it
if getent passwd sddm >/dev/null && getent group input >/dev/null; then
    usermod -aG input sddm 2>/dev/null || true
    echo "== added sddm to group input"
fi

echo "== writing $DROPIN"
mkdir -p "$DROPIN_DIR"
# Remove older drop-in name if present
rm -f "$DROPIN_DIR/10-zephyrdm.conf"
cat >"$DROPIN" <<'EOF'
[Theme]
Current=zephyrdm
EOF
if command -v restorecon >/dev/null 2>&1; then
    restorecon -v "$DROPIN" || true
fi

if [[ -d /etc/systemd/system ]]; then
    ln -sfn /usr/lib/systemd/system/sddm.service \
        /etc/systemd/system/display-manager.service
    echo "== display-manager.service -> sddm.service"
fi

systemctl enable sddm.service >/dev/null 2>&1 || true
systemctl disable plasmalogin.service >/dev/null 2>&1 || true
echo "== sddm enabled; plasmalogin disabled (if present)"

echo
echo "Theme:   $DEST"
echo "Input:   $LIBEXEC/gpfwd  (via zephyrdm-input.service)"
echo "Active:  $(cat "$DROPIN")"
echo "Service: $(systemctl is-enabled zephyrdm-input.service 2>/dev/null || echo unknown)"
echo
echo "Reboot (or log out to the greeter) to test controllers at login."
echo "gpfwd runs only while sddm-greeter is up, so games keep their pads."
echo "Preview: $SRC/preview.sh"
