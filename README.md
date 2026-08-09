# ZephyrDM

Gamepad-first SDDM greeter with a keyboard fallback. Big tiles, PIN / on-screen keyboard, session picker, and optional controller forwarding so pads work at the login screen.

## Will this work on my distro?

**Mostly yes** — if you already use **SDDM with Qt 6**.

| Piece | Portability |
| --- | --- |
| Theme (`greeter/*.qml`, fonts, assets) | Any distro with **SDDM + Qt 6** (`sddm-greeter-qt6`) |
| `theme.conf` / enabling the theme | Same on all distros (`/etc/sddm.conf.d/`) |
| Controller input (`gpfwd` + systemd unit) | Any systemd distro with a C toolchain; tested on Fedora |
| **Back to session** after *Switch user* | Needs Plasma’s `org.kde.plasma.private.sessions` (KDE). Without it the greeter still runs; that button is simply unavailable |
| Full `greeter/install.sh` | Oriented toward Fedora/RHEL (SELinux `restorecon`, disables `plasmalogin`). Theme-only install works elsewhere |

**Requirements**

- SDDM with **Qt 6** greeter (`Theme-API=2.0`, `QtVersion=6` in metadata)
- Wayland or X11 session as provided by your SDDM setup
- Testing is done on Wayland and X11 is not supported
- For controllers at the greeter: `gcc`/`make`, `/dev/uinput`, systemd (for the helper service)

**Not supported:** older Qt 5–only SDDM packages, non-SDDM display managers (GDM, LightDM, etc.) without a separate port.

## Quick start (Fedora / similar)

From the repo:

```bash
./greeter/install.sh
```

That will:

1. Install the theme to `/usr/share/sddm/themes/zephyrdm`
2. Set `Current=zephyrdm` in `/etc/sddm.conf.d/99-zephyrdm.conf`
3. Build and install `gpfwd` + enable `zephyrdm-input.service`
4. Prefer SDDM as the display manager (and disable `plasmalogin` if present)
5. Run `restorecon` when SELinux is enabled

Reboot (or log out to the greeter) to test.

Non-interactive:

```bash
./greeter/install.sh --yes
```

## Theme-only install (any SDDM Qt 6 distro)

If you only want the greeter UI (no controller helper):

```bash
sudo mkdir -p /usr/share/sddm/themes/zephyrdm
sudo cp -a greeter/. /usr/share/sddm/themes/zephyrdm/
sudo rm -rf /usr/share/sddm/themes/zephyrdm/system
sudo rm -f /usr/share/sddm/themes/zephyrdm/{install.sh,preview.sh,sync-theme.sh,install-system.sh}

sudo tee /etc/sddm.conf.d/99-zephyrdm.conf >/dev/null <<'EOF'
[Theme]
Current=zephyrdm
EOF
```

On **SELinux** systems (Fedora, RHEL, …), relabel after every copy or the greeter cannot read the files and falls back to the embedded theme:

```bash
sudo restorecon -Rv /usr/share/sddm/themes/zephyrdm
```

Or use the sync helper (copy + restorecon):

```bash
./greeter/sync-theme.sh
```

Enable SDDM however your distro documents it (`systemctl enable --now sddm`, or the equivalent).

## Updating the theme after edits

```bash
./greeter/sync-theme.sh
```

Prefer this over a raw `sudo cp` on SELinux hosts.

## Preview without logging out

```bash
./greeter/preview.sh
```

Needs `sddm-greeter-qt6` (or `sddm-greeter`). Starts `gpfwd` alongside the greeter so controller input can be tested. Quit Steam first if you use a Steam Controller in lizard mode.

## Configuration

Edit `/usr/share/sddm/themes/zephyrdm/theme.conf` (or the copy in this repo before syncing):

| Key | Meaning |
| --- | --- |
| `ForceMode` | `auto` \| `keyboard` \| `gamepad` |
| `Accent` | Accent colour (e.g. `#00b4d8`) |
| `ColorScheme` | `dark` \| `light` |
| `DefaultDesktopSession` | Optional substring match for the desktop session |
| `DefaultGamepadSession` | Optional substring match for the gamepad/Steam session |
| `ShowHints` | `true` \| `false` — on-screen button hints |

In the greeter: **F1** gamepad mode, **F2** keyboard mode, **F3** toggle light/dark.

## Controllers at login

The QML theme maps keyboard-like events (D-pad, A/B/Y, …). `gpfwd` grabs supported pads at the greeter and forwards those events, then stops when a session starts so games keep their controllers.

Installed by `install.sh` as:

- `/usr/libexec/zephyrdm/gpfwd`
- `zephyrdm-input.service` (bound to the greeter lifetime)
- `70-zephyrdm-input.rules`

Without this stack, keyboard/mouse login still works; gamepads may not.

## Switch user

If you open the greeter via **Switch user** while a desktop is already running:

- Prefer **Back to session** in the footer (or **B** / **Esc** when that path applies)
- On KDE this uses Plasma’s session switcher; elsewhere use **Ctrl+Alt+F7** (or whichever VT holds your session)

If the theme fails to load after a manual copy on Fedora, fix labels with `restorecon` / `sync-theme.sh` as above.

## Layout

```
greeter/           SDDM theme (QML, assets, font, install + sync scripts)
inputbridge/       Controller forwarder (gpfwd spike + future plugin work)
docs/              Design / milestone notes
```

## License

GPL-3.0-or-later (see `greeter/metadata.desktop`).
