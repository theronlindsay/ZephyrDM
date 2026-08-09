import QtQuick

Item {
    id: root
    property var theme
    property int focusRow: 1
    property int focusCol: 1
    property bool active: true

    // Fit the panel width; never prefer a fixed 980px that spills past the column.
    width: parent ? parent.width : implicitWidth
    implicitWidth: grid.implicitWidth
    implicitHeight: grid.implicitHeight
    height: implicitHeight
    clip: true

    signal typeChar(string ch)
    signal backspace()
    signal confirm()
    signal requestPin()

    readonly property var rows: [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "⌫"],
        ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
        ["a", "s", "d", "f", "g", "h", "j", "k", "l", "↵"],
        ["PIN", "z", "x", "c", "v", "b", "n", "m", ".", "↵"],
        ["space"]
    ]

    readonly property real rowGap: 6

    function keyWidthFor(rowLen, label) {
        var avail = Math.max(0, grid.width)
        var gaps = rowGap * Math.max(0, rowLen - 1)
        var cell = (avail - gaps) / Math.max(1, rowLen)
        if (label === "space")
            return Math.min(avail, Math.max(cell, avail * 0.42))
        if (label === "PIN")
            return Math.min(cell * 1.6, Math.max(56, cell))
        return cell
    }

    function move(dr, dc) {
        var nr = Math.max(0, Math.min(rows.length - 1, focusRow + dr))
        var nc = Math.max(0, Math.min(rows[nr].length - 1, focusCol + dc))
        focusRow = nr
        focusCol = nc
    }

    function activateFocused() {
        press(rows[focusRow][focusCol])
    }

    function press(label) {
        if (label === "⌫")
            root.backspace()
        else if (label === "↵")
            root.confirm()
        else if (label === "PIN")
            root.requestPin()
        else if (label === "space")
            root.typeChar(" ")
        else
            root.typeChar(label)
    }

    Column {
        id: grid
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width
        spacing: root.rowGap

        Repeater {
            model: root.rows.length
            delegate: Row {
                id: keyRow
                property int r: index
                property int n: root.rows[r].length
                spacing: root.rowGap
                anchors.horizontalCenter: parent.horizontalCenter
                width: grid.width

                Repeater {
                    model: keyRow.n
                    delegate: Rectangle {
                        property int c: index
                        property string label: root.rows[keyRow.r][c]
                        property bool focused: root.active && root.focusRow === keyRow.r && root.focusCol === c

                        width: root.keyWidthFor(keyRow.n, label)
                        height: Math.max(36, Math.min(52, root.width * 0.055))
                        radius: 9
                        color: theme.surf
                        border.width: focused ? 3 : 1
                        border.color: focused ? theme.accent : theme.line

                        Text {
                            anchors.centerIn: parent
                            width: parent.width - 4
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignHCenter
                            text: label === "space" ? qsTr("space") : label
                            color: theme.tx
                            font.family: theme.fontMono
                            font.pixelSize: Math.max(12, Math.min(16, parent.width * 0.35))
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.focusRow = keyRow.r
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
