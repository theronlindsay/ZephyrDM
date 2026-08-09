// Normalized action vocabulary for the greeter.
//
// The QML layer never sees a raw button code. It sees "confirm" and "dpadUp",
// so an Xbox pad, a DualSense and a Switch Pro controller all drive the same
// UI without the UI knowing which is attached.
#pragma once

#include <cstdint>

namespace zephyr {

enum class Action : int {
    None = 0,
    Up, Down, Left, Right,
    Confirm, Back, Alt, Menu,
    ShoulderL, ShoulderR,
    Start, Select, Guide,
};

// Stable strings; these cross into QML and into config files, so treat them
// as API and do not rename casually.
const char *actionName(Action a);

// Navigation actions auto-repeat when held; discrete actions never do.
bool isNavigation(Action a);

// Maps a kernel gamepad button to an action, per
// Documentation/input/gamepad.rst. Mapping is by physical position rather than
// printed label, which is why one table serves every in-tree driver.
Action mapGamepadButton(std::uint16_t code);

// --- Lizard-mode pseudo-gamepads -------------------------------------------
//
// Some controllers have no kernel gamepad driver and only ever emit keyboard
// and mouse events -- notably the Steam Controller puck (28de:1304), which is
// driven by Steam over hidraw and so is inert at a login screen.
//
// For a known-good vendor/product we accept its keyboard events as controller
// input. This is deliberately scoped by device ID: a real keyboard must never
// be treated this way, or every keystroke would flip the greeter into gamepad
// mode.
bool isLizardDevice(std::uint16_t vendor, std::uint16_t product);

// Maps a lizard-mode keyboard or mouse button code. Mouse buttons are EV_KEY
// codes (BTN_LEFT / BTN_RIGHT) on the companion mouse node.
Action mapLizardKey(std::uint16_t vendor, std::uint16_t product, std::uint16_t code);

} // namespace zephyr
