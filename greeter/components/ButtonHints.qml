import QtQuick

Item {
    id: hints
    property var theme
    // [{ btn, label, action? }] — action is optional; when set, the chip is clickable
    property var items: []

    signal activated(string action)

    height: row.height
    width: row.width

    Row {
        id: row
        spacing: Math.max(16, hints.width > 0 ? hints.width * 0.02 : 16)
        anchors.right: parent.right

        Repeater {
            model: hints.items
            delegate: Item {
                id: chip
                property string actionId: modelData.action || ""
                property bool clickable: actionId.length > 0
                property bool hovered: false

                height: 36
                width: chipRow.implicitWidth + (clickable ? 8 : 0)

                Row {
                    id: chipRow
                    spacing: 10
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        width: Math.max(30, btnLabel.implicitWidth + 18)
                        height: 30
                        radius: 999
                        color: chip.clickable && chip.hovered
                               ? theme.withAlpha(theme.accent, 0.18)
                               : "transparent"
                        border.width: 2
                        border.color: chip.clickable && chip.hovered ? theme.accent : theme.tx2
                        Behavior on border.color { ColorAnimation { duration: 100 } }
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            id: btnLabel
                            anchors.centerIn: parent
                            text: modelData.btn
                            color: theme.tx
                            font.family: theme.fontUi
                            font.pixelSize: 14
                            font.weight: Font.ExtraBold
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: chip.clickable && chip.hovered ? theme.tx : theme.tx2
                        font.family: theme.fontUi
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                        font.capitalization: Font.AllUppercase
                        Behavior on color { ColorAnimation { duration: 100 } }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: chip.clickable
                    hoverEnabled: true
                    cursorShape: chip.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onEntered: chip.hovered = true
                    onExited: chip.hovered = false
                    onClicked: hints.activated(chip.actionId)
                }
            }
        }
    }
}
