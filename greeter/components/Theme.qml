import QtQuick

QtObject {
    id: theme

    property string scheme: "dark"
    property color accent: "#00b4d8"

    readonly property bool light: scheme === "light"

    readonly property color bg: light ? "#eceff6" : "#0a0e27"
    readonly property color bg2: light ? "#e4e8f2" : "#0e1330"
    readonly property color surf: light ? "#ffffff" : "#171d40"
    readonly property color surf2: light ? "#e7ecf6" : "#212a58"
    readonly property color tx: light ? "#0b1130" : "#e8eef5"
    readonly property color tx2: light ? "#4a5474" : "#8b95b5"
    readonly property color line: light ? "#260b1130" : "#21e8eef5"
    readonly property color err: light ? "#a30f36" : "#ef476f"
    readonly property color accDark: light ? "#d2e9f2" : "#07293a"
    readonly property color onAccent: light ? "#ffffff" : "#04121a"

    property string fontUi: "Noto Sans"
    property string fontMono: "Noto Sans Mono"

    function withAlpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a)
    }

    // Stable avatar gradient from a username string.
    function avatarColors(name) {
        var palette = [
            ["#2b6cb0", "#0b2545"],
            ["#b0442b", "#2f1005"],
            ["#4f2bb0", "#1a0b45"],
            ["#2b8a6b", "#0b2f24"],
            ["#b08a2b", "#2f2405"],
            ["#3f4a6b", "#141a33"]
        ]
        var h = 0
        var s = String(name || "?")
        for (var i = 0; i < s.length; i++)
            h = (h * 31 + s.charCodeAt(i)) >>> 0
        return palette[h % palette.length]
    }

    function glyphFor(name) {
        var s = String(name || "?").trim()
        if (!s.length)
            return "?"
        var parts = s.split(/\s+/)
        if (parts.length >= 2)
            return (parts[0][0] + parts[1][0]).toUpperCase()
        return s.substring(0, Math.min(2, s.length)).toUpperCase()
    }
}
