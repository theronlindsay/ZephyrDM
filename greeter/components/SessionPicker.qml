import QtQuick
import Qt5Compat.GraphicalEffects

Item {
    id: root
    property var theme
    property var sessionDefaults
    property int currentIndex: 0
    property bool selecting: true

    readonly property var model: typeof sessionModel !== "undefined" ? sessionModel : stubModel
    readonly property int count: model && model.count !== undefined ? model.count : 0

    signal activated(int index)

    ListModel {
        id: stubModel
        ListElement { name: "Plasma"; file: "plasma.desktop" }
        ListElement { name: "Steam Big Picture"; file: "gamescope-session-steam.desktop" }
    }

    function move(delta) {
        if (count <= 0)
            return
        currentIndex = (currentIndex + delta + count) % count
    }

    function applyPreferred(kind) {
        if (!sessionDefaults)
            return
        var idx = kind === "gamepad" ? sessionDefaults.forGamepad(model)
                                     : sessionDefaults.forDesktop(model)
        if (idx >= 0)
            currentIndex = idx
    }

    function currentLabel() {
        if (sessionDefaults)
            return sessionDefaults.labelAt(model, currentIndex)
        return qsTr("Session %1").arg(currentIndex + 1)
    }

    Column {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        spacing: Math.max(28, root.height * 0.045)

        Text {
            text: qsTr("Where to?")
            color: theme.tx
            font.family: theme.fontUi
            font.pixelSize: Math.max(36, Math.min(56, root.width * 0.055))
            font.weight: Font.ExtraBold
        }

        Column {
            width: parent.width
            spacing: Math.max(18, root.height * 0.028)

            Repeater {
                model: root.model
                delegate: Item {
                    id: row
                    width: parent.width
                    height: Math.max(88, root.height * 0.14)
                    property bool focused: root.selecting && root.currentIndex === index
                    property string label: model.name || model.file || ("Session " + index)

                    // Accent bar
                    Rectangle {
                        width: 8
                        height: parent.height * 0.78
                        radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: focused ? theme.accent : "transparent"
                    }

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 36
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 24

                        Rectangle {
                            id: iconTile
                            width: Math.max(64, Math.min(88, root.height * 0.11))
                            height: width
                            radius: 14
                            color: focused ? theme.withAlpha(theme.accent, 0.18) : theme.surf2
                            border.width: focused ? 3 : 1
                            border.color: focused ? theme.accent : theme.line

                            property string iconSource: {
                                if (root.sessionDefaults)
                                    return root.sessionDefaults.iconFor(root.model, index)
                                return ""
                            }

                            // clip ignores radius — mask so the image follows the rounded tile
                            Image {
                                id: iconImg
                                anchors.fill: parent
                                visible: false
                                source: iconTile.iconSource
                                fillMode: Image.PreserveAspectCrop
                                smooth: true
                                asynchronous: true
                                mipmap: true
                            }

                            OpacityMask {
                                anchors.fill: parent
                                visible: iconTile.iconSource.length > 0
                                source: iconImg
                                maskSource: Rectangle {
                                    width: iconTile.width
                                    height: iconTile.height
                                    radius: iconTile.radius
                                }
                            }

                            // Fallback mark when no asset matches this session
                            Text {
                                anchors.centerIn: parent
                                visible: iconTile.iconSource.length === 0
                                text: (row.label || "?").charAt(0).toUpperCase()
                                color: focused ? theme.accent : theme.tx2
                                font.family: theme.fontUi
                                font.pixelSize: Math.max(22, iconTile.width * 0.42)
                                font.weight: Font.ExtraBold
                            }
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            Text {
                                text: row.label
                                color: focused ? theme.tx : theme.tx2
                                font.family: theme.fontUi
                                font.pixelSize: Math.max(30, Math.min(44, root.width * 0.045))
                                font.weight: focused ? Font.ExtraBold : Font.DemiBold
                            }
                            Text {
                                text: model.file || qsTr("Desktop session")
                                color: focused ? theme.accent : theme.tx2
                                font.family: theme.fontUi
                                font.pixelSize: Math.max(16, Math.min(22, root.width * 0.024))
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.currentIndex = index
                        onClicked: {
                            root.currentIndex = index
                            root.activated(index)
                        }
                    }

                    Behavior on x { NumberAnimation { duration: 90 } }
                    x: focused ? 14 : 0
                }
            }
        }
    }

    Component.onCompleted: applyPreferred("gamepad")
}
