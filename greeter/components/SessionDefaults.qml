import QtQuick

// Picks a sessionModel index for keyboard vs gamepad mode.
QtObject {
    id: root

    // Optional substrings from theme.conf (empty = use built-in lists)
    property string desktopPrefer: ""
    property string gamepadPrefer: ""

    readonly property var desktopNeedles: [
        "plasma", "kde", "gnome", "budgie", "cinnamon", "mate", "xfce", "lxqt"
    ]
    readonly property var gamepadNeedles: [
        "steam", "gamescope", "big picture", "bigpicture", "gamemode", "game mode"
    ]

    function countOf(model) {
        if (!model)
            return 0
        if (model.count !== undefined)
            return model.count
        if (model.rowCount)
            return model.rowCount()
        return 0
    }

    function infoAt(model, i) {
        if (!model || i < 0)
            return { name: "", file: "", comment: "", directory: "" }
        if (model.get) {
            var r = model.get(i)
            return {
                name: String(r.name || ""),
                file: String(r.file || ""),
                comment: String(r.comment || ""),
                directory: String(r.directory || "")
            }
        }
        // SDDM SessionModel::SessionRole (src/greeter/SessionModel.h):
        //   DirectoryRole = UserRole+1
        //   FileRole      = UserRole+2
        //   TypeRole      = UserRole+3
        //   NameRole      = UserRole+4
        //   ExecRole      = UserRole+5
        //   CommentRole   = UserRole+6
        var idx = model.index(i, 0)
        var name = model.data(idx, Qt.UserRole + 4)
        // Qt 6 / some builds accept the role name string too
        if ((name === undefined || name === null || name === "") && model.data)
            name = model.data(idx, "name")
        var file = model.data(idx, Qt.UserRole + 2)
        if ((file === undefined || file === null || file === "") && model.data)
            file = model.data(idx, "file")
        var comment = model.data(idx, Qt.UserRole + 6)
        if ((comment === undefined || comment === null || comment === "") && model.data)
            comment = model.data(idx, "comment")
        var directory = model.data(idx, Qt.UserRole + 1)
        return {
            name: String(name || ""),
            file: String(file || ""),
            comment: String(comment || ""),
            directory: String(directory || "")
        }
    }

    function haystack(info) {
        return (info.name + " " + info.file + " " + info.comment + " " + info.directory).toLowerCase()
    }

    function scoreAgainst(info, needles) {
        var h = haystack(info)
        var best = -1
        for (var i = 0; i < needles.length; i++) {
            var n = String(needles[i] || "").toLowerCase().trim()
            if (!n.length)
                continue
            if (h.indexOf(n) >= 0) {
                // Earlier list entries win; file-name hits slightly preferred
                var bonus = info.file.toLowerCase().indexOf(n) >= 0 ? 1000 : 0
                var s = bonus + (needles.length - i)
                if (s > best)
                    best = s
            }
        }
        return best
    }

    function findBest(model, needles, preferSubstring) {
        var n = countOf(model)
        if (n <= 0)
            return -1

        var custom = []
        if (preferSubstring && String(preferSubstring).trim().length)
            custom.push(String(preferSubstring).trim())

        var lists = custom.length ? [custom, needles] : [needles]
        for (var li = 0; li < lists.length; li++) {
            var bestIdx = -1
            var bestScore = -1
            for (var i = 0; i < n; i++) {
                var s = scoreAgainst(infoAt(model, i), lists[li])
                if (s > bestScore) {
                    bestScore = s
                    bestIdx = i
                }
            }
            if (bestIdx >= 0)
                return bestIdx
        }
        return -1
    }

    function forDesktop(model) {
        var idx = findBest(model, desktopNeedles, desktopPrefer)
        if (idx >= 0)
            return idx
        if (model && model.lastIndex !== undefined && model.lastIndex >= 0)
            return model.lastIndex
        return 0
    }

    function forGamepad(model) {
        var idx = findBest(model, gamepadNeedles, gamepadPrefer)
        if (idx >= 0)
            return idx
        // No Steam/Gamescope session — fall back to desktop rather than a random index
        return forDesktop(model)
    }

    function labelAt(model, i) {
        var info = infoAt(model, i)
        if (info.name.length)
            return info.name
        // Fall back to desktop file basename, never the sessions directory path
        var file = info.file
        if (file.length) {
            var slash = Math.max(file.lastIndexOf("/"), file.lastIndexOf("\\"))
            var base = slash >= 0 ? file.substring(slash + 1) : file
            return base.replace(/\.desktop$/i, "")
        }
        return qsTr("Session %1").arg(i + 1)
    }

    // Theme-relative icon URL for a session row. Empty string = placeholder tile.
    function iconFor(model, i) {
        var info = infoAt(model, i)
        var h = haystack(info)
        if (h.indexOf("steam") >= 0 || h.indexOf("gamescope") >= 0
                || h.indexOf("big picture") >= 0 || h.indexOf("bigpicture") >= 0
                || h.indexOf("gamemode") >= 0 || h.indexOf("game mode") >= 0)
            return Qt.resolvedUrl("../assets/steam.webp")
        if (h.indexOf("gnome") >= 0)
            return Qt.resolvedUrl("../assets/gnome.svg")
        if (h.indexOf("plasma") >= 0 || h.indexOf("kde") >= 0)
            return Qt.resolvedUrl("../assets/kde.svg")
        return ""
    }
}
