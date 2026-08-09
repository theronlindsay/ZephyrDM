# Milestone 1 — Input bridge spike: findings

Test system: Fedora Linux 44 (KDE Plasma Desktop Edition), x86_64, kernel 7.1.5,
Qt 6.11.1, SELinux **Enforcing**, non-atomic (`/run/ostree-booted` absent).

---

## 1. The display manager is not SDDM

This is the largest deviation from the project brief.

Fedora 44 KDE ships **`plasma-login-manager` 6.7.3** (`/usr/bin/plasmalogin`), KDE's
SDDM successor. `display-manager.service` → `plasmalogin.service`. There is no
`sddm` user and no `/usr/share/sddm/themes`.

Critically, **plasmalogin has no theme system**. Its QML is compiled into the
greeter binary as a Qt resource:

```
$ strings /usr/libexec/plasma-login-greeter | grep qrc:
qrc:/qt/qml/org/kde/plasma/login/Main.qml
Main 254.0 Main.qml
Login 254.0 Login.qml
SessionButton 254.0 SessionButton.qml
```

No `themes/` directory, no `MainScript` key, no theme setting in
`/etc/plasmalogin.conf` or `/etc/plasmalogin.conf.d/`. A drop-in QML theme
cannot target it.

`sddm-0.21.0-13.fc44` remains available in the Fedora repositories and does ship
`/usr/share/sddm/themes` and `sddm-greeter-qt6`.

**Decision taken:** install SDDM and switch `display-manager.service` to it.
Accepted risk: SDDM is being phased out of Fedora KDE, so the greeter targets a
login manager on its way out on this distro. Revisit if plasmalogin ever grows a
plugin seam.

## 2. Qt Gamepad — brief confirmed correct

Only `qt5-qtgamepad-5.15.18` exists in the repos; there is no Qt 6 build. Since
the greeter is Qt 6, a custom input backend is mandatory, exactly as assumed.

## 3. Permissions — the brief's assumption is probably unnecessary

The brief expected to ship a udev rule or add the greeter user to the `input`
group. Neither looks necessary, because **systemd already ships the rule**:

```
/usr/lib/udev/rules.d/70-uaccess.rules:
SUBSYSTEM=="input", ENV{ID_INPUT_JOYSTICK}=="?*", TAG+="uaccess"

/usr/lib/udev/rules.d/73-seat-late.rules:
TAG=="uaccess", ENV{MAJOR}!="", RUN{builtin}+="uaccess"
```

Every joystick device is tagged `uaccess`, and logind grants an ACL to the user
owning the **active session on that seat**. Verified directly against a
synthetic pad:

```
crw-rw----+ 1 root input 13, 92 /dev/input/event28
user::rw-
user:theron:rw-      <- granted automatically by logind, no group membership
group::rw-
other::---
```

`theron` is *not* in the `input` group (`groups=wheel video render theron`) yet
reads the device fine. Non-joystick nodes stay denied — 19 of them — which is
correct and desirable: the greeter should not be able to read the keyboard's
event stream.

**Open item, requires a live greeter.** Greeter sessions have logind
`Class=greeter`. The remaining question is whether logind applies seat ACLs to a
greeter-class session the same way it does a user session. The mechanism and the
seat assignment are both confirmed present; what is unconfirmed is this one
policy detail. Fallback if it turns out not to hold: add the greeter user to
`input`, which is coarse (it grants keyboards too) — a scoped udev rule matching
`ID_INPUT_JOYSTICK` and granting the greeter group would be preferable.

## 4. udev's joystick tag is not trustworthy for classification

`/dev/input/event18` on this machine is a **Keychron keyboard** and is tagged
`ID_INPUT_JOYSTICK=1`. Anything selecting devices by that property would treat a
keyboard as a controller and flip the greeter into gamepad mode on a keystroke.

The probe classifies by capability bits instead — face-button cluster plus a
2-axis control — and correctly rejects it. Keep that approach.

## 5. Recommendation: libevdev/raw evdev, not SDL

**Recommend raw evdev.** Contrary to the brief's expectation that SDL's mapping
database would save significant effort:

- SDL's database exists mainly to paper over Windows/macOS HID differences. On
  Linux the in-tree drivers already normalize — `xpad`, `hid-playstation` and
  `hid-nintendo` all emit the kernel layout from
  `Documentation/input/gamepad.rst`. The three controller families named in the
  brief are precisely the three the kernel handles best.
- A single positional mapping table (`BTN_SOUTH` → confirm, and so on) covers
  them, because the kernel maps by physical position, not by printed label.
- The greeter must load before any user session exists; keeping SDL out of that
  path matters more than the mapping convenience.
- The spike needs **no dependency at all** — not even libevdev. It is libc plus
  kernel UAPI headers. `libevdev` is still worth adopting in the real plugin for
  its event-queue handling and `SYN_DROPPED` recovery, but it is a 60 KB library
  already installed, versus pulling in SDL.

Escape hatch if exotic controllers need per-device quirks: parse SDL's
`gamecontrollerdb.txt` as *data* (permissively licensed) without linking SDL.

## 6. Verified behaviour

Against a synthetic Xbox 360-layout pad (045e:028e) created via `/dev/uinput`:

```
[ZephyrDM Virtual Gamepad] confirm    press      <- BTN_SOUTH
[ZephyrDM Virtual Gamepad] confirm    release
[ZephyrDM Virtual Gamepad] back       press      <- BTN_EAST
[ZephyrDM Virtual Gamepad] back       release
[ZephyrDM Virtual Gamepad] dpadUp     press
[ZephyrDM Virtual Gamepad] dpadDown   press
[ZephyrDM Virtual Gamepad] dpadLeft   press
[ZephyrDM Virtual Gamepad] dpadRight  press
[ZephyrDM Virtual Gamepad] dpadRight  press      <- full stick deflection
[ZephyrDM Virtual Gamepad] disconnected (No such device)
```

Confirmed working: capability classification, per-axis range discovery, the
driver's `flat` hint honoured as deadzone (4096), **sub-deadzone drift of +2000
correctly emitting nothing**, full stick deflection emitting exactly one event
rather than repeating, and clean `ENODEV` disconnect handling.

## 7. Defects and design items found

- **Polling-based hotplug drops early input.** With a 2 s rescan the probe lost
  every event from a pad connected moments earlier. At a login screen the user
  plugs in a controller and immediately presses a button, so this is the common
  path, not an edge case. The production plugin must use a **udev monitor fd in
  the same poll set** — the brief already calls for this, and this is the
  concrete justification.
- **Inconsistent axis vs. button semantics.** Buttons emit press *and* release;
  axes emit only a press pulse. The QML API should model axis navigation as a
  repeating pulse, not as a button.
- **No held-direction auto-repeat.** Holding a stick fires once. A big-picture UI
  needs delayed auto-repeat (~400 ms, then ~80 ms) for list navigation.
- No physical gamepad is attached to the test machine; the Steam Controller Puck
  enumerates only as keyboard/mouse nodes. All results above come from the
  synthetic pad and should be re-confirmed against real hardware.

## 8. Decisions locked (2026-08-08)

1. **SDDM is the target.** Switch `display-manager.service` to SDDM; do not
   chase a plasmalogin theme API.
2. **Skip the greeter-user ACL proof for M1.** Password entry is the real PAM
   account password (no separate PIN). If greeter ACLs fail later, fall back to
   a joystick-scoped udev rule — not blanket `input` group membership.
3. **Steam Controller is required**, via firmware lizard mode (keyboard + mouse
   nodes). No hidraw driver.
4. **Backend is raw evdev** (libevdev optional in the production plugin). No SDL.

## 9. Real hardware results

### GameSir dongle (3537:103e) — works

Binds to `xpad` and enumerates as `Generic X-Box pad` on `/dev/input/event31`.
Classified correctly on the first try.

The dongle exposes **four** nodes — `GameSir-Dongle Keyboard`, `GameSir-Dongle
Mouse`, an unnamed vendor node, and the pad itself. Capability-bit
classification took only the pad. This is the second independent case (after the
Keychron) where selecting on `ID_INPUT_JOYSTICK` would have picked a keyboard.

**Bug this exposed.** The pad reports `flat=128` against a 65535-wide range —
0.2%, which is an `xpad` placeholder rather than a measurement. The original
code treated the driver hint as authoritative and only fell back to a computed
value when it was zero, so this pad would have got a 128-unit deadzone and
flipped the greeter into gamepad mode on ordinary stick drift. The synthetic pad
did not catch it because uinput let us report a sane `flat=4096`.

Fixed by treating the driver hint as a *floor* rather than a fallback:
`deadzone = max(flat, range * 0.24 / 2)`, giving 7864 on this pad. Real hardware
was required to find this.

### Steam Controller Puck (28de:1304) — lizard mode (by design)

Bound to **`hid-generic`**. The in-tree `hid-steam` driver matches only:

```
v000028DEp00001102   wired Steam Controller
v000028DEp00001142   SC wireless dongle
v000028DEp00001205   Steam Deck
```

`1304` is absent, so there is no gamepad node. The device enumerates as four
Mouse+Keyboard pairs (`event2`–`event9`), one per controller slot — lizard mode.
Steam is not running at the login screen, so this is the only path that works.

**Approach:** whitelist `28de:1304` nodes as a pseudo-gamepad. Map lizard keys
to normalized actions. Real keyboards are never treated this way.

| Physical            | Firmware emits     | Normalized |
| ------------------- | ------------------ | ---------- |
| Stick / left-pad    | arrow keys         | dpad*      |
| A                   | Enter              | confirm    |
| B / Start           | Escape             | back       |
| Back / View         | Tab                | select     |
| RT full             | BTN_LEFT (mouse)   | confirm    |
| LT full             | BTN_RIGHT (mouse)  | back       |
| Right pad           | pointer motion     | (pointer)  |

Accepted limits: X, Y, and bumpers are inert in lizard mode; right-pad motion
must not flip the greeter out of gamepad mode (M2 concern). In keyboardMode the
controller already works as a normal keyboard for password entry with no help
from the plugin.

## 10. Reproducing

```
cd inputbridge/spike
make              # builds gpprobe and virtgamepad, no dependencies
make test         # end-to-end against a synthetic controller
make capture      # guided Steam Controller lizard-mode capture
make install-tmp  # copy to /tmp so the greeter user can reach them
sudo -u sddm /tmp/gpprobe --perms
```

Note that `sudo -u sddm make perms` cannot work from a home directory: `/home`
is `drwx------`, so the greeter user cannot traverse to the Makefile. The
failure looks like a permission problem with input devices but is not one.
