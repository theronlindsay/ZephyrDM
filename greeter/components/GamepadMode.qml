import QtQuick

Item {
    id: root
    property var theme
    property bool showHints: true
    property var sessionDefaults
    property var existingSessions: null

    readonly property bool canReturnSession: !!(existingSessions && existingSessions.count > 0)

    property string phase: "user"
    property string padMode: "pin"   // pin | kbd
    property string password: ""
    property string status: "idle"   // idle | auth | error | empty
    property string selectedUser: ""
    property string selectedDisplayName: ""
    property string selectedIcon: ""
    property int selectedSession: 0
    property string selectedSessionLabel: ""
    property bool sessionLocked: false
    property int shakeToken: 0
    // True after printable keyboard typing; cleared on d-pad/stick nav.
    // Lets physical Enter submit while Steam Controller A (also Enter) still
    // activates the focused pad key.
    property bool typedSinceNavigate: false

    // main = users / sessions / passcode; footer = power / theme strip
    property string focusZone: "main"
    property int footerIndex: 0
    readonly property var footerActions: {
        var acts = [
            { icon: "⏻", label: qsTr("Shut down"), act: "off" },
            { icon: "↻", label: qsTr("Restart"), act: "reboot" },
            { icon: "☀", label: qsTr("Theme"), act: "theme" }
        ]
        if (root.canReturnSession)
            return [{ icon: "↩", label: qsTr("Back to session"), act: "return" }].concat(acts)
        return acts
    }

    signal loginRequested(string user, string password, int sessionIndex)
    signal returnToSession(string user)
    signal powerOff()
    signal reboot()
    signal toggleTheme()

    function enterFooter() {
        focusZone = "footer"
        footerIndex = Math.max(0, Math.min(footerActions.length - 1, footerIndex))
    }

    function leaveFooter() {
        focusZone = "main"
    }

    function activateFooter() {
        var act = footerActions[footerIndex].act
        if (act === "return")
            returnToSession(selectedUser)
        else if (act === "off")
            powerOff()
        else if (act === "reboot")
            reboot()
        else
            toggleTheme()
    }

    function moveFooter(delta) {
        var n = footerActions.length
        if (n <= 0)
            return
        footerIndex = (footerIndex + delta + n) % n
    }

    function applyDefaultSession(index) {
        if (index < 0)
            return
        selectedSession = index
        sessions.currentIndex = index
        refreshSessionLabel()
    }

    function refreshSessionLabel() {
        if (sessions && sessions.currentLabel)
            selectedSessionLabel = sessions.currentLabel()
        else if (sessionDefaults)
            selectedSessionLabel = sessionDefaults.labelAt(sessions.model, selectedSession)
        else
            selectedSessionLabel = qsTr("Session %1").arg(selectedSession + 1)
    }

    function resetToUsers() {
        phase = "user"
        password = ""
        status = "idle"
        sessionLocked = false
        padMode = "pin"
        leaveFooter()
        maybeAutoSelectSoleUser()
    }

    function goBack() {
        if (phase === "pass") {
            if (password.length) {
                password = password.slice(0, -1)
                status = "idle"
            } else {
                phase = "session"
                sessionLocked = false
                status = "idle"
            }
        } else if (phase === "session") {
            // Sole account — no user picker; cancel Switch user instead
            if (users.count <= 1) {
                if (canReturnSession)
                    returnToSession(selectedUser)
                return
            }
            phase = "user"
        } else if (phase === "user" && canReturnSession) {
            returnToSession("")
        }
    }

    function harvestUsers() {
        var names = []
        var labels = []
        var m = users.model
        if (m && m.count !== undefined) {
            for (var i = 0; i < m.count; i++) {
                var un = users.userName(i)
                var rn = users.realName(i)
                if (!un.length && m.get) {
                    var r = m.get(i)
                    un = (r && r.name) || ""
                    rn = (r && r.realName) || ""
                }
                names.push(un)
                labels.push(rn.length ? rn : un)
            }
        }
        _userNames = names
        _userLabels = labels
    }

    function maybeAutoSelectSoleUser() {
        if (phase !== "user")
            return
        harvestUsers()
        if (users.count !== 1)
            return
        var un = users.userName(0)
        var rn = users.realName(0)
        if (!un.length && _userNames.length)
            un = _userNames[0]
        if (!rn.length && _userLabels.length)
            rn = _userLabels[0]
        if (!un.length)
            return
        users.currentIndex = 0
        pickUser(0, un, rn.length ? rn : un)
    }

    function appendChar(ch) {
        if (status === "auth")
            return
        password += ch
        status = "idle"
    }

    function deleteChar() {
        if (status === "auth")
            return
        password = password.slice(0, -1)
        status = "idle"
    }

    function markNavigated() {
        typedSinceNavigate = false
    }

    function markTyped() {
        typedSinceNavigate = true
    }

    // Physical keyboard Enter submits; Steam Controller A (lizard Enter after
    // stick nav) still presses the focused on-screen key.
    function handlePassEnter() {
        if (typedSinceNavigate && password.length) {
            submit()
            return
        }
        if (padMode === "pin")
            pin.activateFocused()
        else
            kbd.activateFocused()
    }

    function submit() {
        if (!selectedUser.length) {
            status = "empty"
            shakeToken++
            return
        }
        if (!password.length) {
            status = "empty"
            shakeToken++
            return
        }
        status = "auth"
        loginRequested(selectedUser, password, selectedSession)
    }

    function notifyLoginFailed() {
        status = "error"
        password = ""
        shakeToken++
        ensureFocus()
    }

    function ensureFocus() {
        keySink.forceActiveFocus()
    }

    function handleAction(action, pressed) {
        if (!pressed)
            return
        if (action.indexOf("dpad") === 0)
            markNavigated()
        if (focusZone === "footer") {
            if (action === "back" || action === "dpadUp")
                leaveFooter()
            else if (action === "dpadLeft")
                moveFooter(-1)
            else if (action === "dpadRight" || action === "dpadDown")
                moveFooter(1)
            else if (action === "confirm")
                activateFooter()
            return
        }
        if (action === "back") {
            goBack()
            return
        }
        if (phase === "user") {
            if (action === "dpadLeft") users.move(-1)
            else if (action === "dpadRight") users.move(1)
            else if (action === "dpadDown") enterFooter()
            else if (action === "confirm") users.activateCurrent()
        } else if (phase === "session") {
            if (action === "dpadUp") {
                if (sessions.currentIndex > 0)
                    sessions.currentIndex--
            } else if (action === "dpadDown") {
                if (sessions.currentIndex >= sessions.count - 1)
                    enterFooter()
                else
                    sessions.currentIndex++
            } else if (action === "confirm") {
                selectedSession = sessions.currentIndex
                refreshSessionLabel()
                sessionLocked = true
                phase = "pass"
            }
        } else if (phase === "pass") {
            if (action === "menu") {
                padMode = padMode === "pin" ? "kbd" : "pin"
                return
            }
            if (padMode === "pin") {
                if (action === "confirm") pin.activateFocused()
                else if (action === "shoulderL") deleteChar()
                else if (action === "shoulderR") submit()
                else if (action === "dpadLeft") pin.move(0, -1)
                else if (action === "dpadRight") pin.move(0, 1)
                else if (action === "dpadUp") pin.move(-1, 0)
                else if (action === "dpadDown") {
                    if (pin.focusRow >= pin.keys.length - 1)
                        enterFooter()
                    else
                        pin.move(1, 0)
                }
            } else {
                if (action === "confirm") kbd.activateFocused()
                else if (action === "dpadLeft") kbd.move(0, -1)
                else if (action === "dpadRight") kbd.move(0, 1)
                else if (action === "dpadUp") kbd.move(-1, 0)
                else if (action === "dpadDown") {
                    if (kbd.focusRow >= kbd.rows.length - 1)
                        enterFooter()
                    else
                        kbd.move(1, 0)
                }
                else if (action === "shoulderR") submit()
                else if (action === "shoulderL") deleteChar()
            }
        }
    }

    // Keyboard fallthrough matching the HTML prototype (arrows / A B X / digits)
    function handleKey(event) {
        var k = event.key
        if (focusZone === "footer") {
            if (k === Qt.Key_Escape || k === Qt.Key_Up) {
                leaveFooter(); event.accepted = true
            } else if (k === Qt.Key_Left) {
                moveFooter(-1); event.accepted = true
            } else if (k === Qt.Key_Right || k === Qt.Key_Down) {
                moveFooter(1); event.accepted = true
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                activateFooter(); event.accepted = true
            }
            return
        }
        if (k === Qt.Key_Escape) {
            goBack()
            event.accepted = true
            return
        }
        if (phase === "user") {
            // Steam lizard stick emits Up/Down; the user row is horizontal.
            if (k === Qt.Key_Left || k === Qt.Key_Up) {
                markNavigated(); users.move(-1); event.accepted = true
            } else if (k === Qt.Key_Right) {
                markNavigated(); users.move(1); event.accepted = true
            } else if (k === Qt.Key_Down) {
                markNavigated(); enterFooter(); event.accepted = true
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                users.activateCurrent(); event.accepted = true
            }
            return
        }
        if (phase === "session") {
            if (k === Qt.Key_Up) {
                markNavigated()
                if (sessions.currentIndex > 0)
                    sessions.currentIndex--
                event.accepted = true
            } else if (k === Qt.Key_Down) {
                markNavigated()
                if (sessions.currentIndex >= sessions.count - 1)
                    enterFooter()
                else
                    sessions.currentIndex++
                event.accepted = true
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                selectedSession = sessions.currentIndex
                refreshSessionLabel()
                sessionLocked = true
                phase = "pass"
                event.accepted = true
            }
            return
        }
        // Xbox Y (north) / F4 swaps pin ↔ keyboard. X is ignored by gpfwd.
        if (k === Qt.Key_Y || k === Qt.Key_F4) {
            padMode = padMode === "pin" ? "kbd" : "pin"
            event.accepted = true
            return
        }
        if (k === Qt.Key_Backspace) {
            deleteChar(); event.accepted = true; return
        }
        if (padMode === "pin") {
            if (k === Qt.Key_Left) { markNavigated(); pin.move(0, -1); event.accepted = true }
            else if (k === Qt.Key_Right) { markNavigated(); pin.move(0, 1); event.accepted = true }
            else if (k === Qt.Key_Up) { markNavigated(); pin.move(-1, 0); event.accepted = true }
            else if (k === Qt.Key_Down) {
                markNavigated()
                if (pin.focusRow >= pin.keys.length - 1)
                    enterFooter()
                else
                    pin.move(1, 0)
                event.accepted = true
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                handlePassEnter(); event.accepted = true
            } else if (k === Qt.Key_Space) {
                // Steam Controller A is Enter, not Space — Space always taps focused key
                pin.activateFocused(); event.accepted = true
            } else if (event.text && /^[0-9]$/.test(event.text)) {
                markTyped(); appendChar(event.text); event.accepted = true
            }
        } else {
            if (k === Qt.Key_Left) { markNavigated(); kbd.move(0, -1); event.accepted = true }
            else if (k === Qt.Key_Right) { markNavigated(); kbd.move(0, 1); event.accepted = true }
            else if (k === Qt.Key_Up) { markNavigated(); kbd.move(-1, 0); event.accepted = true }
            else if (k === Qt.Key_Down) {
                markNavigated()
                if (kbd.focusRow >= kbd.rows.length - 1)
                    enterFooter()
                else
                    kbd.move(1, 0)
                event.accepted = true
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                handlePassEnter(); event.accepted = true
            } else if (k === Qt.Key_Space) {
                kbd.activateFocused(); event.accepted = true
            } else if (event.text && event.text.length === 1) {
                markTyped(); appendChar(event.text); event.accepted = true
            }
        }
    }

    function hintItems() {
        // action maps to handleAction() so mouse/touch can drive the same paths
        if (focusZone === "footer")
            return [
                { btn: "Ⓐ", label: qsTr("Select"), action: "confirm" },
                { btn: "Ⓑ", label: qsTr("Back"), action: "back" }
            ]
        if (phase === "user" || phase === "session") {
            var items = [
                { btn: "Ⓐ", label: qsTr("Select"), action: "confirm" },
                { btn: "Ⓑ", label: canReturnSession ? qsTr("Back to session") : qsTr("Back"), action: "back" }
            ]
            return items
        }
        if (padMode === "pin")
            return [
                { btn: "Ⓐ", label: qsTr("Press"), action: "confirm" },
                { btn: "Ⓑ", label: qsTr("Back"), action: "back" },
                { btn: "Ⓨ", label: qsTr("Keyboard"), action: "menu" }
            ]
        return [
            { btn: "Ⓐ", label: qsTr("Press key"), action: "confirm" },
            { btn: "Ⓑ", label: qsTr("Back"), action: "back" },
            { btn: "Ⓨ", label: qsTr("PIN pad"), action: "menu" }
        ]
    }

    function activateHint(action) {
        handleAction(action, true)
        ensureFocus()
    }

    // Wayland delivers printable keys to the focused item. A bare Item with
    // Keys.onPressed often never sees them at the SDDM greeter — so keep an
    // always-focused TextInput sink (password text on the pass phase).
    TextInput {
        id: keySink
        width: 1
        height: 1
        opacity: 0
        clip: true
        focus: true
        activeFocusOnTab: true
        echoMode: TextInput.Password
        passwordCharacter: "•"
        cursorVisible: false
        selectByMouse: false
        inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
        property bool suppress: false

        function pullFromPassword() {
            if (text === root.password)
                return
            suppress = true
            text = root.password
            cursorPosition = text.length
            suppress = false
        }

        onTextChanged: {
            if (suppress)
                return
            if (root.phase !== "pass" || root.status === "auth") {
                if (text.length) {
                    suppress = true
                    text = ""
                    suppress = false
                }
                return
            }
            var t = text
            if (root.padMode === "pin")
                t = t.replace(/[^0-9]/g, "")
            if (t !== text) {
                suppress = true
                text = t
                cursorPosition = t.length
                suppress = false
            }
            if (t !== root.password) {
                root.password = t
                root.markTyped()
            }
            root.status = "idle"
        }

        Keys.onPressed: function (event) {
            // Navigation / confirm / back — never treat as text insertion.
            var k = event.key
            if (k === Qt.Key_Escape || k === Qt.Key_Return || k === Qt.Key_Enter
                    || k === Qt.Key_Backspace || k === Qt.Key_Tab
                    || k === Qt.Key_Left || k === Qt.Key_Right
                    || k === Qt.Key_Up || k === Qt.Key_Down
                    || k === Qt.Key_Space || k === Qt.Key_Y || k === Qt.Key_F4) {
                root.handleKey(event)
                return
            }
            // Digits / letters on the pass phase: TextInput inserts → onTextChanged.
            // Elsewhere, swallow printables so we do not accumulate junk.
            if (root.phase !== "pass" && event.text && event.text.length)
                event.accepted = true
        }
    }

    Connections {
        target: root
        function onPasswordChanged() { keySink.pullFromPassword() }
        function onPhaseChanged() {
            leaveFooter()
            typedSinceNavigate = false
            keySink.forceActiveFocus()
        }
        function onPadModeChanged() { keySink.forceActiveFocus() }
    }

    onVisibleChanged: {
        if (visible)
            ensureFocus()
    }

    // Tile / pin MouseAreas steal activeFocus; reclaim so keyboard + gpfwd
    // uinput keys keep reaching the sink.
    Timer {
        interval: 400
        running: root.visible
        repeat: true
        onTriggered: {
            if (root.visible && !keySink.activeFocus)
                keySink.forceActiveFocus()
        }
    }

    // Background wash
    Rectangle {
        anchors.fill: parent
        color: theme.bg
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0; color: theme.withAlpha(theme.accent, 0.13) }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }
    }

    // Clock
    Text {
        id: clockLabel
        anchors.top: parent.top
        anchors.topMargin: Math.max(26, parent.height * 0.04)
        anchors.horizontalCenter: parent.horizontalCenter
        color: theme.tx
        font.family: theme.fontMono
        font.pixelSize: Math.max(32, Math.min(48, parent.width * 0.028))
        font.weight: Font.Medium
        text: Qt.formatTime(new Date(), "h:mm AP")
        Timer {
            interval: 20000
            running: true
            repeat: true
            onTriggered: clockLabel.text = Qt.formatTime(new Date(), "h:mm AP")
        }
    }

    UserTiles {
        id: users
        anchors.fill: parent
        anchors.topMargin: clockLabel.height + 40
        anchors.bottomMargin: footer.height + 20
        theme: root.theme
        visible: phase === "user"
        opacity: visible ? 1 : 0
        function activateCurrent() {
            var i = currentIndex
            var un = userName(i)
            var rn = realName(i)
            var dn = rn.length ? rn : un
            if (!un.length && root._userNames[i]) {
                un = root._userNames[i]
                dn = root._userLabels[i] || un
            }
            if (!un.length)
                return
            root.pickUser(i, un, dn)
        }
        onActivated: function (i, userName, displayName) {
            currentIndex = i
            // Keep harvest cache warm for keyboard confirm
            var names = root._userNames.slice()
            var labels = root._userLabels.slice()
            names[i] = userName
            labels[i] = displayName
            root._userNames = names
            root._userLabels = labels
            root.pickUser(i, userName, displayName)
        }
    }

    property var _userNames: []
    property var _userLabels: []

    function pickUser(i, userName, displayName) {
        selectedUser = userName
        selectedDisplayName = displayName || userName
        selectedIcon = users.iconUrl(i)
        password = ""
        status = "idle"
        phase = "session"
        users.currentIndex = i
    }
    // Phase B layout
    Item {
        id: phaseB
        anchors.fill: parent
        anchors.topMargin: clockLabel.height + 24
        anchors.bottomMargin: footer.height + 12
        anchors.leftMargin: Math.max(40, parent.width * 0.05)
        anchors.rightMargin: Math.max(40, parent.width * 0.05)
        visible: phase !== "user"

        Row {
            anchors.fill: parent
            spacing: Math.max(30, parent.width * 0.04)

            // Selected account
            Column {
                id: hero
                width: Math.max(220, Math.min(340, parent.width * 0.19))
                anchors.verticalCenter: parent.verticalCenter
                spacing: 20

                property var colors: theme.avatarColors(selectedUser)
                property bool hasFace: selectedIcon.length > 0

                Rectangle {
                    width: Math.max(140, Math.min(210, hero.width))
                    height: width
                    radius: 18
                    anchors.horizontalCenter: parent.horizontalCenter
                    clip: true
                    gradient: Gradient {
                        GradientStop { position: 0; color: hero.colors[0] }
                        GradientStop { position: 1; color: hero.colors[1] }
                    }
                    Image {
                        anchors.fill: parent
                        source: root.selectedIcon
                        visible: hero.hasFace
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        mipmap: true
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !hero.hasFace
                        text: theme.glyphFor(selectedDisplayName || selectedUser)
                        color: "#e6ffffff"
                        font.family: theme.fontUi
                        font.pixelSize: Math.max(36, parent.width * 0.3)
                        font.weight: Font.ExtraBold
                    }
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: selectedDisplayName || selectedUser
                    color: theme.tx
                    font.family: theme.fontUi
                    font.pixelSize: 28
                    font.weight: Font.Bold
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "@" + selectedUser
                    color: theme.tx2
                    font.family: theme.fontMono
                    font.pixelSize: 17
                }
                Rectangle {
                    visible: sessionLocked
                    anchors.horizontalCenter: parent.horizontalCenter
                    radius: 999
                    color: theme.surf
                    border.width: 2
                    border.color: theme.accent
                    width: badgeRow.implicitWidth + 32
                    height: Math.max(badgeRow.implicitHeight + 16, 42)

                    Row {
                        id: badgeRow
                        anchors.centerIn: parent
                        spacing: 12

                        Image {
                            id: badgeIcon
                            width: 22
                            height: 22
                            anchors.verticalCenter: parent.verticalCenter
                            source: sessionDefaults
                                    ? sessionDefaults.iconFor(sessions.model, selectedSession)
                                    : ""
                            visible: source.toString().length > 0
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            asynchronous: true
                        }
                        Text {
                            id: badgeText
                            anchors.verticalCenter: parent.verticalCenter
                            text: selectedSessionLabel.length ? selectedSessionLabel
                                  : qsTr("Session %1").arg(selectedSession + 1)
                            color: theme.tx
                            font.family: theme.fontUi
                            font.pixelSize: 16
                            font.weight: Font.Bold
                        }
                    }
                }
            }

            SessionPicker {
                id: sessions
                width: parent.width - hero.width - parent.spacing
                height: parent.height
                theme: root.theme
                sessionDefaults: root.sessionDefaults
                selecting: phase === "session"
                visible: phase === "session"
                onActivated: function (i) {
                    selectedSession = i
                    refreshSessionLabel()
                    sessionLocked = true
                    phase = "pass"
                }
            }

            // Passcode panel — wrap so the block centers vertically in the
            // available area instead of sticking to the top of a full-height Column.
            Item {
                id: passSlot
                width: parent.width - hero.width - parent.spacing
                height: parent.height
                visible: phase === "pass"

                Column {
                    id: passPanel
                    width: parent.width
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 18

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: padMode === "pin" ? qsTr("Enter your passcode") : qsTr("Enter your password")
                    color: theme.tx
                    font.family: theme.fontUi
                    font.pixelSize: Math.max(26, Math.min(40, passPanel.width * 0.045))
                    font.weight: Font.ExtraBold
                }

                // Dots — only filled marks for typed characters (length unknown)
                Row {
                    id: dots
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 14
                    visible: password.length > 0
                    height: 22

                    transform: Translate {
                        x: status === "error" || status === "empty" ? shakeAnim.x : 0
                    }
                    QtObject {
                        id: shakeAnim
                        property real x: 0
                    }
                    Connections {
                        target: root
                        function onShakeTokenChanged() {
                            shakeAnim.x = 0
                            shakeSeq.start()
                        }
                    }
                    SequentialAnimation {
                        id: shakeSeq
                        NumberAnimation { target: shakeAnim; property: "x"; to: -9; duration: 40 }
                        NumberAnimation { target: shakeAnim; property: "x"; to: 9; duration: 50 }
                        NumberAnimation { target: shakeAnim; property: "x"; to: -5; duration: 40 }
                        NumberAnimation { target: shakeAnim; property: "x"; to: 0; duration: 40 }
                    }

                    Repeater {
                        model: password.length
                        delegate: Rectangle {
                            width: 22
                            height: 22
                            radius: 999
                            color: theme.accent
                        }
                    }
                }

                PinPad {
                    id: pin
                    width: parent.width
                    visible: padMode === "pin"
                    theme: root.theme
                    active: padMode === "pin"
                    onDigit: function (ch) { appendChar(ch) }
                    onBackspace: function () { deleteChar() }
                    onConfirm: function () { submit() }
                    onRequestKeyboard: function () { padMode = "kbd" }
                }

                OnScreenKeyboard {
                    id: kbd
                    width: parent.width
                    theme: root.theme
                    active: padMode === "kbd"
                    visible: padMode === "kbd"
                    onTypeChar: function (ch) { appendChar(ch) }
                    onBackspace: function () { deleteChar() }
                    onConfirm: function () { submit() }
                    onRequestPin: function () { padMode = "pin" }
                }

                // Status
                Rectangle {
                    visible: status !== "idle"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width, statusRow.implicitWidth + 40)
                    height: statusRow.implicitHeight + 26
                    radius: 14
                    color: status === "auth" ? theme.accDark : theme.withAlpha(theme.err, 0.14)
                    border.width: 3
                    border.color: status === "auth" ? theme.accent : theme.err

                    Row {
                        id: statusRow
                        anchors.centerIn: parent
                        spacing: 14
                        Text {
                            text: status === "auth" ? "…" : (status === "error" ? "✕" : "!")
                            color: status === "auth" ? theme.accent : theme.err
                            font.pixelSize: 22
                            font.weight: Font.ExtraBold
                        }
                        Column {
                            spacing: 4
                            Text {
                                text: status === "auth" ? qsTr("Authenticating…")
                                    : status === "error" ? qsTr("Wrong passcode")
                                    : qsTr("Passcode required")
                                color: status === "auth" ? theme.accent : theme.err
                                font.family: theme.fontUi
                                font.pixelSize: 20
                                font.weight: Font.Bold
                            }
                            Text {
                                visible: status !== "auth"
                                text: status === "error" ? qsTr("Authentication failed for %1.").arg(selectedUser)
                                    : qsTr("Enter a passcode to continue.")
                                color: theme.err
                                opacity: 0.86
                                font.family: theme.fontUi
                                font.pixelSize: 16
                            }
                        }
                    }
                }

                }

            }
        }
    }

    Component.onCompleted: {
        harvestUsers()
        if (typeof userModel !== "undefined" && userModel.lastIndex >= 0)
            users.currentIndex = userModel.lastIndex

        if (sessionDefaults) {
            var g = sessionDefaults.forGamepad(sessions.model)
            applyDefaultSession(g)
        } else {
            refreshSessionLabel()
        }
        maybeAutoSelectSoleUser()
        ensureFocus()
    }

    Connections {
        target: users
        function onCountChanged() {
            harvestUsers()
            maybeAutoSelectSoleUser()
        }
    }

    // Footer — z above phase panels so mouse/touch always hits these controls
    Item {
        id: footer
        z: 20
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: Math.max(40, parent.width * 0.05)
        anchors.rightMargin: Math.max(40, parent.width * 0.05)
        anchors.bottomMargin: Math.max(26, parent.height * 0.03)
        height: 58

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Repeater {
                model: root.footerActions
                delegate: Rectangle {
                    id: footBtn
                    property bool hovered: false
                    property bool focused: root.focusZone === "footer" && root.footerIndex === index
                    height: 48
                    width: fRow.implicitWidth + 32
                    radius: 999
                    color: hovered || focused ? theme.withAlpha(theme.accent, 0.14) : "transparent"
                    border.width: focused ? 3 : 2
                    border.color: focused || hovered ? theme.accent : theme.line
                    scale: focused ? 1.04 : 1.0
                    Behavior on scale { NumberAnimation { duration: 120 } }
                    Behavior on color { ColorAnimation { duration: 100 } }
                    Behavior on border.color { ColorAnimation { duration: 100 } }
                    Row {
                        id: fRow
                        anchors.centerIn: parent
                        spacing: 10
                        Text { text: modelData.icon; color: theme.tx; font.pixelSize: 18 }
                        Text {
                            text: modelData.label
                            color: theme.tx
                            font.family: theme.fontUi
                            font.pixelSize: 17
                            font.weight: Font.Bold
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: footBtn.hovered = true
                        onExited: footBtn.hovered = false
                        onClicked: {
                            root.footerIndex = index
                            root.focusZone = "footer"
                            root.activateFooter()
                            root.ensureFocus()
                        }
                    }
                }
            }
        }

        ButtonHints {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            theme: root.theme
            items: root.showHints ? root.hintItems() : []
            visible: root.showHints
            onActivated: function (action) {
                root.activateHint(action)
            }
        }
    }
}
