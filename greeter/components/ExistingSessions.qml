import QtQuick
import org.kde.plasma.private.sessions as PlasmaSessions

// Live seat sessions (Plasma / logind). Used after "Switch user" so the
// greeter can jump back to an already-running desktop without a new login.
Item {
    id: root

    readonly property int count: sessions.count
    readonly property bool canSwitch: sessions.canSwitchUser

    PlasmaSessions.SessionsModel {
        id: sessions
        includeOwnSession: true
        includeUnusedSessions: false
    }

    Instantiator {
        id: rows
        model: sessions
        asynchronous: false
        delegate: QtObject {
            required property string name
            required property int vtNumber
            required property var session
            property bool isTty: false
        }
    }

    function _usable(o) {
        if (!o || o.vtNumber === undefined || o.vtNumber < 0)
            return false
        // Unused seat entries have an empty session string
        if (o.session === undefined || o.session === "" || o.session === null)
            return false
        return true
    }

    function hasSession(username) {
        return vtForUser(username) > 0
    }

    function vtForUser(username) {
        for (var i = 0; i < rows.count; i++) {
            var o = rows.objectAt(i)
            if (!_usable(o))
                continue
            if (!username || o.name === username)
                return o.vtNumber
        }
        return -1
    }

    function switchToUser(username) {
        var vt = -1
        if (username && username.length)
            vt = vtForUser(username)
        if (vt < 0)
            vt = vtForUser("")
        if (vt < 0)
            return false
        sessions.switchUser(vt)
        return true
    }

    function switchToAny() {
        return switchToUser("")
    }

    function reload() {
        sessions.reload()
    }
}
