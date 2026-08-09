import QtQuick

Item {
    id: root
    property var theme
    property int currentIndex: 0
    property int count: 0

    signal activated(int index, string userName, string displayName)

    // Prefer SDDM userModel when present; fall back to preview stubs.
    readonly property var model: typeof userModel !== "undefined" ? userModel : stubModel

    ListModel {
        id: stubModel
        ListElement { name: "ada"; realName: "Ada" }
        ListElement { name: "kai"; realName: "Kai" }
        ListElement { name: "rin"; realName: "Rin" }
    }

    Component.onCompleted: syncCount()
    onModelChanged: syncCount()

    function syncCount() {
        root.count = root.model && root.model.count !== undefined ? root.model.count : 0
        if (root.currentIndex >= root.count)
            root.currentIndex = Math.max(0, root.count - 1)
    }

    function displayName(i) {
        var m = root.model
        if (!m || i < 0 || i >= m.count)
            return ""
        var real = m.get ? (m.get(i).realName || "") : ""
        var uname = m.get ? (m.get(i).name || "") : ""
        // SDDM models expose roles via data; try both styles.
        if (!uname && m.data)
            uname = String(m.data(m.index(i, 0), Qt.UserRole + 1) || "")
        return real && real.length ? real : uname
    }

    function userName(i) {
        var m = root.model
        if (!m || i < 0 || i >= m.count)
            return ""
        if (m.get) {
            var row = m.get(i)
            if (row && row.name)
                return row.name
        }
        // SDDM UserModel: NameRole = Qt.UserRole + 1
        if (m.data && m.index)
            return String(m.data(m.index(i, 0), Qt.UserRole + 1) || "")
        return ""
    }

    function realName(i) {
        var m = root.model
        if (!m || i < 0 || i >= m.count)
            return ""
        if (m.get) {
            var row = m.get(i)
            if (row && row.realName)
                return row.realName
        }
        // SDDM UserModel: RealNameRole = Qt.UserRole + 2
        if (m.data && m.index)
            return String(m.data(m.index(i, 0), Qt.UserRole + 2) || "")
        return ""
    }

    function iconUrl(i) {
        var m = root.model
        if (!m || i < 0 || i >= m.count)
            return ""
        // SDDM exposes model.icon in delegates; also IconRole via data()
        if (m.get) {
            var row = m.get(i)
            if (row && row.icon)
                return String(row.icon)
        }
        // IconRole = Qt.UserRole + 4 (sddm UserModel)
        if (m.data && m.index) {
            var ic = m.data(m.index(i, 0), Qt.UserRole + 4)
            if (ic)
                return String(ic)
        }
        return ""
    }

    function move(delta) {
        if (count <= 0)
            return
        currentIndex = (currentIndex + delta + count) % count
    }

    Column {
        anchors.centerIn: parent
        width: parent.width
        spacing: 28

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: qsTr("Who's playing?")
            color: theme.tx
            font.family: theme.fontUi
            font.pixelSize: Math.max(42, Math.min(72, root.width * 0.048))
            font.weight: Font.ExtraBold
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: qsTr("Select a user")
            color: theme.tx2
            font.family: theme.fontUi
            font.pixelSize: Math.max(20, Math.min(28, root.width * 0.018))
        }

        Row {
            id: tileRow
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Math.max(24, root.width * 0.022)
            topPadding: 20

            Repeater {
                model: root.model
                delegate: Column {
                    id: tile
                    spacing: 16
                    property int idx: index
                    property bool focused: root.currentIndex === index
                    property var colors: theme.avatarColors(model.name || model.realName || "?")
                    property string label: model.realName && model.realName.length ? model.realName : model.name
                    property string glyph: theme.glyphFor(label)
                    property string face: {
                        if (model.icon)
                            return String(model.icon)
                        return root.iconUrl(index)
                    }
                    property bool hasFace: face.length > 0

                    Rectangle {
                        width: Math.max(140, Math.min(210, root.width * 0.13))
                        height: width
                        radius: 18
                        clip: true
                        gradient: Gradient {
                            GradientStop { position: 0; color: tile.colors[0] }
                            GradientStop { position: 1; color: tile.colors[1] }
                        }
                        border.width: focused ? 5 : 0
                        border.color: theme.accent
                        scale: focused ? 1.05 : 1.0
                        Behavior on scale { NumberAnimation { duration: 90 } }

                        layer.enabled: focused
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: -10
                            radius: 22
                            color: "transparent"
                            border.width: focused ? 2 : 0
                            border.color: theme.withAlpha(theme.accent, 0.45)
                            z: -1
                        }

                        Image {
                            anchors.fill: parent
                            source: tile.face
                            visible: tile.hasFace
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            smooth: true
                            mipmap: true
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: !tile.hasFace
                            text: tile.glyph
                            color: "#e6ffffff"
                            font.family: theme.fontUi
                            font.pixelSize: Math.max(36, parent.width * 0.3)
                            font.weight: Font.ExtraBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.currentIndex = tile.idx
                            onClicked: root.activated(tile.idx, model.name || "", tile.label)
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: tile.label
                        color: theme.tx
                        opacity: focused ? 1 : 0
                        font.family: theme.fontUi
                        font.pixelSize: Math.max(20, Math.min(26, root.width * 0.016))
                        font.weight: Font.Bold
                        Behavior on opacity { NumberAnimation { duration: 100 } }
                    }
                }
            }
        }
    }

    Connections {
        target: root.model && root.model.countChanged !== undefined ? root.model : null
        function onCountChanged() { root.syncCount() }
    }
}
