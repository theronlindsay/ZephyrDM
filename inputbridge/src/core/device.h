// A single evdev node, translated into normalized actions.
#pragma once

#include "actions.h"

#include <cstdint>
#include <functional>
#include <string>

#include <linux/input.h>

namespace zephyr {

enum class DeviceKind {
    Ignored,   // not something we take input from
    Gamepad,   // real gamepad: face buttons plus a 2-axis control
    Lizard,    // keyboard/mouse node of a whitelisted controller
};

struct ActionEvent {
    Action      action;
    bool        pressed;
    bool        repeat;      // synthesized by auto-repeat, not a physical press
    std::string deviceName;
};

using ActionSink = std::function<void(const ActionEvent &)>;

class InputDevice {
public:
    InputDevice() = default;
    ~InputDevice();

    InputDevice(const InputDevice &) = delete;
    InputDevice &operator=(const InputDevice &) = delete;
    InputDevice(InputDevice &&other) noexcept;
    InputDevice &operator=(InputDevice &&other) noexcept;

    // Returns false without side effects if the node cannot be opened or is
    // not a device we care about. errno is preserved for the caller.
    bool open(const std::string &node);
    void close();

    bool valid() const { return m_fd >= 0; }
    int  fd() const { return m_fd; }

    const std::string &node() const { return m_node; }
    const std::string &name() const { return m_name; }
    DeviceKind kind() const { return m_kind; }
    std::uint16_t vendor() const { return m_vendor; }
    std::uint16_t product() const { return m_product; }

    // Drains all pending events. Returns false if the device disappeared, in
    // which case the caller should drop it.
    bool drain(const ActionSink &sink);

    // Releases anything still held. Used when a device unplugs mid-press so
    // the UI does not keep a stale button down forever.
    void releaseAll(const ActionSink &sink);

private:
    struct AxisState {
        bool    present = false;
        std::int32_t min = 0;
        std::int32_t max = 0;
        std::int32_t deadzone = 0;
        int     lastDir = 0;
    };

    bool classify();
    void loadAxes();
    void handleKey(std::uint16_t code, std::int32_t value, const ActionSink &sink);
    void handleAbs(std::uint16_t code, std::int32_t value, const ActionSink &sink);
    void emit(Action a, bool pressed, const ActionSink &sink);
    void resync(const ActionSink &sink);

    int          m_fd = -1;
    std::string  m_node;
    std::string  m_name;
    DeviceKind   m_kind = DeviceKind::Ignored;
    std::uint16_t m_vendor = 0;
    std::uint16_t m_product = 0;

    AxisState m_axes[ABS_CNT];

    // Which actions we currently believe are held, so a resync or an unplug
    // can release exactly those.
    bool m_held[static_cast<int>(Action::Guide) + 1] = {};
};

} // namespace zephyr
