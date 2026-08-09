import QtQuick

Item {
    id: root
    property var theme
    property string password: ""
    property int focusRow: 0
    property int focusCol: 0
    property bool active: true

    implicitWidth: grid.implicitWidth
    implicitHeight: grid.implicitHeight
    height: implicitHeight
    width: parent ? parent.width : implicitWidth

    signal digit(string ch)
    signal backspace()
    signal confirm()
    signal requestKeyboard()

    // Final row is the keyboard toggle, centered under 0
    readonly property var keys: [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["⌫", "0", "↵"],
        ["⌨"]
    ]

    readonly property int keyGap: Math.max(9, width * 0.012)
    readonly property real keyW: Math.max(92, Math.min(140, width * 0.24))
    readonly property real keyH: Math.max(64, Math.min(96, keyW * 0.72))

    function move(dr, dc) {
        var last = keys.length - 1
        var nr = focusRow + dr
        var nc = focusCol + dc

        // Into / within the keyboard-toggle row (single centered key)
        if (nr >= last) {
            focusRow = last
            focusCol = 0
            return
        }
        if (nr < 0)
            nr = 0

        // Leaving the toggle upward — land on 0
        if (focusRow === last && dr < 0) {
            focusRow = last - 1
            focusCol = 1
            return
        }

        nc = Math.max(0, Math.min(keys[nr].length - 1, nc))
        focusRow = nr
        focusCol = nc
    }

    function activateFocused() {
        press(keys[focusRow][focusCol])
    }

    function press(label) {
        if (label === "⌫")
            root.backspace()
        else if (label === "↵")
            root.confirm()
        else if (label === "⌨")
            root.requestKeyboard()
        else
            root.digit(label)
    }

    Column {
        id: grid
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: root.keyGap

        Repeater {
            model: root.keys.length
            delegate: Item {
                property int r: index
                property bool toggleRow: r === root.keys.length - 1
                width: toggleRow ? root.keyW : (root.keyW * 3 + root.keyGap * 2)
                height: root.keyH
                anchors.horizontalCenter: parent.horizontalCenter

                Row {
                    spacing: root.keyGap
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter

                    Repeater {
                        model: root.keys[r].length
                        delegate: Rectangle {
                            property int c: index
                            property string label: root.keys[r][c]
                            property bool focused: root.active && root.focusRow === r && root.focusCol === c
                            property bool prime: label === "↵"
                            property bool kbdKey: label === "⌨"

                            width: root.keyW
                            height: root.keyH
                            radius: 14
                            color: prime ? theme.accent : theme.surf
                            border.width: focused ? 3 : 1
                            border.color: focused ? theme.accent
                                         : (prime ? theme.accent : theme.line)

                            Column {
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: label
                                    color: prime ? theme.onAccent : theme.tx
                                    font.family: kbdKey ? theme.fontUi : theme.fontMono
                                    font.pixelSize: kbdKey
                                        ? Math.max(22, Math.min(30, root.keyW * 0.28))
                                        : Math.max(26, Math.min(38, root.keyW * 0.34))
                                    font.weight: Font.Bold
                                }
                                Text {
                                    visible: kbdKey
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: qsTr("ABC")
                                    color: theme.tx2
                                    font.family: theme.fontUi
                                    font.pixelSize: Math.max(11, Math.min(14, root.keyW * 0.14))
                                    font.weight: Font.Bold
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.focusRow = r
                                    root.focusCol = c
                                    root.press(label)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
