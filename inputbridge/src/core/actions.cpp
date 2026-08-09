#include "actions.h"

#include <linux/input-event-codes.h>

namespace zephyr {

const char *actionName(Action a) {
    switch (a) {
    case Action::Up:        return "dpadUp";
    case Action::Down:      return "dpadDown";
    case Action::Left:      return "dpadLeft";
    case Action::Right:     return "dpadRight";
    case Action::Confirm:   return "confirm";
    case Action::Back:      return "back";
    case Action::Alt:       return "alt";
    case Action::Menu:      return "menu";
    case Action::ShoulderL: return "shoulderL";
    case Action::ShoulderR: return "shoulderR";
    case Action::Start:     return "start";
    case Action::Select:    return "select";
    case Action::Guide:     return "guide";
    case Action::None:      break;
    }
    return "none";
}

bool isNavigation(Action a) {
    switch (a) {
    case Action::Up:
    case Action::Down:
    case Action::Left:
    case Action::Right:
        return true;
    default:
        return false;
    }
}

Action mapGamepadButton(std::uint16_t code) {
    switch (code) {
    // Face cluster. BTN_SOUTH is the bottom button on every in-tree driver:
    // A on Xbox, Cross on DualSense, B on a Switch Pro pad in its native
    // orientation. Binding confirm to position rather than letter is what
    // makes this correct across all three.
    case BTN_SOUTH: return Action::Confirm;
    case BTN_EAST:  return Action::Back;
    case BTN_WEST:  return Action::Alt;
    case BTN_NORTH: return Action::Menu;

    case BTN_TL: return Action::ShoulderL;
    case BTN_TR: return Action::ShoulderR;

    case BTN_START:  return Action::Start;
    case BTN_SELECT: return Action::Select;
    case BTN_MODE:   return Action::Guide;

    // Pads that report the D-pad as discrete keys rather than a hat axis.
    case BTN_DPAD_UP:    return Action::Up;
    case BTN_DPAD_DOWN:  return Action::Down;
    case BTN_DPAD_LEFT:  return Action::Left;
    case BTN_DPAD_RIGHT: return Action::Right;

    default: return Action::None;
    }
}

namespace {

constexpr std::uint16_t kValveVendor = 0x28de;
constexpr std::uint16_t kSteamPuckProduct = 0x1304;

// Firmware lizard-mode bindings with Steam not running (no driver, no
// hidraw). Confirmed against the public Steam Controller lizard table:
//   stick / left-pad click -> arrows
//   A                     -> Enter
//   B / Start             -> Escape
//   Back / View           -> Tab
//   RT full               -> mouse left  (BTN_LEFT on mouse node)
//   LT full               -> mouse right (BTN_RIGHT on mouse node)
//   right pad             -> pointer motion (not mapped to actions)
// X, Y, and bumpers are inert in lizard mode -- accepted limit.
Action steamPuckKey(std::uint16_t code) {
    switch (code) {
    case KEY_UP:    return Action::Up;
    case KEY_DOWN:  return Action::Down;
    case KEY_LEFT:  return Action::Left;
    case KEY_RIGHT: return Action::Right;

    case KEY_ENTER:
    case KEY_KPENTER: return Action::Confirm;

    case KEY_ESC:  return Action::Back;
    case KEY_TAB:  return Action::Select;

    case BTN_LEFT:  return Action::Confirm;
    case BTN_RIGHT: return Action::Back;

    default: return Action::None;
    }
}

} // namespace

bool isLizardDevice(std::uint16_t vendor, std::uint16_t product) {
    return vendor == kValveVendor && product == kSteamPuckProduct;
}

Action mapLizardKey(std::uint16_t vendor, std::uint16_t product, std::uint16_t code) {
    if (vendor == kValveVendor && product == kSteamPuckProduct)
        return steamPuckKey(code);
    return Action::None;
}

} // namespace zephyr
