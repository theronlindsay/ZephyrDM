import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

Item {
    id: root
    property var theme
    property var sessionDefaults
    property var existingSessions: null
    property string username: ""
    property string password: ""
    property int sessionIndex: 0

    readonly property bool canReturnSession: !!(existingSessions && existingSessions.count > 0)

    signal loginRequested(string user, string password, int sessionIndex)
    signal returnToSession(string user)
    signal powerOff()
    signal reboot()
    signal requestGamepadMode()

    readonly property var users: typeof userModel !== "undefined" ? userModel : null
    readonly property var sessions: typeof sessionModel !== "undefined" ? sessionModel : null

    function applyDefaultSession(index) {
        if (index < 0)
            return
        sessionIndex = index
        if (sessionBox.count > index)
            sessionBox.currentIndex = index
    }
    Rectangle {
        anchors.fill: parent
        color: theme.bg
    }

    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(420, parent.width * 0.9)
        spacing: 16

        Text {
            Layout.fillWidth: true
            text: qsTr("Sign in")
            color: theme.tx
            font.family: theme.fontUi
            font.pixelSize: 36
            font.weight: Font.ExtraBold
            horizontalAlignment: Text.AlignHCenter
        }
        Text {
            Layout.fillWidth: true
            text: root.canReturnSession
                  ? qsTr("A desktop is already running — return, or sign in again")
                  : qsTr("Keyboard mode — press a controller to switch")
            color: theme.tx2
            font.family: theme.fontUi
            font.pixelSize: 15
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
        }

        QQC2.ComboBox {
            id: userBox
            Layout.fillWidth: true
            visible: !root.users || root.users.count !== 1
            model: root.users
            textRole: "name"
            font.family: theme.fontUi
            font.pixelSize: 16
            Component.onCompleted: {
                if (root.users && root.users.lastIndex !== undefined && root.users.lastIndex >= 0)
                    currentIndex = root.users.lastIndex
                else if (root.users && root.users.count === 1)
                    currentIndex = 0
                // Ensure username is filled when the box is hidden for a sole user
                if (root.users && root.users.count === 1) {
                    if (root.users.get)
                        root.username = root.users.get(0).name || ""
                    else if (currentText)
                        root.username = currentText
                }
            }
            onCurrentIndexChanged: {
                if (root.users && root.users.get)
                    root.username = root.users.get(currentIndex).name || ""
                else if (currentText)
                    root.username = currentText
            }
            background: Rectangle {
                implicitHeight: 48
                radius: 10
                color: theme.surf
                border.width: 1
                border.color: theme.line
            }
            contentItem: Text {
                leftPadding: 14
                text: userBox.displayText
                color: theme.tx
                font: userBox.font
                verticalAlignment: Text.AlignVCenter
            }
        }

        QQC2.TextField {
            id: passField
            Layout.fillWidth: true
            echoMode: TextInput.Password
            placeholderText: qsTr("Password")
            font.family: theme.fontMono
            font.pixelSize: 16
            color: theme.tx
            onAccepted: root.tryLogin()
            background: Rectangle {
                implicitHeight: 48
                radius: 10
                color: theme.surf
                border.width: 1
                border.color: theme.line
            }
            Component.onCompleted: forceActiveFocus()
        }

        QQC2.ComboBox {
            id: sessionBox
            Layout.fillWidth: true
            model: root.sessions
            textRole: "name"
            font.family: theme.fontUi
            font.pixelSize: 15
            Component.onCompleted: {
                if (root.sessionDefaults)
                    root.applyDefaultSession(root.sessionDefaults.forDesktop(root.sessions))
                else if (root.sessions && root.sessions.lastIndex !== undefined && root.sessions.lastIndex >= 0)
                    currentIndex = root.sessions.lastIndex
                root.sessionIndex = currentIndex
            }
            onCurrentIndexChanged: root.sessionIndex = currentIndex
            background: Rectangle {
                implicitHeight: 44
                radius: 10
                color: theme.surf
                border.width: 1
                border.color: theme.line
            }
            contentItem: Text {
                leftPadding: 14
                text: sessionBox.displayText
                color: theme.tx
                font: sessionBox.font
                verticalAlignment: Text.AlignVCenter
            }
        }

        QQC2.Button {
            Layout.fillWidth: true
            visible: root.canReturnSession
            text: qsTr("Back to session")
            font.family: theme.fontUi
            font.pixelSize: 17
            font.weight: Font.Bold
            onClicked: root.returnToSession(root.username)
            background: Rectangle {
                implicitHeight: 52
                radius: 12
                color: theme.surf2
                border.width: 2
                border.color: theme.accent
            }
            contentItem: Text {
                text: parent.text
                font: parent.font
                color: theme.tx
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
        }

        QQC2.Button {
            Layout.fillWidth: true
            text: qsTr("Log in")
            font.family: theme.fontUi
            font.pixelSize: 17
            font.weight: Font.Bold
            onClicked: root.tryLogin()
            background: Rectangle {
                implicitHeight: 52
                radius: 12
                color: theme.accent
            }
            contentItem: Text {
                text: parent.text
                font: parent.font
                color: theme.onAccent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
        }

        Text {
            Layout.fillWidth: true
            text: qsTr("F1 · gamepad mode")
            color: theme.tx2
            font.family: theme.fontMono
            font.pixelSize: 12
            horizontalAlignment: Text.AlignHCenter
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.requestGamepadMode()
            }
        }
    }

    Row {
        z: 20
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: 32
        spacing: 10
        Repeater {
            model: {
                var acts = [
                    { icon: "⏻", t: qsTr("Shut down"), a: "off" },
                    { icon: "↻", t: qsTr("Restart"), a: "reboot" }
                ]
                if (root.canReturnSession)
                    return [{ icon: "↩", t: qsTr("Back to session"), a: "return" }].concat(acts)
                return acts
            }
            delegate: Rectangle {
                id: kFoot
                property bool hovered: false
                height: 42
                width: kRow.implicitWidth + 28
                radius: 999
                color: hovered ? theme.withAlpha(theme.accent, 0.14) : "transparent"
                border.width: 2
                border.color: hovered ? theme.accent : theme.line
                Behavior on color { ColorAnimation { duration: 100 } }
                Behavior on border.color { ColorAnimation { duration: 100 } }
                Row {
                    id: kRow
                    anchors.centerIn: parent
                    spacing: 9
                    Text { text: modelData.icon; color: theme.tx; font.pixelSize: 16 }
                    Text {
                        text: modelData.t
                        color: theme.tx
                        font.family: theme.fontUi
                        font.pixelSize: 15
                        font.weight: Font.Bold
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: kFoot.hovered = true
                    onExited: kFoot.hovered = false
                    onClicked: {
                        if (modelData.a === "return")
                            root.returnToSession(root.username)
                        else if (modelData.a === "off")
                            root.powerOff()
                        else
                            root.reboot()
                    }
                }
            }
        }
    }

    function tryLogin() {
        var user = username
        if (!user.length && userBox.currentText)
            user = userBox.currentText
        // Empty password + existing session → return (cancel Switch user)
        if (existingSessions && existingSessions.hasSession(user) && !passField.text.length) {
            returnToSession(user)
            return
        }
        loginRequested(user, passField.text, sessionIndex)
    }

    function notifyLoginFailed() {
        passField.text = ""
        passField.forceActiveFocus()
    }

    function ensureFocus() {
        passField.forceActiveFocus()
    }

    function handleKey(event) {
        if (event.key === Qt.Key_Escape && root.canReturnSession) {
            root.returnToSession(root.username)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_F1) {
            requestGamepadMode()
            event.accepted = true
        }
    }
}
