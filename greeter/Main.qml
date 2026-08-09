import QtQuick

import "components" as C

Item {
    id: root
    width: 1920
    height: 1080

    readonly property string forceMode: (typeof config !== "undefined" && config.ForceMode) ? config.ForceMode : "auto"
    readonly property string accentCfg: (typeof config !== "undefined" && config.Accent) ? config.Accent : "#00b4d8"
    readonly property string schemeCfg: (typeof config !== "undefined" && config.ColorScheme) ? config.ColorScheme : "dark"
    readonly property bool showHints: !(typeof config !== "undefined" && config.ShowHints === "false")

    property string uiMode: forceMode === "keyboard" ? "keyboard"
                          : forceMode === "gamepad" ? "gamepad"
                          : "gamepad"

    property int modeGuardUntil: 0
    property string liveScheme: schemeCfg

    readonly property string desktopPrefer: (typeof config !== "undefined" && config.DefaultDesktopSession) ? config.DefaultDesktopSession : ""
    readonly property string gamepadPrefer: (typeof config !== "undefined" && config.DefaultGamepadSession) ? config.DefaultGamepadSession : ""

    FontLoader {
        id: uiFont
        source: Qt.resolvedUrl("font/Outfit-VariableFont_wght.ttf")
    }

    C.Theme {
        id: theme
        scheme: root.liveScheme
        accent: root.accentCfg
        fontUi: uiFont.status === FontLoader.Ready ? uiFont.name : "Noto Sans"
        // Single bundled face — use it for mono slots too (clock, PIN, OSK).
        fontMono: uiFont.status === FontLoader.Ready ? uiFont.name : "Noto Sans Mono"
    }

    C.SessionDefaults {
        id: sessionDefaults
        desktopPrefer: root.desktopPrefer
        gamepadPrefer: root.gamepadPrefer
    }

    // Optional: Plasma SessionsModel (return to a session after Switch user).
    // Loader keeps the greeter alive if the import is unavailable.
    Loader {
        id: existingSessionsLoader
        source: "components/ExistingSessions.qml"
        onStatusChanged: {
            if (status === Loader.Error)
                console.warn("ZephyrDM: ExistingSessions unavailable — no return-to-session")
        }
    }
    readonly property var existingSessions: existingSessionsLoader.item

    function switchMode(next, stickyMs) {
        if (forceMode === "keyboard" || forceMode === "gamepad")
            return
        if (Date.now() < modeGuardUntil)
            return
        if (uiMode === next)
            return
        uiMode = next
        modeGuardUntil = Date.now() + (stickyMs || 800)
        applySessionDefault(next)
    }

    function applySessionDefault(mode) {
        var model = typeof sessionModel !== "undefined" ? sessionModel : null
        if (mode === "gamepad") {
            var g = sessionDefaults.forGamepad(model)
            gamepad.applyDefaultSession(g)
        } else {
            var d = sessionDefaults.forDesktop(model)
            keyboard.applyDefaultSession(d)
        }
    }

    function doLogin(user, password, sessionIndex) {
        if (typeof sddm === "undefined") {
            console.log("preview login:", user, "session", sessionIndex, "pwlen", password.length)
            gamepad.notifyLoginFailed()
            keyboard.notifyLoginFailed()
            return
        }
        sddm.login(user, password, sessionIndex)
    }

    focus: true

    // Shortcuts work regardless of which child holds activeFocus (needed once
    // the gamepad TextInput sink or keyboard TextField owns focus).
    Shortcut {
        sequences: ["F1"]
        enabled: root.forceMode === "auto" || root.forceMode === ""
        onActivated: {
            root.uiMode = "gamepad"
            root.applySessionDefault("gamepad")
            gamepad.ensureFocus()
        }
    }
    Shortcut {
        sequences: ["F2"]
        enabled: root.forceMode === "auto" || root.forceMode === ""
        onActivated: {
            root.uiMode = "keyboard"
            root.applySessionDefault("keyboard")
            keyboard.ensureFocus()
        }
    }
    Shortcut {
        sequences: ["F3"]
        onActivated: root.liveScheme = root.liveScheme === "dark" ? "light" : "dark"
    }

    Keys.onPressed: function (event) {
        if (event.key === Qt.Key_F1) {
            uiMode = "gamepad"
            applySessionDefault("gamepad")
            gamepad.ensureFocus()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_F2) {
            uiMode = "keyboard"
            applySessionDefault("keyboard")
            keyboard.ensureFocus()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_F3) {
            liveScheme = liveScheme === "dark" ? "light" : "dark"
            event.accepted = true
            return
        }

        if (uiMode === "keyboard") {
            keyboard.handleKey(event)
            return
        }
        gamepad.handleKey(event)
    }

    // Do NOT switch modes on pointer motion/click. The Steam Controller's
    // right pad is a mouse in lizard mode; treating motion as "keyboard mode"
    // immediately stole focus from the gamepad UI. Use F2 (or a real keyboard
    // once the input bridge attributes devices) to enter keyboard mode.
    // Tile / pad MouseAreas still work for pointer clicks inside gamepad UI.

    onUiModeChanged: {
        if (uiMode === "gamepad")
            gamepad.ensureFocus()
        else
            keyboard.ensureFocus()
    }

    C.GamepadMode {
        id: gamepad
        anchors.fill: parent
        theme: theme
        sessionDefaults: sessionDefaults
        existingSessions: root.existingSessions
        showHints: root.showHints
        visible: uiMode === "gamepad"
        enabled: visible
        onLoginRequested: function (user, password, sessionIndex) {
            doLogin(user, password, sessionIndex)
        }
        onReturnToSession: function (user) {
            if (root.existingSessions)
                root.existingSessions.switchToUser(user || "")
        }
        onPowerOff: function () {
            if (typeof sddm !== "undefined") sddm.powerOff()
        }
        onReboot: function () {
            if (typeof sddm !== "undefined") sddm.reboot()
        }
        onToggleTheme: function () {
            liveScheme = liveScheme === "dark" ? "light" : "dark"
        }
    }

    C.KeyboardMode {
        id: keyboard
        anchors.fill: parent
        theme: theme
        sessionDefaults: sessionDefaults
        existingSessions: root.existingSessions
        visible: uiMode === "keyboard"
        enabled: visible
        onLoginRequested: function (user, password, sessionIndex) {
            doLogin(user, password, sessionIndex)
        }
        onReturnToSession: function (user) {
            if (root.existingSessions)
                root.existingSessions.switchToUser(user || "")
        }
        onPowerOff: function () {
            if (typeof sddm !== "undefined") sddm.powerOff()
        }
        onReboot: function () {
            if (typeof sddm !== "undefined") sddm.reboot()
        }
        onRequestGamepadMode: function () {
            uiMode = "gamepad"
            applySessionDefault("gamepad")
        }
    }

    Connections {
        target: typeof sddm !== "undefined" ? sddm : null
        function onLoginFailed() {
            gamepad.notifyLoginFailed()
            keyboard.notifyLoginFailed()
        }
        function onLoginSucceeded() { }
    }

    Component.onCompleted: {
        applySessionDefault(uiMode)
        if (uiMode === "gamepad")
            gamepad.ensureFocus()
        else
            keyboard.ensureFocus()
    }
}
