import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import QtQuick.Effects
import QtQuick.Layouts

ApplicationWindow {
    id: root
    visible: true
    width: 1160
    height: 740
    minimumWidth: 860
    minimumHeight: 540
    title: "MusicShelf"
    color: bridge.palette.windowBg

    readonly property var pal: bridge.palette
    property bool lyricsOpen: false
    property bool nowPlayingOpen: false

    Behavior on color {
        ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
    }

    property bool pendingLyricsAutoOpen: false

    Connections {
        target: bridge
        function onLyricsChanged() {
            if (!bridge.hasLyrics) {
                root.lyricsOpen = false
            } else if (root.pendingLyricsAutoOpen) {
                root.pendingLyricsAutoOpen = false
                root.lyricsOpen = true
            }
        }
    }

    function formatTime(ms) {
        var totalSec = Math.floor(ms / 1000)
        var mins = Math.floor(totalSec / 60)
        var secs = totalSec % 60
        return mins + ":" + (secs < 10 ? "0" : "") + secs
    }

    // Minimal 3-bar animated equalizer for active playing track
    component EqualizerBars: Row {
        id: eq
        property color barColor: root.pal.accent
        property bool active: true
        spacing: 2
        height: 12

        Repeater {
            model: [
                { minH: 3, maxH: 12, dur: 420 },
                { minH: 4, maxH: 10, dur: 320 },
                { minH: 3, maxH: 11, dur: 510 }
            ]
            Rectangle {
                width: 2.5
                height: modelData.minH
                radius: 1.25
                color: eq.barColor
                anchors.bottom: parent.bottom

                SequentialAnimation on height {
                    running: eq.active && eq.visible
                    loops: Animation.Infinite
                    NumberAnimation { to: modelData.maxH; duration: modelData.dur; easing.type: Easing.InOutSine }
                    NumberAnimation { to: modelData.minH; duration: modelData.dur; easing.type: Easing.InOutSine }
                }
            }
        }
    }

    // Reusable rounded cover with true GPU rounded mask
    component RoundedCover: Item {
        id: rc
        property string source: ""
        property real radius: 10
        property int iconSize: 28
        property color borderColor: root.pal.hairline

        Rectangle {
            anchors.fill: parent
            radius: rc.radius
            color: root.pal.controlBg
            visible: rc.source === ""
        }

        Item {
            id: maskItem
            anchors.fill: parent
            layer.enabled: true
            visible: false
            Rectangle {
                anchors.fill: parent
                radius: rc.radius
                color: "#FFFFFF"
            }
        }

        Image {
            id: rawImg
            anchors.fill: parent
            source: rc.source
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: false
        }

        MultiEffect {
            anchors.fill: parent
            source: rawImg
            maskEnabled: true
            maskSource: maskItem
            visible: rc.source !== ""
        }

        Text {
            anchors.centerIn: parent
            text: "󰝚"
            color: root.pal.textDim
            font.pixelSize: rc.iconSize
            visible: rc.source === ""
        }

        Rectangle {
            anchors.fill: parent
            radius: rc.radius
            color: "transparent"
            border.color: rc.borderColor
            border.width: 1
            Behavior on border.color { ColorAnimation { duration: 120 } }
        }
    }

    // Reusable smooth marquee for overflowing titles/artists
    component MarqueeText: Item {
        id: mt
        property string text: ""
        property color color: root.pal.textPrimary
        property int fontPixelSize: 13
        property int fontWeight: Font.Normal
        property bool active: false

        readonly property real overflow: Math.max(0, scrollingLabel.implicitWidth - width)
        readonly property bool shouldScroll: active && overflow > 2 && width > 0

        implicitHeight: staticLabel.implicitHeight
        height: implicitHeight
        clip: true

        Label {
            id: staticLabel
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: mt.text
            color: mt.color
            font.pixelSize: mt.fontPixelSize
            font.weight: mt.fontWeight
            elide: Text.ElideRight
            visible: !mt.shouldScroll
        }

        Label {
            id: scrollingLabel
            x: 0
            anchors.verticalCenter: parent.verticalCenter
            text: mt.text
            color: mt.color
            font.pixelSize: mt.fontPixelSize
            font.weight: mt.fontWeight
            visible: mt.shouldScroll

            SequentialAnimation on x {
                running: mt.shouldScroll
                loops: Animation.Infinite

                PauseAnimation { duration: 750 }
                NumberAnimation {
                    from: 0
                    to: -mt.overflow
                    duration: Math.max(1400, Math.round((mt.overflow / 38) * 1000))
                    easing.type: Easing.InOutSine
                }
                PauseAnimation { duration: 1100 }
                NumberAnimation {
                    from: -mt.overflow
                    to: 0
                    duration: 550
                    easing.type: Easing.OutCubic
                }
            }
        }

        onShouldScrollChanged: {
            if (!shouldScroll) {
                scrollingLabel.x = 0
            }
        }
    }

    // Reusable real frosted-glass backdrop that adapts to the active theme
    // Cover art with View Album-style animated playing bars overlay
    component TrackCoverTile: Item {
        id: tile
        property string source: ""
        property bool isCurrent: false
        property bool isPlaying: false
        property real size: 36

        implicitWidth: size
        implicitHeight: size

        RoundedCover {
            anchors.fill: parent
            source: tile.source
            radius: 7
            iconSize: 15
            opacity: tile.isCurrent ? 0.38 : 1.0
            Behavior on opacity { NumberAnimation { duration: 150 } }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 26
            height: 26
            radius: 13
            visible: tile.isCurrent
            color: root.pal.accentSoft
            border.color: root.pal.accentBorder
            border.width: 1

            Row {
                anchors.centerIn: parent
                spacing: 2
                visible: tile.isPlaying

                Repeater {
                    model: [
                        { minH: 4, maxH: 12, dur: 420 },
                        { minH: 5, maxH: 14, dur: 340 },
                        { minH: 4, maxH: 10, dur: 490 }
                    ]
                    delegate: Rectangle {
                        width: 2.5
                        height: modelData.minH
                        radius: 1.25
                        color: root.pal.accent
                        anchors.bottom: parent.bottom

                        SequentialAnimation on height {
                            running: tile.isCurrent && tile.isPlaying
                            loops: Animation.Infinite
                            NumberAnimation { to: modelData.maxH; duration: modelData.dur; easing.type: Easing.InOutSine }
                            NumberAnimation { to: modelData.minH; duration: modelData.dur; easing.type: Easing.InOutSine }
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: !tile.isPlaying
                text: "󰏤"
                color: root.pal.accent
                font.pixelSize: 12
            }
        }
    }

    component FrostedGlassBg: Item {
        id: fg
        property real radius: 14
        property bool active: true
        property real tintOpacity: 0.44

        readonly property point scenePos: active ? fg.mapToItem(appContentRoot, 0, 0) : Qt.point(0, 0)

        ShaderEffectSource {
            id: fgSrc
            anchors.fill: parent
            sourceItem: appContentRoot
            sourceRect: Qt.rect(fg.scenePos.x, fg.scenePos.y, fg.width, fg.height)
            live: fg.active
            hideSource: false
            visible: false
        }

        Item {
            id: fgMask
            anchors.fill: parent
            layer.enabled: true
            visible: false
            Rectangle {
                anchors.fill: parent
                radius: fg.radius
                color: "#FFFFFF"
            }
        }

        MultiEffect {
            anchors.fill: parent
            source: fgSrc
            blurEnabled: true
            blur: 1.0
            blurMax: 56
            autoPaddingEnabled: false
            maskEnabled: true
            maskSource: fgMask
        }

        // Subtle neutral dark scrim so bright covers behind never wash out muted text
        Rectangle {
            anchors.fill: parent
            radius: fg.radius
            color: "#000000"
            opacity: 0.22
        }

        // Theme-adaptive translucent veil (no hardcoded blue tint)
        Rectangle {
            anchors.fill: parent
            radius: fg.radius
            color: root.pal.windowBg
            opacity: fg.tintOpacity
            Behavior on color { ColorAnimation { duration: 220 } }
        }

        Rectangle {
            anchors.fill: parent
            radius: fg.radius
            color: "transparent"
            border.color: "#22FFFFFF"
            border.width: 1
        }
    }

    FolderDialog {
        id: libraryFolderDialog
        title: "Select library root folder"
        currentFolder: "file://" + bridge.libraryDirectory
        onAccepted: bridge.setLibraryDirectory(selectedFolder)
    }

    // Unified Settings Modal (Real Frosted Glass + Tabs)
    Popup {
        id: settingsModal
        anchors.centerIn: Overlay.overlay
        width: 480
        modal: true
        focus: true
        padding: 20
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        property string activeTab: "general"
        property string draftFormat: bridge.downloadFormat

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 160; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; from: 0.96; to: 1.0; duration: 160; easing.type: Easing.OutCubic }
            }
        }
        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 120; easing.type: Easing.InCubic }
                NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 120; easing.type: Easing.InCubic }
            }
        }

        onAboutToShow: {
            draftFormat = bridge.downloadFormat
            overwriteCheck.checked = bridge.downloadOverwrite
            lyricsCheck.checked = bridge.downloadLyrics

            var s = bridge.scrobbleSettings
            lbCheck.checked = Boolean(s.listenbrainzEnabled)
            lbTokenField.text = s.listenbrainzToken || ""
            lfmCheck.checked = Boolean(s.lastfmEnabled)
            lfmKeyField.text = s.lastfmApiKey || ""
            lfmSecretField.text = s.lastfmApiSecret || ""
            lfmSessionField.text = s.lastfmSessionKey || ""
        }

        background: FrostedGlassBg { radius: 14; active: settingsModal.visible; tintOpacity: 0.62 }

        contentItem: ColumnLayout {
            spacing: 14

            // Header + Online indicator + Close
            RowLayout {
                Layout.fillWidth: true

                Label {
                    text: "Settings"
                    color: root.pal.textPrimary
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                }

                Label {
                    text: bridge.isOnline ? "Online" : "Offline"
                    color: bridge.isOnline ? root.pal.accent : root.pal.textDim
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }

            // Minimalist Underline Tabs
            RowLayout {
                Layout.fillWidth: true
                spacing: 18

                Repeater {
                    model: [
                        { key: "general", label: "General" },
                        { key: "audio", label: "Audio" },
                        { key: "scrobbling", label: "Scrobbling" },
                        { key: "maintenance", label: "Maintenance" },
                        { key: "shortcuts", label: "Shortcuts" }
                    ]
                    delegate: Item {
                        readonly property bool active: settingsModal.activeTab === modelData.key
                        height: 26
                        width: tabLbl.implicitWidth + 6

                        Label {
                            id: tabLbl
                            anchors.centerIn: parent
                            text: modelData.label
                            color: active
                                ? root.pal.textPrimary
                                : (tabMouse.containsMouse ? root.pal.textSecondary : root.pal.textMuted)
                            font.pixelSize: 12
                            font.weight: active ? Font.DemiBold : Font.Normal
                            Behavior on color { ColorAnimation { duration: 120 } }
                        }

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            width: active ? tabLbl.implicitWidth : 0
                            height: 2
                            radius: 1
                            color: root.pal.accent
                            Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        }

                        MouseArea {
                            id: tabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: settingsModal.activeTab = modelData.key
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: "#18FFFFFF"
            }

            // TAB 1: General (Folder, Download Format, Overwrite, Auto Lyrics)
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 12
                visible: settingsModal.activeTab === "general"

                Label {
                    text: "Download Format"
                    color: root.pal.textSecondary
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: bridge.availableFormats
                        delegate: Item {
                            readonly property bool selected: settingsModal.draftFormat === modelData
                            Layout.fillWidth: true
                            height: 30

                            Rectangle {
                                anchors.fill: parent
                                radius: 7
                                color: selected
                                    ? root.pal.accentSoft
                                    : (fmtMouse.containsMouse ? "#1EFFFFFF" : "#12FFFFFF")
                                border.color: selected ? root.pal.accentBorder : "#18FFFFFF"
                                border.width: 1
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Label {
                                    anchors.centerIn: parent
                                    text: modelData.toUpperCase()
                                    color: selected ? root.pal.accent : root.pal.textSecondary
                                    font.pixelSize: 11
                                    font.weight: selected ? Font.DemiBold : Font.Normal
                                }
                            }

                            MouseArea {
                                id: fmtMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: settingsModal.draftFormat = modelData
                            }
                        }
                    }
                }

                CheckBox {
                    id: lyricsCheck
                    text: "Fetch synced lyrics (.lrc) automatically on download"
                    contentItem: Text {
                        text: lyricsCheck.text
                        color: root.pal.textPrimary
                        font.pixelSize: 12
                        leftPadding: lyricsCheck.indicator.width + 8
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                CheckBox {
                    id: overwriteCheck
                    text: "Overwrite existing tracks when re-downloading"
                    contentItem: Text {
                        text: overwriteCheck.text
                        color: root.pal.textPrimary
                        font.pixelSize: 12
                        leftPadding: overwriteCheck.indicator.width + 8
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Layout.topMargin: 4

                    Label {
                        text: "Library: " + bridge.libraryDirectory
                        color: root.pal.textMuted
                        font.pixelSize: 11
                        elide: Text.ElideMiddle
                        Layout.fillWidth: true
                    }

                    Button {
                        text: "Change folder"
                        onClicked: libraryFolderDialog.open()
                        background: Rectangle {
                            radius: 7
                            color: parent.hovered ? "#22FFFFFF" : "#14FFFFFF"
                            border.color: "#1CFFFFFF"
                            border.width: 1
                            implicitHeight: 28
                        }
                        contentItem: Text {
                            text: parent.text
                            color: root.pal.textPrimary
                            font.pixelSize: 11
                            leftPadding: 10
                            rightPadding: 10
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }

            // TAB 2: Audio (ReplayGain, Gapless, Engine Info)
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 14
                visible: settingsModal.activeTab === "audio"

                RowLayout {
                    Layout.fillWidth: true
                    Label {
                        text: "Audio Engine"
                        color: root.pal.textSecondary
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                    Label {
                        text: bridge.eqSupported ? "libmpv (Native DSP)" : "Qt Multimedia (Fallback)"
                        color: bridge.eqSupported ? root.pal.accent : root.pal.textMuted
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Label {
                        text: "ReplayGain"
                        color: root.pal.textPrimary
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }

                    Repeater {
                        model: [
                            { key: "off", label: "Off" },
                            { key: "track", label: "Track" },
                            { key: "album", label: "Album" }
                        ]
                        delegate: Item {
                            readonly property bool active: bridge.replaygainMode === modelData.key
                            width: 60
                            height: 28

                            Rectangle {
                                anchors.fill: parent
                                radius: 7
                                color: active ? root.pal.accentSoft : "#12FFFFFF"
                                border.color: active ? root.pal.accentBorder : "#18FFFFFF"
                                border.width: 1
                                Label {
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: active ? root.pal.accent : root.pal.textSecondary
                                    font.pixelSize: 11
                                    font.weight: active ? Font.DemiBold : Font.Normal
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: bridge.eqSupported
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bridge.setReplaygainMode(modelData.key)
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label {
                            text: "Gapless Playback"
                            color: root.pal.textPrimary
                            font.pixelSize: 12
                        }
                        Label {
                            text: "Preloads the next track for seamless album transitions"
                            color: root.pal.textMuted
                            font.pixelSize: 10
                        }
                    }

                    Button {
                        text: bridge.gaplessEnabled ? "On" : "Off"
                        enabled: bridge.eqSupported
                        onClicked: bridge.setGaplessEnabled(!bridge.gaplessEnabled)
                        background: Rectangle {
                            radius: 7
                            color: bridge.gaplessEnabled ? root.pal.accentSoft : "#12FFFFFF"
                            border.color: bridge.gaplessEnabled ? root.pal.accentBorder : "#18FFFFFF"
                            border.width: 1
                            implicitWidth: 52
                            implicitHeight: 28
                        }
                        contentItem: Text {
                            text: parent.text
                            color: bridge.gaplessEnabled ? root.pal.accent : root.pal.textMuted
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }

            // TAB 3: Scrobbling
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10
                visible: settingsModal.activeTab === "scrobbling"

                CheckBox {
                    id: lbCheck
                    text: "Enable ListenBrainz"
                    contentItem: Text {
                        text: lbCheck.text
                        color: root.pal.textPrimary
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        leftPadding: lbCheck.indicator.width + 8
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                TextField {
                    id: lbTokenField
                    Layout.fillWidth: true
                    enabled: lbCheck.checked
                    echoMode: TextInput.Password
                    placeholderText: "ListenBrainz User Token"
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7
                        color: "#16FFFFFF"
                        border.color: lbTokenField.activeFocus ? root.pal.accentBorder : "#1CFFFFFF"
                        border.width: 1
                        implicitHeight: 32
                    }
                }

                CheckBox {
                    id: lfmCheck
                    text: "Enable Last.fm"
                    contentItem: Text {
                        text: lfmCheck.text
                        color: root.pal.textPrimary
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        leftPadding: lfmCheck.indicator.width + 8
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                TextField {
                    id: lfmKeyField
                    Layout.fillWidth: true
                    enabled: lfmCheck.checked
                    placeholderText: "Last.fm API Key"
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7
                        color: "#16FFFFFF"
                        border.color: lfmKeyField.activeFocus ? root.pal.accentBorder : "#1CFFFFFF"
                        border.width: 1
                        implicitHeight: 32
                    }
                }

                TextField {
                    id: lfmSecretField
                    Layout.fillWidth: true
                    enabled: lfmCheck.checked
                    echoMode: TextInput.Password
                    placeholderText: "Last.fm API Secret"
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7
                        color: "#16FFFFFF"
                        border.color: lfmSecretField.activeFocus ? root.pal.accentBorder : "#1CFFFFFF"
                        border.width: 1
                        implicitHeight: 32
                    }
                }

                TextField {
                    id: lfmSessionField
                    Layout.fillWidth: true
                    enabled: lfmCheck.checked
                    echoMode: TextInput.Password
                    placeholderText: "Last.fm Session Key"
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7
                        color: "#16FFFFFF"
                        border.color: lfmSessionField.activeFocus ? root.pal.accentBorder : "#1CFFFFFF"
                        border.width: 1
                        implicitHeight: 32
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Label {
                        text: "Offline cache: " + (bridge.scrobbleSettings.pendingCount || 0)
                        color: root.pal.textMuted
                        font.pixelSize: 11
                        Layout.fillWidth: true
                    }
                    Button {
                        id: syncScrobbleBtn
                        text: "Sync now"
                        enabled: bridge.isOnline && (bridge.scrobbleSettings.pendingCount || 0) > 0
                        onClicked: bridge.syncScrobblesNow()
                        background: Rectangle {
                            radius: 7
                            color: syncScrobbleBtn.hovered ? "#22FFFFFF" : "#12FFFFFF"
                            border.color: "#1CFFFFFF"
                            border.width: 1
                            implicitHeight: 28
                        }
                        contentItem: Text {
                            text: parent.text
                            color: syncScrobbleBtn.enabled ? root.pal.textPrimary : root.pal.textDim
                            font.pixelSize: 11
                            leftPadding: 10
                            rightPadding: 10
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }

            // TAB 4: Maintenance (Library Audit + Batch Missing Lyrics)
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 12
                visible: settingsModal.activeTab === "maintenance"

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label {
                            text: "Library Audit"
                            color: root.pal.textPrimary
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        Label {
                            text: bridge.auditSummary.ran
                                ? bridge.auditSummary.message
                                : "Scan for corrupted, misplaced files, or missing .lrc"
                            color: root.pal.textMuted
                            font.pixelSize: 10
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }
                    }

                    Button {
                        text: "Run audit"
                        onClicked: bridge.runLibraryAudit()
                        background: Rectangle {
                            radius: 7
                            color: parent.hovered ? root.pal.accent : root.pal.accentSoft
                            border.color: root.pal.accentBorder
                            border.width: 1
                            implicitHeight: 28
                        }
                        contentItem: Text {
                            text: parent.text
                            color: parent.hovered ? root.pal.accentText : root.pal.textPrimary
                            font.pixelSize: 11; font.weight: Font.DemiBold
                            leftPadding: 10; rightPadding: 10
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }

                // Audit KPI badges
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: Boolean(bridge.auditSummary.ran)

                    Repeater {
                        model: [
                            { label: "Corrupted", val: bridge.auditSummary.corrupted || 0 },
                            { label: "Misplaced", val: bridge.auditSummary.misplaced || 0 },
                            { label: "Missing LRC", val: bridge.auditSummary.missingLyrics || 0 }
                        ]
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            height: 44
                            radius: 8
                            color: "#14FFFFFF"
                            border.color: "#1EFFFFFF"
                            border.width: 1
                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1
                                Label {
                                    text: String(modelData.val)
                                    color: modelData.val > 0 ? root.pal.accent : root.pal.textPrimary
                                    font.pixelSize: 14; font.weight: Font.DemiBold
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                Label {
                                    text: modelData.label
                                    color: root.pal.textMuted
                                    font.pixelSize: 10
                                    Layout.alignment: Qt.AlignHCenter
                                }
                            }
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; height: 1; color: "#18FFFFFF" }

                // Batch Missing Lyrics Fetcher
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label {
                            text: "Fetch Missing Lyrics (.lrc)"
                            color: root.pal.textPrimary
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        Label {
                            text: bridge.lyricsBatchStatus.message.length > 0
                                ? bridge.lyricsBatchStatus.message
                                : "Download synced lyrics from LRCLIB for tracks without .lrc"
                            color: bridge.lyricsBatchStatus.running ? root.pal.accent : root.pal.textMuted
                            font.pixelSize: 10
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }
                    }

                    Button {
                        text: bridge.lyricsBatchStatus.running ? "Working..." : "Fetch all"
                        enabled: !bridge.lyricsBatchStatus.running && bridge.isOnline
                        onClicked: bridge.fetchMissingLyricsBatch()
                        background: Rectangle {
                            radius: 7
                            color: parent.hovered ? root.pal.accent : root.pal.accentSoft
                            border.color: root.pal.accentBorder
                            border.width: 1
                            implicitHeight: 28
                        }
                        contentItem: Text {
                            text: parent.text
                            color: parent.enabled ? (parent.hovered ? root.pal.accentText : root.pal.textPrimary) : root.pal.textDim
                            font.pixelSize: 11; font.weight: Font.DemiBold
                            leftPadding: 10; rightPadding: 10
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }

            // TAB 4: Shortcuts
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 8
                visible: settingsModal.activeTab === "shortcuts"

                Repeater {
                    model: [
                        { key: "Space", desc: "Play / Pause" },
                        { key: "Ctrl + ← / →", desc: "Previous / Next track" },
                        { key: "F", desc: "Toggle immersive Now Playing" },
                        { key: "Ctrl + K  or  /", desc: "Focus search bar" },
                        { key: "Esc", desc: "Close Now Playing / Unfocus" }
                    ]
                    delegate: RowLayout {
                        Layout.fillWidth: true
                        Label {
                            text: modelData.desc
                            color: root.pal.textSecondary
                            font.pixelSize: 12
                            Layout.fillWidth: true
                        }
                        Rectangle {
                            radius: 5
                            color: "#18FFFFFF"
                            border.color: "#22FFFFFF"
                            border.width: 1
                            implicitWidth: keyLbl.implicitWidth + 12
                            implicitHeight: 22
                            Label {
                                id: keyLbl
                                anchors.centerIn: parent
                                text: modelData.key
                                color: root.pal.accent
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: "#18FFFFFF"
            }

            // Footer: Save & Close
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                Button {
                    text: "Close"
                    onClicked: settingsModal.close()
                    background: Rectangle {
                        radius: 7
                        color: parent.hovered ? "#1CFFFFFF" : "transparent"
                        implicitHeight: 30
                    }
                    contentItem: Text {
                        text: parent.text
                        color: root.pal.textMuted
                        font.pixelSize: 11
                        leftPadding: 12
                        rightPadding: 12
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                Button {
                    id: saveAllSettingsBtn
                    text: "Save"
                    onClicked: {
                        bridge.saveGeneralSettings(
                            settingsModal.draftFormat,
                            overwriteCheck.checked,
                            lyricsCheck.checked
                        )
                        bridge.saveScrobbleSettings(
                            lbCheck.checked,
                            lbTokenField.text,
                            lfmCheck.checked,
                            lfmKeyField.text,
                            lfmSecretField.text,
                            lfmSessionField.text
                        )
                        settingsModal.close()
                    }
                    background: Rectangle {
                        radius: 7
                        color: saveAllSettingsBtn.hovered ? root.pal.accent : root.pal.accentSoft
                        border.color: root.pal.accentBorder
                        border.width: 1
                        implicitHeight: 30
                    }
                    contentItem: Text {
                        text: parent.text
                        color: saveAllSettingsBtn.hovered ? root.pal.accentText : root.pal.textPrimary
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        leftPadding: 16
                        rightPadding: 16
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }

    // 10-Band Equalizer — Real Frosted Glass Popover + Live Frequency Curve
    // Unified Add-to-Playlist Frosted-Glass Popover (tracks & full albums, always allows creating)
    // Cover Art File Dialog
    FileDialog {
        id: coverFileDialog
        title: "Select Cover Image"
        nameFilters: ["Images (*.jpg *.jpeg *.png *.webp)"]
        onAccepted: {
            metadataModal.draftCoverUrl = selectedFile.toString()
        }
    }

    // Quick Album Metadata & Cover Editor (Frosted Glass)
    Popup {
        id: metadataModal
        anchors.centerIn: Overlay.overlay
        width: 420
        modal: true
        focus: true
        padding: 20
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        property string origArtist: ""
        property string origAlbum: ""
        property string draftCoverUrl: ""

        function openForAlbum(artist, album) {
            origArtist = artist || ""
            origAlbum = album || ""
            metaArtistInput.text = origArtist
            metaAlbumInput.text = origAlbum
            metaYearInput.text = ""
            draftCoverUrl = ""
            open()
            metaAlbumInput.forceActiveFocus()
        }

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 150; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; from: 0.96; to: 1.0; duration: 150; easing.type: Easing.OutCubic }
            }
        }
        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 110; easing.type: Easing.InCubic }
                NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 110; easing.type: Easing.InCubic }
            }
        }

        background: FrostedGlassBg {
            radius: 14
            active: metadataModal.visible
            tintOpacity: 0.62
        }

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                text: "Edit Album Metadata & Cover"
                color: root.pal.textPrimary
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Label { text: "Artist"; color: root.pal.textMuted; font.pixelSize: 11 }
                TextField {
                    id: metaArtistInput
                    Layout.fillWidth: true
                    color: root.pal.textPrimary
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7; color: "#18FFFFFF"
                        border.color: metaArtistInput.activeFocus ? root.pal.accentBorder : "#22FFFFFF"
                        border.width: 1; implicitHeight: 32
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Label { text: "Album"; color: root.pal.textMuted; font.pixelSize: 11 }
                TextField {
                    id: metaAlbumInput
                    Layout.fillWidth: true
                    color: root.pal.textPrimary
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7; color: "#18FFFFFF"
                        border.color: metaAlbumInput.activeFocus ? root.pal.accentBorder : "#22FFFFFF"
                        border.width: 1; implicitHeight: 32
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Label { text: "Year (optional)"; color: root.pal.textMuted; font.pixelSize: 11 }
                TextField {
                    id: metaYearInput
                    Layout.fillWidth: true
                    placeholderText: "e.g. 2024 (leave empty to keep current)"
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 12
                    background: Rectangle {
                        radius: 7; color: "#18FFFFFF"
                        border.color: metaYearInput.activeFocus ? root.pal.accentBorder : "#22FFFFFF"
                        border.width: 1; implicitHeight: 32
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    text: metadataModal.draftCoverUrl.length > 0
                        ? "New cover: " + metadataModal.draftCoverUrl.split("/").pop()
                        : "Cover art: keep current"
                    color: metadataModal.draftCoverUrl.length > 0 ? root.pal.accent : root.pal.textMuted
                    font.pixelSize: 11
                    elide: Text.ElideMiddle
                    Layout.fillWidth: true
                }
                Button {
                    text: "Choose image"
                    onClicked: coverFileDialog.open()
                    background: Rectangle {
                        radius: 7
                        color: parent.hovered ? "#22FFFFFF" : "#14FFFFFF"
                        border.color: "#20FFFFFF"
                        border.width: 1
                        implicitHeight: 28
                    }
                    contentItem: Text {
                        text: parent.text
                        color: root.pal.textPrimary
                        font.pixelSize: 11
                        leftPadding: 10; rightPadding: 10
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: "#18FFFFFF" }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Item { Layout.fillWidth: true }
                Button {
                    text: "Cancel"
                    onClicked: metadataModal.close()
                    background: Rectangle { radius: 7; color: parent.hovered ? "#1CFFFFFF" : "transparent"; implicitHeight: 30 }
                    contentItem: Text { text: parent.text; color: root.pal.textMuted; font.pixelSize: 11; leftPadding: 12; rightPadding: 12; verticalAlignment: Text.AlignVCenter }
                }
                Button {
                    text: "Save changes"
                    onClicked: {
                        bridge.updateAlbumMetadata(
                            metadataModal.origArtist,
                            metadataModal.origAlbum,
                            metaArtistInput.text,
                            metaAlbumInput.text,
                            metaYearInput.text,
                            metadataModal.draftCoverUrl
                        )
                        metadataModal.close()
                    }
                    background: Rectangle {
                        radius: 7
                        color: parent.hovered ? root.pal.accent : root.pal.accentSoft
                        border.color: root.pal.accentBorder
                        border.width: 1
                        implicitHeight: 30
                    }
                    contentItem: Text {
                        text: parent.text
                        color: parent.hovered ? root.pal.accentText : root.pal.textPrimary
                        font.pixelSize: 11; font.weight: Font.DemiBold
                        leftPadding: 14; rightPadding: 14
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }

    Popup {
        id: playlistPickerPopup
        width: 272
        padding: 14
        modal: false
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        property string mode: "track"
        property string targetTrackPath: ""
        property string targetArtist: ""
        property string targetAlbum: ""
        property string targetLabel: ""

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 150; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; from: 0.96; to: 1.0; duration: 150; easing.type: Easing.OutCubic }
            }
        }
        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 110; easing.type: Easing.InCubic }
                NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 110; easing.type: Easing.InCubic }
            }
        }

        function openNear(anchorItem) {
            var listH = bridge.playlists.length > 0 ? Math.min(180, bridge.playlists.length * 32) : 24
            var estH = Math.min(316, 126 + listH)
            if (anchorItem && typeof anchorItem.mapToItem === "function") {
                var pt = anchorItem.mapToItem(appContentRoot, anchorItem.width, 0)
                var px = Math.max(12, Math.min(root.width - width - 12, pt.x - width))
                var py = pt.y - estH - 8
                if (py < 12) {
                    py = Math.max(12, Math.min(root.height - estH - 12, pt.y + anchorItem.height + 8))
                }
                x = px
                y = py
            } else {
                x = Math.max(12, (root.width - width) / 2)
                y = Math.max(12, (root.height - estH) / 2)
            }
            newPlPickerInput.text = ""
            open()
        }

        function openForTrack(anchorItem, trackPath, label) {
            if (!trackPath || trackPath.length === 0) return
            mode = "track"
            targetTrackPath = trackPath
            targetArtist = ""
            targetAlbum = ""
            targetLabel = label || ""
            openNear(anchorItem)
        }

        function openForAlbum(artist, album) {
            if (!album || album.length === 0) return
            mode = "album"
            targetTrackPath = ""
            targetArtist = artist || ""
            targetAlbum = album
            targetLabel = artist ? (artist + " — " + album) : album
            openNear(null)
        }

        function addToExisting(plId) {
            if (mode === "album") {
                bridge.addAlbumToPlaylist(plId, targetArtist, targetAlbum)
            } else if (targetTrackPath.length > 0) {
                bridge.addTrackToPlaylist(plId, targetTrackPath)
            }
            close()
        }

        function createAndAdd() {
            var name = newPlPickerInput.text.trim()
            if (name.length === 0) return
            if (mode === "album") {
                bridge.createPlaylistAndAddAlbum(name, targetArtist, targetAlbum)
            } else if (targetTrackPath.length > 0) {
                bridge.createPlaylistAndAddTrack(name, targetTrackPath)
            }
            newPlPickerInput.text = ""
            close()
        }

        onOpened: {
            if (bridge.playlists.length === 0) {
                newPlPickerInput.forceActiveFocus()
            }
        }

        background: FrostedGlassBg {
            radius: 12
            active: playlistPickerPopup.visible
            tintOpacity: 0.62
        }

        contentItem: ColumnLayout {
            spacing: 8

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    text: playlistPickerPopup.mode === "album" ? "Add album to playlist" : "Add to playlist"
                    color: root.pal.textPrimary
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }

                Label {
                    visible: playlistPickerPopup.targetLabel.length > 0
                    text: playlistPickerPopup.targetLabel
                    color: root.pal.textMuted
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }

            ListView {
                id: plPickerList
                Layout.fillWidth: true
                Layout.preferredHeight: bridge.playlists.length > 0 ? Math.min(180, bridge.playlists.length * 32) : 0
                visible: bridge.playlists.length > 0
                clip: true
                spacing: 2
                model: bridge.playlists

                delegate: Rectangle {
                    width: plPickerList.width
                    height: 30
                    radius: 7
                    color: plPickRowMouse.containsMouse ? root.pal.accentSoft : "transparent"
                    Behavior on color { ColorAnimation { duration: 100 } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6

                        Label {
                            text: modelData.name
                            color: plPickRowMouse.containsMouse ? root.pal.accent : root.pal.textPrimary
                            font.pixelSize: 12
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Label {
                            text: modelData.trackCount
                            color: root.pal.textDim
                            font.pixelSize: 10
                        }
                    }

                    MouseArea {
                        id: plPickRowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: playlistPickerPopup.addToExisting(modelData.id)
                    }
                }
            }

            Label {
                visible: bridge.playlists.length === 0
                text: "No playlists yet — create one below"
                color: root.pal.textSecondary
                font.pixelSize: 11
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 2
                Layout.bottomMargin: 2
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: "#22FFFFFF"
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                TextField {
                    id: newPlPickerInput
                    Layout.fillWidth: true
                    placeholderText: "New playlist..."
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 11
                    onAccepted: playlistPickerPopup.createAndAdd()
                    background: Rectangle {
                        radius: 6
                        color: "#1CFFFFFF"
                        border.color: newPlPickerInput.activeFocus ? root.pal.accentBorder : "#24FFFFFF"
                        border.width: 1
                        implicitHeight: 28
                    }
                }

                Button {
                    text: "+"
                    onClicked: playlistPickerPopup.createAndAdd()
                    background: Rectangle {
                        radius: 6
                        color: parent.hovered ? root.pal.accent : root.pal.accentSoft
                        border.color: root.pal.accentBorder
                        border.width: 1
                        implicitWidth: 28
                        implicitHeight: 28
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                    contentItem: Text {
                        text: "+"
                        color: parent.hovered ? root.pal.accentText : root.pal.accent
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }

    Popup {
        id: eqPopup
        x: Math.max(16, root.width - width - 16)
        y: Math.max(16, root.height - height - 96)
        width: 476
        padding: 16
        modal: false
        focus: true
        transformOrigin: Item.BottomRight
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 170; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; from: 0.96; to: 1.0; duration: 170; easing.type: Easing.OutCubic }
            }
        }
        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 130; easing.type: Easing.InCubic }
                NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 130; easing.type: Easing.InCubic }
            }
        }

        background: FrostedGlassBg { radius: 14; active: eqPopup.visible; tintOpacity: 0.48 }

        contentItem: ColumnLayout {
            spacing: 14

            // Header: Title + Active Preset + Reset + Minimal Pill Switch
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    text: "Equalizer"
                    color: root.pal.textPrimary
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Label {
                    text: bridge.eqSupported ? bridge.eqPreset : "Install libmpv2 to enable"
                    color: (bridge.eqSupported && bridge.eqEnabled) ? root.pal.accent : root.pal.textDim
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    Layout.fillWidth: true
                    Behavior on color { ColorAnimation { duration: 140 } }
                }

                // Clean text-only Reset button
                Item {
                    visible: bridge.eqSupported
                    implicitWidth: resetLbl.implicitWidth + 12
                    implicitHeight: 24

                    Label {
                        id: resetLbl
                        anchors.centerIn: parent
                        text: "Reset"
                        color: resetMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted
                        font.pixelSize: 11
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    MouseArea {
                        id: resetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bridge.resetEq()
                    }
                }

                // Minimalist Glass Pill Toggle (On / Off)
                Item {
                    id: eqSwitch
                    implicitWidth: 38
                    implicitHeight: 20
                    opacity: bridge.eqSupported ? 1.0 : 0.35

                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        color: bridge.eqEnabled ? root.pal.accentSoft : "#1AFFFFFF"
                        border.color: bridge.eqEnabled ? root.pal.accentBorder : "#24FFFFFF"
                        border.width: 1
                        Behavior on color { ColorAnimation { duration: 150 } }
                        Behavior on border.color { ColorAnimation { duration: 150 } }

                        Rectangle {
                            width: 14
                            height: 14
                            radius: 7
                            anchors.verticalCenter: parent.verticalCenter
                            x: bridge.eqEnabled ? parent.width - width - 3 : 3
                            color: bridge.eqEnabled ? root.pal.accent : root.pal.textSecondary
                            Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: bridge.eqSupported
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bridge.setEqEnabled(!bridge.eqEnabled)
                    }
                }
            }

            // Single-row minimalist underline Presets (matching Artist | Album | Year | Recent)
            RowLayout {
                Layout.fillWidth: true
                spacing: 0

                Repeater {
                    model: bridge.eqPresets
                    delegate: Item {
                        readonly property bool active: bridge.eqPreset === modelData
                        Layout.fillWidth: true
                        height: 26

                        Label {
                            id: pLbl
                            anchors.centerIn: parent
                            text: modelData
                            color: active
                                ? root.pal.textPrimary
                                : (pMouse.containsMouse ? root.pal.textSecondary : root.pal.textMuted)
                            font.pixelSize: 11
                            font.weight: active ? Font.DemiBold : Font.Normal
                            Behavior on color { ColorAnimation { duration: 120 } }
                        }

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            width: active ? pLbl.implicitWidth : 0
                            height: 2
                            radius: 1
                            color: root.pal.accent
                            opacity: bridge.eqEnabled ? 1.0 : 0.45
                            Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        }

                        MouseArea {
                            id: pMouse
                            anchors.fill: parent
                            enabled: bridge.eqSupported
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: bridge.applyEqPreset(modelData)
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: "#14FFFFFF"
            }

            // Studio 10-Band Interactive Graph + Centered Sliders
            Item {
                id: eqGraphWrap
                Layout.fillWidth: true
                Layout.preferredHeight: 176
                opacity: (bridge.eqSupported && bridge.eqEnabled) ? 1.0 : 0.42
                Behavior on opacity { NumberAnimation { duration: 160 } }

                readonly property real topPad: 22
                readonly property real bottomPad: 24
                readonly property real trackHeight: height - topPad - bottomPad
                readonly property real scaleColW: 26

                // Subtle dB reference scale on the left (+12 / 0 / -12)
                Label {
                    x: 0; y: eqGraphWrap.topPad - 6
                    width: eqGraphWrap.scaleColW - 4
                    horizontalAlignment: Text.AlignRight
                    text: "+12"
                    color: root.pal.textDim
                    font.pixelSize: 9
                }
                Label {
                    x: 0; y: eqGraphWrap.topPad + eqGraphWrap.trackHeight / 2 - 6
                    width: eqGraphWrap.scaleColW - 4
                    horizontalAlignment: Text.AlignRight
                    text: "0"
                    color: root.pal.textMuted
                    font.pixelSize: 9
                }
                Label {
                    x: 0; y: eqGraphWrap.topPad + eqGraphWrap.trackHeight - 6
                    width: eqGraphWrap.scaleColW - 4
                    horizontalAlignment: Text.AlignRight
                    text: "-12"
                    color: root.pal.textDim
                    font.pixelSize: 9
                }

                // Plot area containing reference lines, live Bézier curve, and 10 evenly spaced bands
                Item {
                    id: eqPlotArea
                    anchors.left: parent.left
                    anchors.leftMargin: eqGraphWrap.scaleColW + 4
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom

                    // Subtle horizontal reference grid lines
                    Rectangle {
                        x: 0; width: parent.width; height: 1
                        y: eqGraphWrap.topPad
                        color: "#0DFFFFFF"
                    }
                    Rectangle {
                        x: 0; width: parent.width; height: 1
                        y: eqGraphWrap.topPad + eqGraphWrap.trackHeight / 2
                        color: "#22FFFFFF"
                    }
                    Rectangle {
                        x: 0; width: parent.width; height: 1
                        y: eqGraphWrap.topPad + eqGraphWrap.trackHeight
                        color: "#0DFFFFFF"
                    }

                    // Live Smooth Frequency Response Curve
                    Canvas {
                        id: eqCurveCanvas
                        x: 0
                        y: eqGraphWrap.topPad
                        width: parent.width
                        height: eqGraphWrap.trackHeight

                        property var gainsSnapshot: bridge.eqGains
                        property color accentCol: root.pal.accent
                        property bool eqOn: bridge.eqEnabled

                        onGainsSnapshotChanged: requestPaint()
                        onAccentColChanged: requestPaint()
                        onEqOnChanged: requestPaint()
                        onWidthChanged: requestPaint()

                        onPaint: {
                            var ctx = getContext("2d")
                            ctx.clearRect(0, 0, width, height)
                            var gains = bridge.eqGains
                            if (!gains || gains.length < 2 || width <= 0 || height <= 0) return

                            var n = gains.length
                            var colW = width / n
                            var pts = []
                            for (var i = 0; i < n; i++) {
                                var g = Math.max(-12, Math.min(12, Number(gains[i] || 0)))
                                var px = (i + 0.5) * colW
                                var py = ((12 - g) / 24.0) * height
                                pts.push({ x: px, y: py })
                            }

                            var zeroY = height / 2.0
                            var c = Qt.color(root.pal.accent)

                            // Helper to trace smooth Catmull-Rom -> Cubic Bézier curve
                            function traceCurve() {
                                ctx.moveTo(pts[0].x, pts[0].y)
                                for (var j = 0; j < pts.length - 1; j++) {
                                    var p0 = pts[Math.max(0, j - 1)]
                                    var p1 = pts[j]
                                    var p2 = pts[j + 1]
                                    var p3 = pts[Math.min(pts.length - 1, j + 2)]
                                    var cp1x = p1.x + (p2.x - p0.x) / 6.0
                                    var cp1y = Math.max(2, Math.min(height - 2, p1.y + (p2.y - p0.y) / 6.0))
                                    var cp2x = p2.x - (p3.x - p1.x) / 6.0
                                    var cp2y = Math.max(2, Math.min(height - 2, p2.y - (p3.y - p1.y) / 6.0))
                                    ctx.bezierCurveTo(cp1x, cp1y, cp2x, cp2y, p2.x, p2.y)
                                }
                            }

                            // Soft gradient fill between curve and 0 dB axis
                            ctx.beginPath()
                            traceCurve()
                            ctx.lineTo(pts[pts.length - 1].x, zeroY)
                            ctx.lineTo(pts[0].x, zeroY)
                            ctx.closePath()

                            var grad = ctx.createLinearGradient(0, 0, 0, height)
                            grad.addColorStop(0.0, Qt.rgba(c.r, c.g, c.b, 0.28))
                            grad.addColorStop(0.5, Qt.rgba(c.r, c.g, c.b, 0.05))
                            grad.addColorStop(1.0, Qt.rgba(c.r, c.g, c.b, 0.22))
                            ctx.fillStyle = grad
                            ctx.fill()

                            // Crisp glowing accent stroke
                            ctx.beginPath()
                            traceCurve()
                            ctx.lineWidth = 2.0
                            ctx.lineCap = "round"
                            ctx.lineJoin = "round"
                            ctx.strokeStyle = Qt.rgba(c.r, c.g, c.b, 0.92)
                            ctx.stroke()
                        }
                    }

                    // 10 Perfectly Evenly Spaced Band Columns
                    Row {
                        anchors.fill: parent
                        spacing: 0

                        Repeater {
                            model: bridge.eqBandLabels
                            delegate: Item {
                                id: bandCol
                                width: eqPlotArea.width / 10
                                height: eqPlotArea.height

                                readonly property real bandVal: bridge.eqGains[index] !== undefined ? bridge.eqGains[index] : 0.0

                                // dB readout (top)
                                Label {
                                    anchors.top: parent.top
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: (bandVal > 0 ? "+" : "") + bandVal.toFixed(0)
                                    color: (bandSlider.hovered || bandSlider.pressed)
                                        ? root.pal.textPrimary
                                        : (Math.abs(bandVal) > 0.05 ? root.pal.accent : root.pal.textDim)
                                    font.pixelSize: 10
                                    font.weight: (bandSlider.hovered || bandSlider.pressed) ? Font.DemiBold : Font.Normal
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                }

                                // Minimalist vertical slider aligned with the curve canvas
                                Slider {
                                    id: bandSlider
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    y: eqGraphWrap.topPad
                                    width: 24
                                    height: eqGraphWrap.trackHeight
                                    padding: 0
                                    orientation: Qt.Vertical
                                    enabled: bridge.eqSupported
                                    from: -12
                                    to: 12
                                    stepSize: 0.5
                                    value: bandVal
                                    onMoved: {
                                        bridge.setEqBand(index, value)
                                        eqCurveCanvas.requestPaint()
                                    }

                                    background: Rectangle {
                                        x: bandSlider.width / 2 - width / 2
                                        y: 0
                                        width: 2
                                        height: bandSlider.height
                                        radius: 1
                                        color: "#18FFFFFF"

                                        // Subtle accent fill from 0 dB center to handle
                                        Rectangle {
                                            readonly property real centerY: parent.height / 2
                                            readonly property real thumbY: bandSlider.visualPosition * parent.height
                                            width: parent.width
                                            y: Math.min(centerY, thumbY)
                                            height: Math.abs(thumbY - centerY)
                                            radius: 1
                                            color: root.pal.accent
                                            opacity: 0.75
                                        }
                                    }

                                    handle: Rectangle {
                                        x: bandSlider.width / 2 - width / 2
                                        y: bandSlider.visualPosition * (bandSlider.height - height)
                                        width: (bandSlider.hovered || bandSlider.pressed) ? 13 : 10
                                        height: width
                                        radius: width / 2
                                        color: bandSlider.pressed ? root.pal.accent : "#E6121620"
                                        border.color: (bandSlider.hovered || bandSlider.pressed || Math.abs(bandVal) > 0.05)
                                            ? root.pal.accent
                                            : root.pal.textSecondary
                                        border.width: 2
                                        Behavior on width { NumberAnimation { duration: 100 } }
                                        Behavior on color { ColorAnimation { duration: 100 } }
                                    }
                                }

                                // Frequency label (bottom)
                                Label {
                                    anchors.bottom: parent.bottom
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: modelData
                                    color: (bandSlider.hovered || bandSlider.pressed) ? root.pal.textPrimary : root.pal.textMuted
                                    font.pixelSize: 10
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: "#14FFFFFF"
            }

            // Bottom Studio Bar: Preamp + Save Custom Preset + ReplayGain + Gapless
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                visible: bridge.eqSupported

                Label {
                    text: "Preamp"
                    color: root.pal.textMuted
                    font.pixelSize: 10
                }

                Slider {
                    id: preampSlider
                    Layout.preferredWidth: 88
                    from: -12
                    to: 12
                    stepSize: 0.5
                    value: bridge.eqPreamp
                    onMoved: bridge.setEqPreamp(value)

                    background: Rectangle {
                        x: preampSlider.leftPadding
                        y: preampSlider.topPadding + preampSlider.availableHeight / 2 - height / 2
                        width: preampSlider.availableWidth
                        height: 3
                        radius: 1.5
                        color: "#22FFFFFF"

                        Rectangle {
                            readonly property real centerX: parent.width / 2
                            readonly property real thumbX: preampSlider.visualPosition * parent.width
                            x: Math.min(centerX, thumbX)
                            width: Math.abs(thumbX - centerX)
                            height: parent.height
                            radius: 1.5
                            color: root.pal.accent
                        }
                    }

                    handle: Rectangle {
                        x: preampSlider.leftPadding + preampSlider.visualPosition * (preampSlider.availableWidth - width)
                        y: preampSlider.topPadding + preampSlider.availableHeight / 2 - height / 2
                        width: 10
                        height: 10
                        radius: 5
                        color: preampSlider.pressed ? root.pal.accent : root.pal.textPrimary
                    }
                }

                Label {
                    text: (bridge.eqPreamp > 0 ? "+" : "") + bridge.eqPreamp.toFixed(1) + " dB"
                    color: Math.abs(bridge.eqPreamp) > 0.05 ? root.pal.accent : root.pal.textDim
                    font.pixelSize: 10
                    Layout.preferredWidth: 40
                }

                Item { Layout.fillWidth: true }

                // ReplayGain cycle button (Off / Track / Album)
                Item {
                    implicitWidth: rgLbl.implicitWidth + 10
                    implicitHeight: 22

                    Label {
                        id: rgLbl
                        anchors.centerIn: parent
                        text: "RG: " + (bridge.replaygainMode === "off" ? "Off" : (bridge.replaygainMode === "track" ? "Track" : "Album"))
                        color: bridge.replaygainMode !== "off"
                            ? root.pal.accent
                            : (rgMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                        font.pixelSize: 10
                        font.weight: bridge.replaygainMode !== "off" ? Font.DemiBold : Font.Normal
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    MouseArea {
                        id: rgMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            var order = ["off", "track", "album"]
                            var next = order[(order.indexOf(bridge.replaygainMode) + 1) % order.length]
                            bridge.setReplaygainMode(next)
                        }
                    }
                }

                // Gapless toggle
                Item {
                    implicitWidth: glLbl.implicitWidth + 10
                    implicitHeight: 22

                    Label {
                        id: glLbl
                        anchors.centerIn: parent
                        text: "Gapless"
                        color: bridge.gaplessEnabled
                            ? root.pal.accent
                            : (glMouse.containsMouse ? root.pal.textPrimary : root.pal.textDim)
                        font.pixelSize: 10
                        font.weight: bridge.gaplessEnabled ? Font.DemiBold : Font.Normal
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    MouseArea {
                        id: glMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bridge.setGaplessEnabled(!bridge.gaplessEnabled)
                    }
                }

                // Save custom preset inline toggle
                Item {
                    implicitWidth: savePLbl.implicitWidth + 8
                    implicitHeight: 22

                    Label {
                        id: savePLbl
                        anchors.centerIn: parent
                        text: savePresetRow.visible ? "Cancel" : "+ Save"
                        color: savePMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted
                        font.pixelSize: 10
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    MouseArea {
                        id: savePMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            savePresetRow.visible = !savePresetRow.visible
                            if (savePresetRow.visible) customPresetInput.forceActiveFocus()
                        }
                    }
                }
            }

            // Inline Custom Preset Saver
            RowLayout {
                id: savePresetRow
                Layout.fillWidth: true
                spacing: 8
                visible: false

                TextField {
                    id: customPresetInput
                    Layout.fillWidth: true
                    placeholderText: "Preset name (e.g. Headphones, Speakers)..."
                    color: root.pal.textPrimary
                    placeholderTextColor: root.pal.textDim
                    font.pixelSize: 11
                    onAccepted: {
                        if (text.trim().length > 0) {
                            bridge.saveCustomEqPreset(text)
                            text = ""
                            savePresetRow.visible = false
                        }
                    }
                    background: Rectangle {
                        radius: 6
                        color: "#22FFFFFF"
                        border.color: customPresetInput.activeFocus ? root.pal.accentBorder : "#18FFFFFF"
                        border.width: 1
                        implicitHeight: 26
                    }
            }

                Button {
                    text: "Save"
                    onClicked: {
                        if (customPresetInput.text.trim().length > 0) {
                            bridge.saveCustomEqPreset(customPresetInput.text)
                            customPresetInput.text = ""
                            savePresetRow.visible = false
                        }
                    }
                    background: Rectangle {
                        radius: 6
                        color: root.pal.accentSoft
                        border.color: root.pal.accentBorder
                        border.width: 1
                        implicitHeight: 26
                    }
                    contentItem: Text {
                        text: parent.text
                        color: root.pal.accent
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        leftPadding: 10
                        rightPadding: 10
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }

    property real lastVolume: 0.85

    // Keyboard & Media Controls
    Shortcut {
        sequence: "Space"
        context: Qt.ApplicationShortcut
        enabled: !urlInput.activeFocus && !searchInput.activeFocus
        onActivated: bridge.togglePlayPause()
    }
    Shortcut {
        sequence: "Media Toggle Play Pause"
        context: Qt.ApplicationShortcut
        onActivated: bridge.togglePlayPause()
    }
    Shortcut {
        sequence: "Media Play"
        context: Qt.ApplicationShortcut
        onActivated: bridge.togglePlayPause()
    }
    Shortcut {
        sequence: "Media Pause"
        context: Qt.ApplicationShortcut
        onActivated: bridge.togglePlayPause()
    }
    Shortcut {
        sequence: "Media Next"
        context: Qt.ApplicationShortcut
        onActivated: bridge.nextTrack()
    }
    Shortcut {
        sequence: "Media Previous"
        context: Qt.ApplicationShortcut
        onActivated: bridge.previousTrack()
    }
    Shortcut {
        sequence: "Ctrl+Right"
        context: Qt.ApplicationShortcut
        enabled: !urlInput.activeFocus && !searchInput.activeFocus
        onActivated: bridge.nextTrack()
    }
    Shortcut {
        sequence: "Ctrl+Left"
        context: Qt.ApplicationShortcut
        enabled: !urlInput.activeFocus && !searchInput.activeFocus
        onActivated: bridge.previousTrack()
    }
    Shortcut {
        sequence: "F"
        context: Qt.ApplicationShortcut
        enabled: !urlInput.activeFocus && !searchInput.activeFocus && bridge.currentTrackPath !== ""
        onActivated: root.nowPlayingOpen = !root.nowPlayingOpen
    }
    Shortcut {
        sequence: "Escape"
        context: Qt.ApplicationShortcut
        enabled: root.nowPlayingOpen || searchInput.activeFocus || urlInput.activeFocus
        onActivated: {
            if (root.nowPlayingOpen) {
                root.nowPlayingOpen = false
            } else {
                searchInput.focus = false
                urlInput.focus = false
            }
        }
    }
    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.ApplicationShortcut
        onActivated: {
            root.nowPlayingOpen = false
            searchInput.forceActiveFocus()
            searchInput.selectAll()
        }
    }
    Shortcut {
        sequence: "/"
        context: Qt.ApplicationShortcut
        enabled: !urlInput.activeFocus && !searchInput.activeFocus
        onActivated: {
            root.nowPlayingOpen = false
            searchInput.forceActiveFocus()
            searchInput.selectAll()
        }
    }

    Item {
        id: appContentRoot
        anchors.fill: parent

    // Seamless 6-color organic mesh gradient (low-res blur upscaled smoothly = zero hard edges)
    Item {
        id: ambientBackdrop
        anchors.fill: parent
        z: -1
        clip: true

        Rectangle {
            anchors.fill: parent
            color: root.pal.windowBg
            Behavior on color { ColorAnimation { duration: 700 } }
        }

        Item {
            id: lavaLowRes
            width: 180
            height: 112
            visible: false

            Rectangle {
                anchors.fill: parent
                color: root.pal.windowBg
                Behavior on color { ColorAnimation { duration: 700 } }
            }

            Rectangle {
                id: blob1
                width: 140; height: 140; radius: 70
                color: root.pal.blob1 || root.pal.accent
                opacity: 0.78
                x: -35; y: -30
                Behavior on color { ColorAnimation { duration: 900 } }
                SequentialAnimation on x {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: 75; duration: 15000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: -35; duration: 17000; easing.type: Easing.InOutSine }
                }
                SequentialAnimation on y {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: 25; duration: 18000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: -30; duration: 16000; easing.type: Easing.InOutSine }
                }
            }

            Rectangle {
                id: blob2
                width: 150; height: 150; radius: 75
                color: root.pal.blob2 || root.pal.surface
                opacity: 0.72
                x: 65; y: 10
                Behavior on color { ColorAnimation { duration: 900 } }
                SequentialAnimation on x {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: -10; duration: 19000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 70; duration: 16000; easing.type: Easing.InOutSine }
                }
                SequentialAnimation on y {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: -30; duration: 16000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 25; duration: 20000; easing.type: Easing.InOutSine }
                }
            }

            Rectangle {
                id: blob3
                width: 130; height: 130; radius: 65
                color: root.pal.blob3 || root.pal.accentSoft
                opacity: 0.65
                x: 70; y: -35
                Behavior on color { ColorAnimation { duration: 900 } }
                SequentialAnimation on x {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: -20; duration: 21000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 80; duration: 18000; easing.type: Easing.InOutSine }
                }
            }

            Rectangle {
                id: blob4
                width: 135; height: 135; radius: 67
                color: root.pal.blob4 || root.pal.windowBg
                opacity: 0.68
                x: -25; y: 35
                Behavior on color { ColorAnimation { duration: 900 } }
                SequentialAnimation on x {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: 65; duration: 20000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: -25; duration: 17000; easing.type: Easing.InOutSine }
                }
                SequentialAnimation on y {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: -10; duration: 16000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 40; duration: 21000; easing.type: Easing.InOutSine }
                }
            }

            Rectangle {
                id: blob5
                width: 115; height: 115; radius: 57
                color: root.pal.blob5 || root.pal.accent
                opacity: 0.55
                x: 30; y: 15
                Behavior on color { ColorAnimation { duration: 900 } }
                SequentialAnimation on x {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: 95; duration: 14000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 5; duration: 16000; easing.type: Easing.InOutSine }
                }
                SequentialAnimation on y {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: 45; duration: 17000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: -15; duration: 15000; easing.type: Easing.InOutSine }
                }
            }

            Rectangle {
                id: blob6
                width: 125; height: 125; radius: 62
                color: root.pal.blob6 || root.pal.surface
                opacity: 0.58
                x: 10; y: 45
                Behavior on color { ColorAnimation { duration: 900 } }
                SequentialAnimation on x {
                    loops: Animation.Infinite; running: true
                    NumberAnimation { to: 80; duration: 22000; easing.type: Easing.InOutSine }
                    NumberAnimation { to: -15; duration: 19000; easing.type: Easing.InOutSine }
                }
            }
        }

        // Blur at low-res then upscale smoothly across the full window
        MultiEffect {
            anchors.fill: parent
            source: lavaLowRes
            blurEnabled: true
            blur: 1.0
            blurMax: 64
            opacity: 0.90
        }

        // Balanced dark veil so lyrics & accent colors stay crisp and readable
        Rectangle {
            anchors.fill: parent
            color: "#720A0D14"
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        // Top Bar: Brand + URL Downloader + Search
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Label {
                text: "MusicShelf"
                color: root.pal.textPrimary
                font.pixelSize: 19
                font.weight: Font.DemiBold
            }

            Item {
                Layout.fillWidth: true
                visible: !bridge.isOnline
            }

            Rectangle {
                Layout.fillWidth: true
                height: 36
                radius: 8
                visible: bridge.isOnline
                color: "#330D1017"
                border.color: root.pal.accentBorder
                border.width: urlInput.activeFocus ? 1 : 0

                Behavior on border.color { ColorAnimation { duration: 120 } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 6
                    spacing: 8

                    TextInput {
                        id: urlInput
                        Layout.fillWidth: true
                        color: root.pal.textPrimary
                        font.pixelSize: 13
                        verticalAlignment: TextInput.AlignVCenter
                        clip: true
                        selectByMouse: true
                        onAccepted: {
                            bridge.downloadUrl(text)
                            text = ""
                        }

                        Text {
                            text: "Paste Spotify, YouTube Music, Bandcamp or SoundCloud URL..."
                            color: root.pal.textDim
                            visible: !urlInput.text && !urlInput.activeFocus
                            anchors.verticalCenter: parent.verticalCenter
                            font.pixelSize: 12
                        }
                    }

                    Button {
                        id: downloadBtn
                        text: bridge.isDownloading ? "Downloading..." : "Download"
                        enabled: !bridge.isDownloading && urlInput.text.trim().length > 0
                        onClicked: {
                            bridge.downloadUrl(urlInput.text)
                            urlInput.text = ""
                        }
                        background: Rectangle {
                        radius: 6
                        color: downloadBtn.hovered ? root.pal.controlHover : "transparent"
                        border.width: 0
                        implicitHeight: 28
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                        contentItem: Text {
                            text: parent.text
                            color: parent.enabled
                                ? (downloadBtn.hovered ? root.pal.accentText : root.pal.textPrimary)
                                : root.pal.textDim
                            font.weight: Font.DemiBold
                            font.pixelSize: 12
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 230
                height: 36
                radius: 8
                color: "#330D1017"
                border.color: root.pal.accentBorder
                border.width: searchInput.activeFocus ? 1 : 0

                Behavior on border.color { ColorAnimation { duration: 120 } }

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    color: root.pal.textPrimary
                    font.pixelSize: 13
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    selectByMouse: true
                    onTextChanged: bridge.setSearchQuery(text)

                    Text {
                        text: "Search library..."
                        color: root.pal.textDim
                        visible: !searchInput.text && !searchInput.activeFocus
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: 12
                    }
                Keys.onDownPressed: function(event) {
                    if (searchResultsPopup.visible && bridge.searchResults.length > 0) {
                        searchResultsPopup.selectedIndex = (searchResultsPopup.selectedIndex + 1) % bridge.searchResults.length
                        srList.positionViewAtIndex(searchResultsPopup.selectedIndex, ListView.Contain)
                        event.accepted = true
                    }
                }

                Keys.onUpPressed: function(event) {
                    if (searchResultsPopup.visible && bridge.searchResults.length > 0) {
                        searchResultsPopup.selectedIndex = (searchResultsPopup.selectedIndex - 1 + bridge.searchResults.length) % bridge.searchResults.length
                        srList.positionViewAtIndex(searchResultsPopup.selectedIndex, ListView.Contain)
                        event.accepted = true
                    }
                }

                onAccepted: {
                    if (bridge.searchResults.length > 0) {
                        var idx = Math.max(0, Math.min(searchResultsPopup.selectedIndex, bridge.searchResults.length - 1))
                        bridge.playTrackByPath(bridge.searchResults[idx].path)
                        searchResultsPopup.close()
                        searchInput.focus = false
                    }
                }

                Popup {
                    id: searchResultsPopup
                    property int selectedIndex: 0
                    width: Math.min(root.width - 24, Math.max(searchInput.width + 80, 360))
                    x: searchInput.width - width + 6
                    y: searchInput.height + 10
                    padding: 8
                    modal: false
                    focus: false
                    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                    visible: searchInput.activeFocus && searchInput.text.trim().length >= 2 && bridge.searchResults.length > 0

                    onVisibleChanged: {
                        if (visible) selectedIndex = 0
                    }

                    Connections {
                        target: bridge
                        function onTracksChanged() {
                            searchResultsPopup.selectedIndex = 0
                        }
                    }

                    background: FrostedGlassBg {
                        radius: 12
                        active: searchResultsPopup.visible
                        tintOpacity: 0.50
                    }

                    contentItem: ColumnLayout {
                        spacing: 4

                        Label {
                            text: "Tracks (" + bridge.searchResults.length + ") — ↑↓ navigate, Enter to play"
                            color: root.pal.textMuted
                            font.pixelSize: 10
                            Layout.leftMargin: 6
                            Layout.bottomMargin: 2
                        }

                        ListView {
                            id: srList
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.min(280, bridge.searchResults.length * 46)
                            clip: true
                            spacing: 2
                            model: bridge.searchResults

                            delegate: Rectangle {
                                readonly property bool isHighlighted: index === searchResultsPopup.selectedIndex || srMouse.containsMouse
                                width: srList.width
                                height: 44
                                radius: 7
                                color: isHighlighted ? root.pal.accentSoft : "transparent"
                                border.color: index === searchResultsPopup.selectedIndex ? root.pal.accentBorder : "transparent"
                                border.width: 1
                                Behavior on color { ColorAnimation { duration: 100 } }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 8

                                    RoundedCover {
                                        Layout.preferredWidth: 32
                                        Layout.preferredHeight: 32
                                        source: modelData.coverUrl || ""
                                        radius: 5
                                        iconSize: 13
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Label {
                                            text: modelData.title
                                            color: isHighlighted ? root.pal.accent : root.pal.textPrimary
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                        Label {
                                            text: modelData.artist + " • " + modelData.album
                                            color: root.pal.textMuted
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }

                                    Label {
                                        text: modelData.duration > 0 ? root.formatTime(modelData.duration * 1000) : "--:--"
                                        color: root.pal.textDim
                                        font.pixelSize: 10
                                    }

                                    // Quick enqueue button
                                    Item {
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 24
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰐑"
                                            color: srQMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                            font.pixelSize: 13
                                        }
                                        MouseArea {
                                            id: srQMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: bridge.enqueueTrackByPath(modelData.path)
                                        }
                                    }
                                }

                                MouseArea {
                                    id: srMouse
                                    anchors.fill: parent
                                    anchors.rightMargin: 28
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: searchResultsPopup.selectedIndex = index
                                    onClicked: {
                                        bridge.playTrackByPath(modelData.path)
                                        searchInput.focus = false
                                    }
                                }
                            }
                        }
                    }
                }
            }
            }

            Button {
                id: refreshBtn
                text: "󰑓"
                onClicked: bridge.smartRefresh()
                background: Rectangle {
                    radius: 8
                    color: refreshBtn.hovered ? root.pal.controlHover : "transparent"
                    border.width: 0
                    implicitWidth: 34
                    implicitHeight: 34
                    Behavior on color { ColorAnimation { duration: 120 } }
                }
                contentItem: Text {
                    text: parent.text
                    font.pixelSize: 15
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                
                    color: bridge.isRefreshing ? root.pal.accent : (refreshBtn.hovered ? root.pal.textPrimary : root.pal.textSecondary)
                    RotationAnimation on rotation {
                        from: 0
                        to: 360
                        duration: 900
                        loops: Animation.Infinite
                        running: bridge.isRefreshing
                        alwaysRunToEnd: true
                    }
}
            }
        }

        // Download Status Strip
        Rectangle {
            property bool autoHidden: false
            property string trackedStatus: bridge.downloadStatus
            property bool trackedDownloading: bridge.isDownloading

            function _scheduleHideIfDone() {
                var st = (bridge.downloadStatus || "").toLowerCase()
                var isErr = st.indexOf("error") !== -1 || st.indexOf("failed") !== -1
                if (!bridge.isDownloading && st !== "" && !isErr) {
                    statusHideTimer.restart()
                } else {
                    statusHideTimer.stop()
                }
            }

            onTrackedStatusChanged: {
                autoHidden = false
                _scheduleHideIfDone()
            }

            onTrackedDownloadingChanged: {
                if (trackedDownloading) {
                    autoHidden = false
                    statusHideTimer.stop()
                } else {
                    _scheduleHideIfDone()
                }
            }

            Timer {
                id: statusHideTimer
                interval: 3500
                repeat: false
                onTriggered: parent.autoHidden = true
            }

            Layout.fillWidth: true
            height: 30
            radius: 8
            color: "#330D1017"
            border.width: 0
            visible: bridge.isDownloading || (bridge.downloadStatus !== "" && !autoHidden)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 12

                Label {
                color: root.pal.textPrimary
                    text: bridge.downloadStatus
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }

                ProgressBar {
                    from: 0
                    to: 1
                    value: bridge.downloadProgress
                    Layout.preferredWidth: 150
                    visible: bridge.isDownloading
                    background: Rectangle {
                        implicitHeight: 6
                        radius: 3
                    }
                    contentItem: Item {
                        implicitHeight: 6
                        Rectangle {
                            width: parent.width * parent.parent.visualPosition
                            height: parent.height
                            radius: 3
                        }
                    }
                }
            }
        }

        // Immersive Now Playing View (toggle via bottom cover click or 'F')
        Rectangle {
            id: nowPlayingStage
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.nowPlayingOpen
            radius: 0
            color: "transparent"
            border.width: 0
            clip: true

            Button {
                id: closeNpBtn
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 14
                z: 2
                text: "✕"
                onClicked: root.nowPlayingOpen = false
                background: Rectangle {
                    radius: 8
                    color: closeNpBtn.hovered ? root.pal.controlHover : "transparent"
                    border.color: closeNpBtn.hovered ? root.pal.rimLight : "transparent"
                    border.width: 1
                    implicitWidth: 32
                    implicitHeight: 32
                    Behavior on color { ColorAnimation { duration: 120 } }
                }
                contentItem: Text {
                    text: parent.text
                    color: closeNpBtn.hovered ? root.pal.textPrimary : root.pal.textMuted
                    font.pixelSize: 13
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 32
                spacing: 40

                // Left: Large Cover + Metadata
                ColumnLayout {
                    Layout.preferredWidth: bridge.hasLyrics ? 340 : parent.width
                    Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                    spacing: 16

                    Item {
                        Layout.preferredWidth: 290
                        Layout.preferredHeight: 290
                        Layout.alignment: Qt.AlignHCenter

                        // Smooth Gaussian ambient glow following the exact rounded-square silhouette
                        Rectangle {
                            id: npGlowSrc
                            anchors.fill: parent
                            radius: 14
                            color: root.pal.accent
                            visible: false
                            Behavior on color { ColorAnimation { duration: 400 } }
                        }

                        MultiEffect {
                            anchors.fill: parent
                            source: npGlowSrc
                            autoPaddingEnabled: true
                            shadowEnabled: true
                            shadowColor: root.pal.accent
                            shadowBlur: 1.0
                            blurMax: 64
                            shadowOpacity: 0.55
                            shadowScale: 1.03
                            shadowHorizontalOffset: 0
                            shadowVerticalOffset: 0
                        }

                        RoundedCover {
                            anchors.fill: parent
                            source: bridge.currentCoverUrl
                            radius: 14
                            iconSize: 56
                            borderColor: root.pal.rimLight
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 360
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 4

                        Label {
                            text: bridge.currentTitle
                            color: root.pal.textPrimary
                            font.pixelSize: 22
                            font.weight: Font.DemiBold
                            wrapMode: Text.Wrap
                            horizontalAlignment: Text.AlignHCenter
                            Layout.fillWidth: true
                        }

                        Label {
                            text: bridge.currentArtist
                            color: root.pal.textSecondary
                            font.pixelSize: 14
                            wrapMode: Text.Wrap
                            horizontalAlignment: Text.AlignHCenter
                            Layout.fillWidth: true
                        }

                        Rectangle {
                            visible: bridge.currentAudioBadge !== ""
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 4
                            radius: 6
                            color: root.pal.controlBg
                            border.color: root.pal.hairline
                            border.width: 1
                            implicitWidth: npBadgeLbl.implicitWidth + 16
                            implicitHeight: 22

                            Label {
                                id: npBadgeLbl
                                anchors.centerIn: parent
                                text: bridge.currentAudioBadge
                                color: root.pal.textMuted
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }

                // Right: Large Interactive Synced Lyrics (when available)
                ListView {
                    id: npLyricsView
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: bridge.hasLyrics
                    clip: true
                    spacing: 14
                    model: bridge.lyricLines

                    Connections {
                        target: bridge
                        function onLyricsChanged() {
                            if (root.nowPlayingOpen && bridge.activeLyricIndex >= 0) {
                                npLyricsView.positionViewAtIndex(
                                    bridge.activeLyricIndex,
                                    ListView.Center
                                )
                            }
                        }
                    }

                    delegate: Item {
                        readonly property bool activeLine: index === bridge.activeLyricIndex
                        width: npLyricsView.width
                        height: npLyricText.implicitHeight

                        readonly property int distFromActive: bridge.activeLyricIndex >= 0 ? Math.abs(index - bridge.activeLyricIndex) : 0

                        Text {
                            id: npLyricText
                            width: parent.width
                            text: modelData
                            wrapMode: Text.Wrap
                            color: activeLine
                                ? root.pal.accent
                                : (npLyricMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                            font.pixelSize: activeLine ? 23 : 17
                            font.weight: activeLine ? Font.DemiBold : Font.Normal
                            opacity: (activeLine || npLyricMouse.containsMouse)
                                ? 1.0
                                : (distFromActive <= 1 ? 0.52 : 0.30)
                            layer.enabled: !activeLine && !npLyricMouse.containsMouse && distFromActive >= 2
                            layer.effect: MultiEffect {
                                blurEnabled: true
                                blur: 0.24
                                blurMax: 16
                            }
                            Behavior on color { ColorAnimation { duration: 180 } }
                            Behavior on opacity { NumberAnimation { duration: 180 } }
                        }

                        MouseArea {
                            id: npLyricMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: bridge.seekToLyric(index)
                        }
                    }
                }
            }
        }

        // Main Content: Library Explorer + Collapsible Synced Lyrics Panel
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: !root.nowPlayingOpen
            spacing: (root.lyricsOpen && bridge.hasLyrics) ? 14 : 0
            Behavior on spacing { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

            // Library Pane
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 10
                color: "#330D1017"
                border.width: 0

                Behavior on color { ColorAnimation { duration: 180 } }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    // Header / Breadcrumb / Folder Picker
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Button {
                            id: backBtn
                            visible: bridge.viewMode !== "albums"
                            text: "← Albums"
                            onClicked: bridge.showAllAlbums()
                            background: Rectangle {
                                radius: 7
                                color: backBtn.hovered ? root.pal.controlHover : "transparent"
                                border.width: 0
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: root.pal.textSecondary
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                leftPadding: 10
                                rightPadding: 10
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        Label {
                            text: bridge.viewMode === "albums"
                                ? "Albums (" + bridge.albums.length + ")"
                                : (bridge.viewMode === "artist"
                                    ? bridge.selectedArtist
                                    : (bridge.viewMode === "queue"
                                        ? "Up Next (" + bridge.queueTracks.length + ")"
                                        : (bridge.viewMode === "favorites"
                                            ? "Favorites (" + bridge.collectionTracks.length + ")"
                                            : (bridge.viewMode === "playlist"
                                                ? bridge.selectedPlaylistName + " (" + bridge.collectionTracks.length + ")"
                                                : (bridge.viewMode === "stats"
                                                    ? "Listening Stats"
                                                    : bridge.selectedAlbum)))))
                            color: root.pal.textPrimary
                            font.weight: Font.DemiBold
                            font.pixelSize: 15
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        // Minimalist Album Sort Selector
                        Row {
                            visible: bridge.viewMode === "albums" && bridge.totalTracks > 0
                            spacing: 4

                            Repeater {
                                model: [
                                    { key: "artist", label: "Artist" },
                                    { key: "album", label: "Album" },
                                    { key: "year", label: "Year" },
                                    { key: "recent", label: "Recent" }
                                ]

                                Item {
                                    readonly property bool active: bridge.albumSortMode === modelData.key
                                    height: 26
                                    width: sortLbl.implicitWidth + 14

                                    Label {
                                        id: sortLbl
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: active
                                            ? root.pal.textPrimary
                                            : (sortMouse.containsMouse ? root.pal.textSecondary : root.pal.textMuted)
                                        font.pixelSize: 12
                                        font.weight: active ? Font.DemiBold : Font.Normal
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                    }

                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.bottom: parent.bottom
                                        width: active ? sortLbl.implicitWidth : 0
                                        height: 2
                                        radius: 1
                                        color: root.pal.accent
                                        Behavior on width { NumberAnimation { duration: 140 } }
                                    }

                                    MouseArea {
                                        id: sortMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: bridge.setAlbumSortMode(modelData.key)
                                    }
                                }
                            }
                        }

                        // Favorites quick button
                        Button {
                            id: favNavBtn
                            visible: bridge.viewMode === "albums" && bridge.totalTracks > 0
                            text: "♥ " + bridge.favoritesCount
                            onClicked: bridge.openFavoritesView()
                            background: Rectangle {
                                radius: 7
                                color: favNavBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: favNavBtn.hovered ? root.pal.accent : root.pal.textSecondary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        // Local Playlists dropdown button
                        Button {
                            id: playlistsNavBtn
                            visible: bridge.viewMode === "albums" && bridge.totalTracks > 0
                            text: "Playlists (" + bridge.playlists.length + ")"
                            onClicked: playlistsMenuPopup.opened ? playlistsMenuPopup.close() : playlistsMenuPopup.open()
                            background: Rectangle {
                                radius: 7
                                color: playlistsNavBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: playlistsNavBtn.hovered ? root.pal.textPrimary : root.pal.textSecondary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: Text.AlignVCenter
                            }

                            Popup {
                                id: playlistsMenuPopup
                                y: playlistsNavBtn.height + 6
                                x: -width + playlistsNavBtn.width
                                width: 220
                                padding: 10
                                closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

                                background: FrostedGlassBg { radius: 12; active: playlistsMenuPopup.visible; tintOpacity: 0.58 }

                                contentItem: ColumnLayout {
                                    spacing: 6

                                    Repeater {
                                        model: bridge.playlists
                                        delegate: Rectangle {
                                            Layout.fillWidth: true
                                            height: 28
                                            radius: 6
                                            color: plRowMouse.containsMouse ? root.pal.accentSoft : "transparent"

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 8
                                                anchors.rightMargin: 8
                                                Label {
                                                    text: modelData.name
                                                    color: plRowMouse.containsMouse ? root.pal.accent : root.pal.textPrimary
                                                    font.pixelSize: 12
                                                    elide: Text.ElideRight
                                                    Layout.fillWidth: true
                                                }
                                                Label {
                                                    text: modelData.trackCount
                                                    color: root.pal.textDim
                                                    font.pixelSize: 10
                                                }
                                            }

                                            MouseArea {
                                                id: plRowMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    playlistsMenuPopup.close()
                                                    bridge.openPlaylistView(modelData.id)
                                                }
                                            }
                                        }
                                    }

                                    Label {
                                        visible: bridge.playlists.length === 0
                                        text: "No local playlists yet"
                                        color: root.pal.textDim
                                        font.pixelSize: 11
                                        Layout.alignment: Qt.AlignHCenter
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        height: 1
                                        color: root.pal.hairline
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        TextField {
                                            id: newPlInput
                                            Layout.fillWidth: true
                                            placeholderText: "New playlist..."
                                            color: root.pal.textPrimary
                                            placeholderTextColor: root.pal.textDim
                                            font.pixelSize: 11
                                            onAccepted: {
                                                if (text.trim().length > 0) {
                                                    bridge.createPlaylist(text)
                                                    text = ""
                                                }
                                            }
                                            background: Rectangle {
                                                radius: 6
                                                color: "#18FFFFFF"
                                                border.color: newPlInput.activeFocus ? root.pal.accentBorder : "#1CFFFFFF"
                                                border.width: 1
                                                implicitHeight: 26
                                            }
                                        }
                                        Button {
                                            text: "+"
                                            onClicked: {
                                                if (newPlInput.text.trim().length > 0) {
                                                    bridge.createPlaylist(newPlInput.text)
                                                    newPlInput.text = ""
                                                }
                                            }
                                            background: Rectangle {
                                                radius: 6
                                                color: root.pal.accentSoft
                                                border.color: root.pal.accentBorder
                                                border.width: 1
                                                implicitWidth: 26
                                                implicitHeight: 26
                                            }
                                            contentItem: Text {
                                                text: "+"
                                                color: root.pal.accent
                                                font.pixelSize: 13
                                                font.weight: Font.DemiBold
                                                horizontalAlignment: Text.AlignHCenter
                                                verticalAlignment: Text.AlignVCenter
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Listening Stats button
                        Button {
                            id: statsNavBtn
                            visible: bridge.viewMode === "albums" && bridge.totalTracks > 0
                            text: "Stats"
                            onClicked: bridge.openStatsView()
                            background: Rectangle {
                                radius: 7
                                color: statsNavBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: statsNavBtn.hovered ? root.pal.textPrimary : root.pal.textSecondary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        // Play All for Favorites / Playlist views
                        Button {
                            id: playCollectionBtn
                            visible: (bridge.viewMode === "favorites" || bridge.viewMode === "playlist") && bridge.collectionTracks.length > 0
                            text: "󰐊 Play all"
                            onClicked: bridge.playCollectionFromStart()
                            background: Rectangle {
                                radius: 7
                                color: playCollectionBtn.hovered ? root.pal.accent : root.pal.accentSoft
                                border.color: root.pal.accentBorder
                                border.width: 1
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: playCollectionBtn.hovered ? root.pal.accentText : root.pal.accent
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                leftPadding: 10
                                rightPadding: 10
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        // Delete current playlist
                        Button {
                            id: deletePlBtn
                            visible: bridge.viewMode === "playlist" && bridge.selectedPlaylistId > 0
                            text: "Delete"
                            onClicked: bridge.deletePlaylist(bridge.selectedPlaylistId)
                            background: Rectangle {
                                radius: 7
                                color: deletePlBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitHeight: 28
                            }
                            contentItem: Text {
                                text: parent.text
                                color: deletePlBtn.hovered ? "#F87171" : root.pal.textMuted
                                font.pixelSize: 11
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        // Clear upcoming queue
                        Button {
                            id: clearQueueBtn
                            visible: bridge.viewMode === "queue" && bridge.queueTracks.length > 1
                            text: "Clear upcoming"
                            onClicked: bridge.clearUpcomingQueue()
                            background: Rectangle {
                                radius: 7
                                color: clearQueueBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitHeight: 28
                            }
                            contentItem: Text {
                                text: parent.text
                                color: clearQueueBtn.hovered ? root.pal.accent : root.pal.textMuted
                                font.pixelSize: 11
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        Button {
                            id: shuffleAllBtn
                            visible: bridge.viewMode === "albums" && bridge.totalTracks > 0
                            text: "󰒟 Shuffle"
                            onClicked: bridge.shuffleLibrary()
                            background: Rectangle {
                                radius: 7
                                color: shuffleAllBtn.hovered ? root.pal.controlHover : "transparent"
                                border.width: 0
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: shuffleAllBtn.hovered ? root.pal.accentText : root.pal.textPrimary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                leftPadding: 10
                                rightPadding: 10
                                verticalAlignment: Text.AlignVCenter
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        Button {
                            id: settingsBtn
                            text: "󰒓"
                            onClicked: settingsModal.open()
                            background: Rectangle {
                                radius: 7
                                color: settingsBtn.hovered ? root.pal.controlHover : "transparent"
                                border.width: 0
                                implicitWidth: 28
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: settingsBtn.hovered ? root.pal.accent : root.pal.textSecondary
                                font.pixelSize: 14
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            ToolTip {
                                id: settingsToolTip
                                visible: settingsBtn.hovered
                                delay: 250
                                text: "Scrobbling & Settings"
                                background: Rectangle {
                                    radius: 6
                                    color: root.pal.windowBg
                                    border.color: root.pal.rimLight
                                    border.width: 1
                                }
                                contentItem: Text {
                                    text: settingsToolTip.text
                                    color: root.pal.textPrimary
                                    font.pixelSize: 11
                                }
                            }
                        }

                        Button {
                            id: folderButton
                            onClicked: libraryFolderDialog.open()
                            background: Rectangle {
                                radius: 7
                                color: folderButton.hovered ? root.pal.controlHover : "transparent"
                                border.width: 0
                                implicitHeight: 28
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: RowLayout {
                                spacing: 6

                                Label {
                                    text: "󰉋 " + bridge.libraryDirectory
                                    color: root.pal.textMuted
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                    Layout.maximumWidth: 240
                                    leftPadding: 8
                                }

                                Label {
                                    text: "Change"
                                    color: root.pal.accent
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    rightPadding: 8
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: root.pal.hairline
                    }

                    // Empty State
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 10
                        visible: bridge.totalTracks === 0

                        Item { Layout.fillHeight: true }

                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: "Your library is empty"
                            color: root.pal.textPrimary
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }

                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: "Choose a library folder or paste a URL above to get started."
                            color: root.pal.textMuted
                            font.pixelSize: 12
                        }

                        Button {
                            id: emptyFolderBtn
                            Layout.alignment: Qt.AlignHCenter
                            text: "Choose library folder"
                            onClicked: libraryFolderDialog.open()
                            background: Rectangle {
                                radius: 8
                                color: emptyFolderBtn.hovered ? root.pal.accent : root.pal.accentSoft
                                border.color: root.pal.accentBorder
                                border.width: 1
                                implicitHeight: 34
                                implicitWidth: 190
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: emptyFolderBtn.hovered ? root.pal.accentText : root.pal.textPrimary
                                font.weight: Font.DemiBold
                                font.pixelSize: 12
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // Mosaic Grid View ("albums" or "artist")
                    GridView {
                        id: albumGrid
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: bridge.totalTracks > 0 && (bridge.viewMode === "albums" || bridge.viewMode === "artist")
                        opacity: visible ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        clip: true
                        cellWidth: Math.max(168, Math.floor(width / Math.max(1, Math.floor(width / 188))))
                        cellHeight: cellWidth + 46
                        model: bridge.albums

                        delegate: Item {
                            readonly property int pad: 7
                            readonly property int artSize: albumGrid.cellWidth - pad * 2
                            readonly property bool isThisAlbumPlaying: bridge.isPlaying
                                && bridge.currentAlbum === modelData.album
                                && bridge.currentAlbumArtist === modelData.artist
                            width: albumGrid.cellWidth
                            height: albumGrid.cellHeight

                            Column {
                                x: pad
                                y: pad
                                width: artSize
                                spacing: 6

                                // Floating Rounded Cover + Hover Play/Pause Glass Pill + 3-dots inside
                                Item {
                                    id: coverContainer
                                    width: artSize
                                    height: artSize

                                    RoundedCover {
                                        anchors.fill: parent
                                        source: modelData.coverUrl
                                        radius: 10
                                        iconSize: 28
                                        borderColor: coverMouse.containsMouse ? root.pal.rimLight : root.pal.hairline
                                    }

                                    MouseArea {
                                        id: coverMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: bridge.playAlbumFromStart(modelData.album, modelData.artist)
                                    }

                                    // Circular Liquid Glass Play/Pause overlay on hover
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 44
                                        height: 44
                                        radius: 22
                                        color: "#B310131A"
                                        border.color: root.pal.rimLight
                                        border.width: 1
                                        opacity: (coverMouse.containsMouse || dotsMouse.containsMouse) ? 1.0 : 0.0
                                        scale: (coverMouse.containsMouse || dotsMouse.containsMouse) ? 1.0 : 0.88
                                        Behavior on opacity { NumberAnimation { duration: 120 } }
                                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: isThisAlbumPlaying ? "󰏤" : "󰐊"
                                            color: root.pal.textPrimary
                                            font.pixelSize: 18
                                        }
                                    }

                                    Text {
                                        id: dotsGlyph
                                        text: "⋮"
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.topMargin: 6
                                        anchors.rightMargin: 8
                                        color: dotsMouse.containsMouse ? root.pal.textPrimary : "#E4E4E7"
                                        font.pixelSize: 15
                                        font.bold: true
                                        opacity: (coverMouse.containsMouse || dotsMouse.containsMouse || albumMenu.opened) ? 1.0 : 0.78
                                        Behavior on opacity { NumberAnimation { duration: 120 } }

                                        MouseArea {
                                            id: dotsMouse
                                            anchors.fill: parent
                                            anchors.margins: -4
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: albumMenu.open()
                                        }

                                        Menu {
                                            id: albumMenu
                                            y: dotsGlyph.height + 6
                                            x: -width + dotsGlyph.width

                                            background: FrostedGlassBg {
                                    implicitWidth: 164
                                    radius: 10
                                    active: albumMenu.visible
                                    tintOpacity: 0.60
                                }

                                            MenuItem {
                                                text: "View album"
                                                onTriggered: bridge.openAlbumView(modelData.album, modelData.artist)
                                                background: Rectangle {
                                                    color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                                    radius: 6
                                                }
                                                contentItem: Text {
                                                    text: parent.text
                                                    color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                                    font.pixelSize: 12
                                                    leftPadding: 10
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }

                                            MenuItem {
                                                text: "View artist"
                                                onTriggered: bridge.openArtistView(modelData.artist)
                                                background: Rectangle {
                                                    color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                                    radius: 6
                                                }
                                                contentItem: Text {
                                                    text: parent.text
                                                    color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                                    font.pixelSize: 12
                                                    leftPadding: 10
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }

                                            MenuSeparator {
                                                padding: 4
                                                contentItem: Rectangle {
                                                    implicitHeight: 1
                                                    color: root.pal.hairline
                                                }
                                            }

                                            MenuItem {
                                                text: "Play next"
                                                onTriggered: bridge.playAlbumNext(modelData.album, modelData.artist)
                                                background: Rectangle {
                                                    color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                                    radius: 6
                                                }
                                                contentItem: Text {
                                                    text: parent.text
                                                    color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                                    font.pixelSize: 12
                                                    leftPadding: 10
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }

                                            MenuItem {
                                                text: "Add to queue"
                                                onTriggered: bridge.addAlbumToQueue(modelData.album, modelData.artist)
                                                background: Rectangle {
                                                    color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                                    radius: 6
                                                }
                                                contentItem: Text {
                                                    text: parent.text
                                                    color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                                    font.pixelSize: 12
                                                    leftPadding: 10
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }

                                MenuItem {
                                    id: addAlbPlItem
                                    text: "Add to playlist"
                                    onTriggered: playlistPickerPopup.openForAlbum(modelData.artist, modelData.album)
                                    background: Rectangle {
                                        color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                        radius: 6
                                    }
                                    contentItem: Text {
                                        text: addAlbPlItem.text
                                        color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                        font.pixelSize: 12
                                        leftPadding: 10
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }

                                MenuItem {
                                    id: editAlbMetaItem
                                    text: "Edit metadata & cover"
                                    onTriggered: metadataModal.openForAlbum(modelData.artist, modelData.album)
                                    background: Rectangle {
                                        color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                        radius: 6
                                    }
                                    contentItem: Text {
                                        text: editAlbMetaItem.text
                                        color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                        font.pixelSize: 12
                                        leftPadding: 10
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }

                                            MenuItem {
                                                text: "Open folder"
                                                onTriggered: bridge.openAlbumFolder(modelData.album, modelData.artist)
                                                background: Rectangle {
                                                    color: parent.highlighted ? root.pal.accentSoft : "transparent"
                                                    radius: 6
                                                }
                                                contentItem: Text {
                                                    text: parent.text
                                                    color: parent.highlighted ? root.pal.accent : root.pal.textPrimary
                                                    font.pixelSize: 12
                                                    leftPadding: 10
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }
                                        }
                                    }
                                }

                                MarqueeText {
                                    width: artSize
                                    text: modelData.album
                                    color: root.pal.textPrimary
                                    fontPixelSize: 12
                                    fontWeight: Font.DemiBold
                                    active: coverMouse.containsMouse || dotsMouse.containsMouse || isThisAlbumPlaying
                                }

                                MarqueeText {
                                    width: artSize
                                    text: modelData.artist
                                    color: root.pal.textMuted
                                    fontPixelSize: 11
                                    fontWeight: Font.Normal
                                    active: coverMouse.containsMouse || dotsMouse.containsMouse || isThisAlbumPlaying
                                }
                            }
                        }
                    }

                    // Single Album Detail View: Large Rounded Cover + Album/Artist/Year on Left, Tracklist on Right
                    RowLayout {
                        id: albumDetailRow
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: bridge.totalTracks > 0 && bridge.viewMode === "album"
                        opacity: visible ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        spacing: 16

                        ColumnLayout {
                            Layout.preferredWidth: 224
                            Layout.maximumWidth: 224
                            Layout.fillWidth: false
                            Layout.alignment: Qt.AlignTop
                            spacing: 8

                            RoundedCover {
                                Layout.preferredWidth: 220
                                Layout.preferredHeight: 220
                                source: bridge.selectedAlbumCover
                                radius: 12
                                iconSize: 42
                            }

                            Label {
                                text: bridge.selectedAlbum
                                color: root.pal.textPrimary
                                font.pixelSize: 18
                                font.weight: Font.DemiBold
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }

                            Label {
                                text: bridge.selectedAlbumArtist
                                color: root.pal.textSecondary
                                font.pixelSize: 13
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }

                            Label {
                                text: bridge.selectedAlbumYear > 0 ? bridge.selectedAlbumYear.toString() : ""
                                visible: bridge.selectedAlbumYear > 0
                                color: root.pal.textMuted
                                font.pixelSize: 12
                                Layout.fillWidth: true
                            }

                            Rectangle {
                                visible: bridge.selectedAlbumBadge !== ""
                                radius: 6
                                color: root.pal.controlBg
                                border.color: root.pal.hairline
                                border.width: 1
                                implicitWidth: albumBadgeLbl.implicitWidth + 14
                                implicitHeight: 22

                                Label {
                                    id: albumBadgeLbl
                                    anchors.centerIn: parent
                                    text: bridge.selectedAlbumBadge
                                    color: root.pal.textMuted
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        ListView {
                            id: albumTrackList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 4
                            model: bridge.selectedAlbumTracks

                            delegate: Rectangle {
                                id: albumTrackRow
                                readonly property string trackPath: modelData.path
                                readonly property bool isCurrent: modelData.path === bridge.currentTrackPath
                                readonly property bool isPlayingThis: isCurrent && bridge.isPlaying
                                width: albumTrackList.width
                                height: 46
                                radius: 8
                                color: isCurrent
                                    ? root.pal.accentSoft
                                    : (trackMouse.containsMouse ? root.pal.controlHover : "transparent")
                                border.color: isCurrent
                                    ? root.pal.accentBorder
                                    : (trackMouse.containsMouse ? root.pal.hairline : "transparent")
                                border.width: 1

                                Behavior on color { ColorAnimation { duration: 120 } }

                                MouseArea {
                                    id: trackMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: bridge.playSelectedAlbumTrack(modelData.index)
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 12
                                    spacing: 10

                                    // Track number OR circular liquid-glass Play/Pause indicator on hover / active
                                    Item {
                                        Layout.preferredWidth: 28
                                        Layout.preferredHeight: 28

                                        Label {
                                            anchors.centerIn: parent
                                            text: modelData.trackNumber > 0 ? modelData.trackNumber : (index + 1)
                                            color: root.pal.textDim
                                            font.pixelSize: 12
                                            visible: !trackMouse.containsMouse && !isCurrent
                                        }

                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: 26
                                            height: 26
                                            radius: 13
                                            color: isCurrent ? root.pal.accentSoft : "#8810131A"
                                            border.color: isCurrent ? root.pal.accentBorder : root.pal.rimLight
                                            border.width: 1
                                            visible: trackMouse.containsMouse || isCurrent

                                            EqualizerBars {
                                                anchors.centerIn: parent
                                                barColor: root.pal.accent
                                                active: isPlayingThis
                                                visible: isPlayingThis && !trackMouse.containsMouse
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                text: isPlayingThis ? "󰏤" : "󰐊"
                                                color: isCurrent ? root.pal.accent : root.pal.textPrimary
                                                font.pixelSize: 12
                                                visible: !(isPlayingThis && !trackMouse.containsMouse)
                                            }
                                        }
                                    }

                                    MarqueeText {
                                        text: modelData.title
                                        color: isCurrent ? root.pal.accent : root.pal.textPrimary
                                        fontWeight: isCurrent ? Font.DemiBold : Font.Normal
                                        fontPixelSize: 13
                                        active: isCurrent || trackMouse.containsMouse
                                        Layout.fillWidth: true
                                    }

                                    // Heart toggle per track
                                    Item {
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 24
                                        opacity: (Boolean(modelData.isFavorite) || trackMouse.containsMouse || rowFavMouse.containsMouse) ? 1.0 : 0.0
                                        Behavior on opacity { NumberAnimation { duration: 120 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: Boolean(modelData.isFavorite) ? "♥" : "♡"
                                            color: Boolean(modelData.isFavorite) ? root.pal.accent : (rowFavMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                                            font.pixelSize: 13
                                        }

                                        MouseArea {
                                            id: rowFavMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: bridge.toggleFavorite(modelData.path)
                                        }
                                    }

                                    // Add to playlist (+)
                                    Item {
                                        id: albumRowPlBtn
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 24
                                        opacity: (trackMouse.containsMouse || rowPlMouse.containsMouse || (playlistPickerPopup.opened && playlistPickerPopup.mode === "track" && playlistPickerPopup.targetTrackPath === albumTrackRow.trackPath)) ? 1.0 : 0.0
                                        Behavior on opacity { NumberAnimation { duration: 120 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "+"
                                            color: rowPlMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                            font.pixelSize: 15
                                        }

                                        MouseArea {
                                            id: rowPlMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: playlistPickerPopup.openForTrack(albumRowPlBtn, albumTrackRow.trackPath, modelData.title)
                                        }
                                    }

                                    Label {
                                        text: modelData.hasLyrics ? "LRC" : ""
                                        color: isCurrent ? root.pal.accent : root.pal.textDim
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }

                                    Label {
                                        text: modelData.duration > 0 ? root.formatTime(modelData.duration * 1000) : "--:--"
                                        color: root.pal.textMuted
                                        font.pixelSize: 11
                                    }
                                }
                            }
                        }
                    }
                    // Favorites & Local Playlist Tracklist View
                    ListView {
                        id: collectionTrackList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: bridge.viewMode === "favorites" || bridge.viewMode === "playlist"
                        opacity: visible ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        clip: true
                        spacing: 4
                        model: bridge.collectionTracks

                        Text {
                            anchors.centerIn: parent
                            text: bridge.viewMode === "favorites"
                                ? "No favorite tracks yet. Click ♥ on any track to save it here."
                                : "This playlist is empty. Use + on any track in an album to add it."
                            color: root.pal.textDim
                            font.pixelSize: 12
                            visible: bridge.collectionTracks.length === 0
                        }

                        delegate: Rectangle {
                            id: cRow
                            readonly property bool isCurrent: modelData.path === bridge.currentTrackPath
                            readonly property bool isPlayingThis: isCurrent && bridge.isPlaying
                            property bool dragging: false
                            property real dragOffsetY: 0
                            width: collectionTrackList.width
                            height: 50
                            radius: 8
                            z: dragging ? 20 : 0
                            transform: Translate { y: cRow.dragOffsetY }
                            color: dragging
                                ? root.pal.controlHover
                                : (isCurrent
                                    ? root.pal.accentSoft
                                    : (cMouse.containsMouse ? root.pal.controlHover : "transparent"))
                            border.color: (dragging || isCurrent)
                                ? root.pal.accentBorder
                                : (cMouse.containsMouse ? root.pal.hairline : "transparent")
                            border.width: 1
                            Behavior on color { ColorAnimation { duration: 120 } }

                            MouseArea {
                                id: cMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bridge.playCollectionTrack(modelData.index)
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 12
                                spacing: 10

                                TrackCoverTile {
                                    Layout.preferredWidth: 36
                                    Layout.preferredHeight: 36
                                    source: modelData.coverUrl || ""
                                    isCurrent: cRow.isCurrent
                                    isPlaying: cRow.isPlayingThis
                                    size: 36
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    MarqueeText {
                                        text: modelData.title
                                        color: isCurrent ? root.pal.accent : root.pal.textPrimary
                                        fontWeight: isCurrent ? Font.DemiBold : Font.Normal
                                        fontPixelSize: 13
                                        active: isCurrent || cMouse.containsMouse
                                        Layout.fillWidth: true
                                    }
                                    MarqueeText {
                                        text: modelData.artist + " • " + modelData.album
                                        color: root.pal.textMuted
                                        fontPixelSize: 11
                                        active: cMouse.containsMouse
                                        Layout.fillWidth: true
                                    }
                                }

                                Item {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    Text {
                                        anchors.centerIn: parent
                                        text: Boolean(modelData.isFavorite) ? "♥" : "♡"
                                        color: Boolean(modelData.isFavorite) ? root.pal.accent : root.pal.textDim
                                        font.pixelSize: 13
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: bridge.toggleFavorite(modelData.path)
                                    }
                                }

                                // Add-to-Playlist (+) button
                                Item {
                                    id: cRowPlBtn
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    opacity: (cMouse.containsMouse || cPlMouse.containsMouse || (playlistPickerPopup.opened && playlistPickerPopup.mode === "track" && playlistPickerPopup.targetTrackPath === modelData.path)) ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "+"
                                        color: cPlMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                        font.pixelSize: 15
                                    }

                                    MouseArea {
                                        id: cPlMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: playlistPickerPopup.openForTrack(cRowPlBtn, modelData.path, modelData.title)
                                    }
                                }

                                Label {
                                    text: modelData.duration > 0 ? root.formatTime(modelData.duration * 1000) : "--:--"
                                    color: root.pal.textMuted
                                    font.pixelSize: 11
                                }

                                // Drag handle for local playlist reordering
                                Item {
                                    Layout.preferredWidth: 22
                                    Layout.preferredHeight: 28
                                    visible: bridge.viewMode === "playlist"
                                    opacity: (cMouse.containsMouse || cDragMouse.containsMouse || cRow.dragging) ? 1.0 : 0.35
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "⠿"
                                        color: (cDragMouse.containsMouse || cRow.dragging) ? root.pal.accent : root.pal.textMuted
                                        font.pixelSize: 14
                                    }

                                    MouseArea {
                                        id: cDragMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: cRow.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                        property real startSceneY: 0
                                        onPressed: function(mouse) {
                                            startSceneY = mapToItem(collectionTrackList, 0, mouse.y).y
                                            cRow.dragging = true
                                            cRow.dragOffsetY = 0
                                            collectionTrackList.interactive = false
                                        }
                                        onPositionChanged: function(mouse) {
                                            if (!cRow.dragging) return
                                            var curY = mapToItem(collectionTrackList, 0, mouse.y).y
                                            cRow.dragOffsetY = curY - startSceneY
                                        }
                                        onReleased: {
                                            if (!cRow.dragging) return
                                            var deltaRows = Math.round(cRow.dragOffsetY / 54)
                                            cRow.dragging = false
                                            cRow.dragOffsetY = 0
                                            collectionTrackList.interactive = true
                                            if (deltaRows !== 0) {
                                                var targetIdx = Math.max(0, Math.min(bridge.collectionTracks.length - 1, modelData.index + deltaRows))
                                                if (targetIdx !== modelData.index) {
                                                    bridge.movePlaylistTrack(bridge.selectedPlaylistId, modelData.index, targetIdx)
                                                }
                                            }
                                        }
                                        onCanceled: {
                                            cRow.dragging = false
                                            cRow.dragOffsetY = 0
                                            collectionTrackList.interactive = true
                                        }
                                    }
                                }

                                Item {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    visible: bridge.viewMode === "playlist"
                                    opacity: (cMouse.containsMouse || rmPlMouse.containsMouse) ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "✕"
                                        color: rmPlMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                        font.pixelSize: 11
                                    }
                                    MouseArea {
                                        id: rmPlMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: bridge.removeTrackFromPlaylist(bridge.selectedPlaylistId, modelData.path)
                                    }
                                }
                            }
                        }
                    }

                    // Queue / Up Next View (replaces main library pane)
                    // Local Listening Statistics View
                    ScrollView {
                        id: statsScrollView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: bridge.viewMode === "stats"
                        opacity: visible ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        clip: true
                        contentWidth: availableWidth

                        ColumnLayout {
                            width: statsScrollView.availableWidth
                            spacing: 16

                            // Period selector + KPI summary
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Repeater {
                                    model: [
                                        { days: 7, label: "7 Days" },
                                        { days: 30, label: "30 Days" },
                                        { days: 0, label: "All Time" }
                                    ]
                                    delegate: Item {
                                        readonly property bool active: bridge.statsDays === modelData.days
                                        width: 76
                                        height: 28

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 7
                                            color: active ? root.pal.accentSoft : "#12FFFFFF"
                                            border.color: active ? root.pal.accentBorder : "#1CFFFFFF"
                                            border.width: 1
                                            Label {
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                color: active ? root.pal.accent : root.pal.textSecondary
                                                font.pixelSize: 11
                                                font.weight: active ? Font.DemiBold : Font.Normal
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: bridge.setStatsDays(modelData.days)
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                Label {
                                    text: (bridge.listeningStats.totalPlays || 0) + " plays  •  "
                                        + (bridge.listeningStats.uniqueTracks || 0) + " unique tracks"
                                    color: root.pal.textMuted
                                    font.pixelSize: 12
                                }
                            }

                            Label {
                                visible: (bridge.listeningStats.totalPlays || 0) === 0
                                text: "No listening history for this period yet. Play some tracks to see your stats."
                                color: root.pal.textDim
                                font.pixelSize: 12
                                Layout.topMargin: 24
                                Layout.alignment: Qt.AlignHCenter
                            }

                            // Two-column Top Artists & Top Albums
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 16
                                visible: (bridge.listeningStats.totalPlays || 0) > 0

                                // Top Artists
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignTop
                                    implicitHeight: artistsCol.implicitHeight + 24
                                    radius: 12
                                    color: "#14FFFFFF"
                                    border.color: root.pal.hairline
                                    border.width: 1

                                    ColumnLayout {
                                        id: artistsCol
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 6

                                        Label {
                                            text: "Top Artists"
                                            color: root.pal.textPrimary
                                            font.pixelSize: 13
                                            font.weight: Font.DemiBold
                                        }

                                        Repeater {
                                            model: bridge.listeningStats.topArtists || []
                                            delegate: Rectangle {
                                                Layout.fillWidth: true
                                                height: 30
                                                radius: 6
                                                color: stArtMouse.containsMouse ? root.pal.controlHover : "transparent"

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 8
                                                    anchors.rightMargin: 8
                                                    Label {
                                                        text: (index + 1) + "."
                                                        color: root.pal.textDim
                                                        font.pixelSize: 11
                                                        Layout.preferredWidth: 18
                                                    }
                                                    Label {
                                                        text: modelData.artist
                                                        color: stArtMouse.containsMouse ? root.pal.accent : root.pal.textPrimary
                                                        font.pixelSize: 12
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                    Label {
                                                        text: modelData.plays + "×"
                                                        color: root.pal.textMuted
                                                        font.pixelSize: 11
                                                    }
                                                }

                                                MouseArea {
                                                    id: stArtMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: bridge.openArtist(modelData.artist)
                                                }
                                            }
                                        }
                                    }
                                }

                                // Top Albums
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignTop
                                    implicitHeight: albumsCol.implicitHeight + 24
                                    radius: 12
                                    color: "#14FFFFFF"
                                    border.color: root.pal.hairline
                                    border.width: 1

                                    ColumnLayout {
                                        id: albumsCol
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 6

                                        Label {
                                            text: "Top Albums"
                                            color: root.pal.textPrimary
                                            font.pixelSize: 13
                                            font.weight: Font.DemiBold
                                        }

                                        Repeater {
                                            model: bridge.listeningStats.topAlbums || []
                                            delegate: Rectangle {
                                                Layout.fillWidth: true
                                                height: 40
                                                radius: 6
                                                color: stAlbMouse.containsMouse ? root.pal.controlHover : "transparent"

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 6
                                                    anchors.rightMargin: 8
                                                    spacing: 8

                                                    RoundedCover {
                                                        Layout.preferredWidth: 28
                                                        Layout.preferredHeight: 28
                                                        source: modelData.coverUrl || ""
                                                        radius: 5
                                                        iconSize: 12
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 1
                                                        Label {
                                                            text: modelData.album
                                                            color: stAlbMouse.containsMouse ? root.pal.accent : root.pal.textPrimary
                                                            font.pixelSize: 12
                                                            elide: Text.ElideRight
                                                            Layout.fillWidth: true
                                                        }
                                                        Label {
                                                            text: modelData.artist
                                                            color: root.pal.textMuted
                                                            font.pixelSize: 10
                                                            elide: Text.ElideRight
                                                            Layout.fillWidth: true
                                                        }
                                                    }

                                                    Label {
                                                        text: modelData.plays + "×"
                                                        color: root.pal.textMuted
                                                        font.pixelSize: 11
                                                    }
                                                }

                                                MouseArea {
                                                    id: stAlbMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: bridge.openAlbum(modelData.artist, modelData.album)
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Top Tracks
                            Rectangle {
                                Layout.fillWidth: true
                                visible: (bridge.listeningStats.topTracks || []).length > 0
                                implicitHeight: tracksCol.implicitHeight + 24
                                radius: 12
                                color: "#14FFFFFF"
                                border.color: root.pal.hairline
                                border.width: 1

                                ColumnLayout {
                                    id: tracksCol
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 4

                                    Label {
                                        text: "Most Played Tracks"
                                        color: root.pal.textPrimary
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                        Layout.bottomMargin: 4
                                    }

                                    Repeater {
                                        model: bridge.listeningStats.topTracks || []
                                        delegate: Rectangle {
                                            id: stTrRow
                                            readonly property bool isCurrent: modelData.path === bridge.currentTrackPath
                                            Layout.fillWidth: true
                                            height: 44
                                            radius: 7
                                            color: isCurrent
                                                ? root.pal.accentSoft
                                                : (stTrMouse.containsMouse ? root.pal.controlHover : "transparent")

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 8
                                                anchors.rightMargin: 10
                                                spacing: 10

                                                TrackCoverTile {
                                                    Layout.preferredWidth: 32
                                                    Layout.preferredHeight: 32
                                                    source: modelData.coverUrl || ""
                                                    isCurrent: stTrRow.isCurrent
                                                    isPlaying: stTrRow.isCurrent && bridge.isPlaying
                                                    size: 32
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 1
                                                    Label {
                                                        text: modelData.title
                                                        color: stTrRow.isCurrent ? root.pal.accent : root.pal.textPrimary
                                                        font.pixelSize: 12
                                                        font.weight: stTrRow.isCurrent ? Font.DemiBold : Font.Normal
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                    Label {
                                                        text: modelData.artist + " • " + modelData.album
                                                        color: root.pal.textMuted
                                                        font.pixelSize: 10
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                }

                                                Label {
                                                    text: modelData.plays + " plays"
                                                    color: root.pal.textMuted
                                                    font.pixelSize: 11
                                                }
                                            }

                                            MouseArea {
                                                id: stTrMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: bridge.playTrackByPath(modelData.path)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    ListView {
                        id: queueListView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: bridge.viewMode === "queue"
                        opacity: visible ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        clip: true
                        spacing: 4
                        model: bridge.queueTracks

                        Text {
                            anchors.centerIn: parent
                            text: "Queue is empty. Play an album or shuffle your library."
                            color: root.pal.textDim
                            font.pixelSize: 12
                            visible: bridge.queueTracks.length === 0
                        }

                        delegate: Rectangle {
                            id: qRow
                            readonly property bool isCurrent: Boolean(modelData.isCurrent)
                            readonly property bool isPast: Boolean(modelData.isPast)
                            readonly property bool isPlayingThis: isCurrent && bridge.isPlaying
                            property bool dragging: false
                            property real dragOffsetY: 0
                            width: queueListView.width
                            height: 52
                            radius: 8
                            z: dragging ? 20 : 0
                            transform: Translate { y: qRow.dragOffsetY }
                            color: dragging
                                ? root.pal.controlHover
                                : (isCurrent
                                    ? root.pal.accentSoft
                                    : (qMouse.containsMouse ? root.pal.controlHover : "transparent"))
                            border.color: (dragging || isCurrent)
                                ? root.pal.accentBorder
                                : (qMouse.containsMouse ? root.pal.hairline : "transparent")
                            border.width: 1
                            Behavior on color { ColorAnimation { duration: 120 } }

                            MouseArea {
                                id: qMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bridge.playQueueIndex(modelData.queueIndex)
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 10

                                TrackCoverTile {
                                    Layout.preferredWidth: 36
                                    Layout.preferredHeight: 36
                                    source: modelData.coverUrl || ""
                                    isCurrent: qRow.isCurrent
                                    isPlaying: qRow.isPlayingThis
                                    size: 36
                                    opacity: qRow.isPast && !qMouse.containsMouse ? 0.65 : 1.0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    opacity: qRow.isPast && !qMouse.containsMouse ? 0.68 : 1.0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    MarqueeText {
                                        text: modelData.title
                                        color: qRow.isCurrent ? root.pal.accent : root.pal.textPrimary
                                        fontWeight: qRow.isCurrent ? Font.DemiBold : Font.Normal
                                        fontPixelSize: 13
                                        active: qRow.isCurrent || qMouse.containsMouse
                                        Layout.fillWidth: true
                                    }

                                    MarqueeText {
                                        text: modelData.artist + " • " + modelData.album
                                        color: root.pal.textMuted
                                        fontPixelSize: 11
                                        active: qMouse.containsMouse
                                        Layout.fillWidth: true
                                    }
                                }

                                // Aligned Heart toggle
                                Item {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    opacity: (Boolean(modelData.isFavorite) || qMouse.containsMouse || qFavMouse.containsMouse) ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: Boolean(modelData.isFavorite) ? "♥" : "♡"
                                        color: Boolean(modelData.isFavorite) ? root.pal.accent : (qFavMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                                        font.pixelSize: 13
                                    }

                                    MouseArea {
                                        id: qFavMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: bridge.toggleFavorite(modelData.path)
                                    }
                                }

                                // Aligned Add-to-Playlist (+) button
                                Item {
                                    id: qRowPlBtn
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    opacity: (qMouse.containsMouse || qPlMouse.containsMouse || (playlistPickerPopup.opened && playlistPickerPopup.mode === "track" && playlistPickerPopup.targetTrackPath === modelData.path)) ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "+"
                                        color: qPlMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                        font.pixelSize: 15
                                    }

                                    MouseArea {
                                        id: qPlMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: playlistPickerPopup.openForTrack(qRowPlBtn, modelData.path, modelData.title)
                                    }
                                }

                                // Fixed-width LRC badge slot
                                Label {
                                    Layout.preferredWidth: 26
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.hasLyrics ? "LRC" : ""
                                    color: qRow.isCurrent ? root.pal.accent : root.pal.textDim
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }

                                // Fixed-width duration slot
                                Label {
                                    Layout.preferredWidth: 40
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.duration > 0 ? root.formatTime(modelData.duration * 1000) : "--:--"
                                    color: qRow.isCurrent ? root.pal.textPrimary : root.pal.textMuted
                                    font.pixelSize: 11
                                }

                                // Drag handle present on ALL rows
                                Item {
                                    Layout.preferredWidth: 22
                                    Layout.preferredHeight: 28
                                    opacity: (qMouse.containsMouse || qDragMouse.containsMouse || qRow.dragging) ? 1.0 : 0.35
                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "⠿"
                                        color: (qDragMouse.containsMouse || qRow.dragging) ? root.pal.accent : root.pal.textMuted
                                        font.pixelSize: 14
                                    }

                                    MouseArea {
                                        id: qDragMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: qRow.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                        property real startSceneY: 0
                                        onPressed: function(mouse) {
                                            startSceneY = mapToItem(queueListView, 0, mouse.y).y
                                            qRow.dragging = true
                                            qRow.dragOffsetY = 0
                                            queueListView.interactive = false
                                        }
                                        onPositionChanged: function(mouse) {
                                            if (!qRow.dragging) return
                                            var curY = mapToItem(queueListView, 0, mouse.y).y
                                            qRow.dragOffsetY = curY - startSceneY
                                        }
                                        onReleased: {
                                            if (!qRow.dragging) return
                                            var deltaRows = Math.round(qRow.dragOffsetY / 56)
                                            qRow.dragging = false
                                            qRow.dragOffsetY = 0
                                            queueListView.interactive = true
                                            if (deltaRows !== 0) {
                                                var targetQ = Math.max(0, Math.min(bridge.queueTracks.length - 1, modelData.queueIndex + deltaRows))
                                                if (targetQ !== modelData.queueIndex) {
                                                    bridge.moveQueueItem(modelData.queueIndex, targetQ)
                                                }
                                            }
                                        }
                                        onCanceled: {
                                            qRow.dragging = false
                                            qRow.dragOffsetY = 0
                                            queueListView.interactive = true
                                        }
                                    }
                                }

                                // Fixed-width remove slot
                                Item {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 6
                                        visible: !qRow.isCurrent
                                        color: rmMouse.containsMouse ? root.pal.controlHover : "transparent"
                                        opacity: (qMouse.containsMouse || rmMouse.containsMouse) ? 1.0 : 0.0
                                        Behavior on opacity { NumberAnimation { duration: 120 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "✕"
                                            color: rmMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                            font.pixelSize: 11
                                        }

                                        MouseArea {
                                            id: rmMouse
                                            anchors.fill: parent
                                            enabled: !qRow.isCurrent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: bridge.removeFromQueue(modelData.queueIndex)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Collapsible Synced Lyrics Panel (hidden by default)
            Rectangle {
                id: lyricsPanel
                Layout.preferredWidth: (root.lyricsOpen && bridge.hasLyrics) ? 330 : 0
                Layout.fillHeight: true
                opacity: (root.lyricsOpen && bridge.hasLyrics) ? 1.0 : 0.0
                visible: Layout.preferredWidth > 1
                radius: 10
                color: "#330D1017"
                border.width: 0
                clip: true

                Behavior on Layout.preferredWidth { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 160 } }
                Behavior on color { ColorAnimation { duration: 180 } }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    Label {
                        text: "Synced Lyrics"
                        color: root.pal.textPrimary
                        font.weight: Font.DemiBold
                        font.pixelSize: 14
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: root.pal.hairline
                    }

                    ListView {
                        id: lyricsView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 10
                        model: bridge.lyricLines

                        Connections {
                            target: bridge
                            function onLyricsChanged() {
                                if (bridge.activeLyricIndex >= 0) {
                                    lyricsView.positionViewAtIndex(
                                        bridge.activeLyricIndex,
                                        ListView.Center
                                    )
                                }
                            }
                        }

                        delegate: Item {
                            readonly property bool activeLine: index === bridge.activeLyricIndex
                            width: lyricsView.width
                            height: lyricText.implicitHeight

                            Text {
                                id: lyricText
                                width: parent.width
                                text: modelData
                                wrapMode: Text.Wrap
                                color: activeLine
                                    ? root.pal.accent
                                    : (lyricMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                                font.pixelSize: activeLine ? 15 : 13
                                font.weight: activeLine ? Font.DemiBold : Font.Normal
                                opacity: (activeLine || lyricMouse.containsMouse) ? 1.0 : 0.72
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                            }

                            MouseArea {
                                id: lyricMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bridge.seekToLyric(index)
                            }
                        }
                    }
                }
            }
        }

        // Bottom Playback Bar (minimal floating glass with subtle top hairline)
        Rectangle {
            Layout.fillWidth: true
            height: 76
            radius: 10
            color: "#330D1017"
            border.width: 0

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: root.pal.hairline
            }

            Behavior on color { ColorAnimation { duration: 180 } }

            Item {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 16

                // Center Zone: Dead-center Transport Controls + Scrubber
                ColumnLayout {
                    id: centerZone
                    anchors.centerIn: parent
                    width: Math.min(480, Math.max(280, parent.width * 0.40))
                    spacing: 5

                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 10

                        // Shuffle (grouped cleanly with transport)
                        Item {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30

                            Rectangle {
                                anchors.fill: parent
                                radius: 15
                                color: shuffleBtnMouse.containsMouse ? root.pal.controlHover : "transparent"
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒟"
                                    color: shuffleBtnMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                    font.pixelSize: 14
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                }
                            }

                            MouseArea {
                                id: shuffleBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bridge.shuffleQueue()
                            }

                            ToolTip {
                                id: shuffleToolTip
                                visible: shuffleBtnMouse.containsMouse
                                delay: 250
                                text: "Shuffle upcoming tracks"
                                background: Rectangle {
                                    radius: 6
                                    color: root.pal.windowBg
                                    border.color: root.pal.rimLight
                                    border.width: 1
                                }
                                contentItem: Text {
                                    text: shuffleToolTip.text
                                    color: root.pal.textPrimary
                                    font.pixelSize: 11
                                }
                            }
                        }

                        Button {
                            id: prevBtn
                            text: "󰒮"
                            onClicked: bridge.previousTrack()
                            background: Rectangle {
                                radius: 15
                                color: prevBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitWidth: 30
                                implicitHeight: 30
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: prevBtn.hovered ? root.pal.textPrimary : root.pal.textSecondary
                                font.pixelSize: 16
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        Button {
                            id: playBtn
                            text: bridge.isPlaying ? "󰏤" : "󰐊"
                            onClicked: bridge.togglePlayPause()
                            background: Rectangle {
                                radius: 18
                                color: playBtn.hovered ? root.pal.accent : root.pal.accentSoft
                                border.color: root.pal.accentBorder
                                border.width: 1
                                implicitWidth: 36
                                implicitHeight: 36
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: playBtn.hovered ? root.pal.accentText : root.pal.textPrimary
                                font.pixelSize: 16
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        Button {
                            id: nextBtn
                            text: "󰒭"
                            onClicked: bridge.nextTrack()
                            background: Rectangle {
                                radius: 15
                                color: nextBtn.hovered ? root.pal.controlHover : "transparent"
                                implicitWidth: 30
                                implicitHeight: 30
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            contentItem: Text {
                                text: parent.text
                                color: nextBtn.hovered ? root.pal.textPrimary : root.pal.textSecondary
                                font.pixelSize: 16
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        // Repeat Mode Toggle (Off / Queue / Track)
                        Item {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30

                            Rectangle {
                                anchors.fill: parent
                                radius: 15
                                color: repeatBtnMouse.containsMouse ? root.pal.controlHover : "transparent"
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: bridge.repeatMode === "track" ? "󰑘" : "󰑖"
                                    color: bridge.repeatMode !== "off"
                                        ? root.pal.accent
                                        : (repeatBtnMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                                    font.pixelSize: 14
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                }

                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 2
                                    width: 4
                                    height: 4
                                    radius: 2
                                    color: root.pal.accent
                                    visible: bridge.repeatMode !== "off"
                                }
                            }

                            MouseArea {
                                id: repeatBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bridge.cycleRepeatMode()
                            }

                            ToolTip {
                                id: repeatToolTip
                                visible: repeatBtnMouse.containsMouse
                                delay: 250
                                text: bridge.repeatMode === "track"
                                    ? "Repeat: Track"
                                    : (bridge.repeatMode === "queue" ? "Repeat: Queue" : "Repeat: Off")
                                background: Rectangle {
                                    radius: 6
                                    color: root.pal.windowBg
                                    border.color: root.pal.rimLight
                                    border.width: 1
                                }
                                contentItem: Text {
                                    text: repeatToolTip.text
                                    color: root.pal.textPrimary
                                    font.pixelSize: 11
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: root.formatTime(bridge.positionMs)
                            color: root.pal.textDim
                            font.pixelSize: 10
                            Layout.preferredWidth: 32
                            horizontalAlignment: Text.AlignRight
                        }

                        Slider {
                            id: seekSlider
                            Layout.fillWidth: true
                            from: 0
                            to: Math.max(bridge.durationMs, 1)
                            value: pressed ? value : bridge.positionMs
                            onMoved: bridge.seek(value)

                            background: Rectangle {
                                x: seekSlider.leftPadding
                                y: seekSlider.topPadding + seekSlider.availableHeight / 2 - height / 2
                                implicitWidth: 200
                                implicitHeight: (seekSlider.hovered || seekSlider.pressed) ? 6 : 4
                                width: seekSlider.availableWidth
                                height: implicitHeight
                                radius: height / 2
                                color: root.pal.hairline
                                Behavior on implicitHeight { NumberAnimation { duration: 120 } }

                                Rectangle {
                                    width: seekSlider.visualPosition * parent.width
                                    height: parent.height
                                    radius: parent.radius
                                    color: root.pal.accent
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                }
                            }

                            handle: Rectangle {
                                x: seekSlider.leftPadding + seekSlider.visualPosition * (seekSlider.availableWidth - width)
                                y: seekSlider.topPadding + seekSlider.availableHeight / 2 - height / 2
                                implicitWidth: (seekSlider.hovered || seekSlider.pressed) ? 10 : 0
                                implicitHeight: implicitWidth
                                radius: implicitWidth / 2
                                color: root.pal.textPrimary
                                opacity: (seekSlider.hovered || seekSlider.pressed) ? 1.0 : 0.0
                                Behavior on implicitWidth { NumberAnimation { duration: 120 } }
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                            }
                        }

                        Label {
                            text: root.formatTime(bridge.durationMs)
                            color: root.pal.textDim
                            font.pixelSize: 10
                            Layout.preferredWidth: 32
                        }
                    }
                }

                // Left Zone: Full available space up to Center Zone
                RowLayout {
                    anchors.left: parent.left
                    anchors.right: centerZone.left
                    anchors.rightMargin: 20
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 48
                        Layout.preferredHeight: 48

                        RoundedCover {
                            anchors.fill: parent
                            source: bridge.currentCoverUrl
                            radius: 8
                            iconSize: 18
                            borderColor: (npCoverMouse.containsMouse || root.nowPlayingOpen) ? root.pal.accentBorder : root.pal.hairline
                        }

                        MouseArea {
                            id: npCoverMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: bridge.currentTrackPath !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (bridge.currentTrackPath !== "") {
                                    root.nowPlayingOpen = !root.nowPlayingOpen
                                }
                            }
                        }

                        ToolTip {
                            id: npCoverTip
                            visible: npCoverMouse.containsMouse && bridge.currentTrackPath !== ""
                            delay: 250
                            text: root.nowPlayingOpen ? "Close Now Playing (F)" : "Open Now Playing (F)"
                            background: Rectangle {
                                radius: 6
                                color: root.pal.windowBg
                                border.color: root.pal.rimLight
                                border.width: 1
                            }
                            contentItem: Text {
                                text: npCoverTip.text
                                color: root.pal.textPrimary
                                font.pixelSize: 11
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        MarqueeText {
                            text: bridge.currentTitle
                            color: root.pal.textPrimary
                            fontWeight: Font.DemiBold
                            fontPixelSize: 13
                            active: bridge.isPlaying
                            Layout.fillWidth: true
                        }
                        MarqueeText {
                            text: bridge.currentArtist
                            color: root.pal.textMuted
                            fontPixelSize: 11
                            fontWeight: Font.Normal
                            active: bridge.isPlaying
                            Layout.fillWidth: true
                        }
                    }
                }

                // Right Zone: Mirror space from Center Zone to Right Edge
                RowLayout {
                    anchors.left: centerZone.right
                    anchors.leftMargin: 20
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Item { Layout.fillWidth: true }

                    // Favorite Current Track Toggle
                    Item {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: (bridge.currentTrackPath !== "" && favBtnMouse.containsMouse) ? root.pal.controlHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: bridge.isCurrentFavorite ? "♥" : "♡"
                                color: bridge.isCurrentFavorite
                                    ? root.pal.accent
                                    : (favBtnMouse.containsMouse ? root.pal.textPrimary : root.pal.textSecondary)
                                opacity: bridge.currentTrackPath !== "" ? 1.0 : 0.32
                                font.pixelSize: 15
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        MouseArea {
                            id: favBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: bridge.currentTrackPath !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: bridge.toggleCurrentFavorite()
                        }

                        ToolTip {
                            id: favToolTip
                            visible: favBtnMouse.containsMouse && bridge.currentTrackPath !== ""
                            delay: 250
                            text: bridge.isCurrentFavorite ? "Remove from Favorites" : "Add to Favorites"
                            background: Rectangle {
                                radius: 6
                                color: root.pal.windowBg
                                border.color: root.pal.rimLight
                                border.width: 1
                            }
                            contentItem: Text {
                                text: favToolTip.text
                                color: root.pal.textPrimary
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Add Current Track to Playlist (+)
                    Item {
                        id: bottomPlBtn
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: (bridge.currentTrackPath !== "" && bottomPlMouse.containsMouse) ? root.pal.controlHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: "+"
                                color: (playlistPickerPopup.opened && playlistPickerPopup.mode === "track" && playlistPickerPopup.targetTrackPath === bridge.currentTrackPath)
                                    ? root.pal.accent
                                    : (bottomPlMouse.containsMouse ? root.pal.textPrimary : root.pal.textSecondary)
                                opacity: bridge.currentTrackPath !== "" ? 1.0 : 0.32
                                font.pixelSize: 18
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        MouseArea {
                            id: bottomPlMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: bridge.currentTrackPath !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: playlistPickerPopup.openForTrack(bottomPlBtn, bridge.currentTrackPath, bridge.currentTitle)
                        }

                        ToolTip {
                            id: bottomPlToolTip
                            visible: bottomPlMouse.containsMouse && bridge.currentTrackPath !== ""
                            delay: 250
                            text: "Add to playlist"
                            background: Rectangle {
                                radius: 6
                                color: root.pal.windowBg
                                border.color: root.pal.rimLight
                                border.width: 1
                            }
                            contentItem: Text {
                                text: bottomPlToolTip.text
                                color: root.pal.textPrimary
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Synced Lyrics Toggle / On-Demand LRCLIB Fetch
                    Item {
                        readonly property bool canFetch: !bridge.hasLyrics && bridge.isOnline && bridge.currentTrackPath !== "" && !bridge.isFetchingLyrics
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: ((bridge.hasLyrics || parent.canFetch) && lyricsBtnMouse.containsMouse) ? root.pal.controlHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: bridge.isFetchingLyrics ? "󰑓" : "󰍬"
                                color: bridge.hasLyrics
                                    ? (root.lyricsOpen ? root.pal.accent : (lyricsBtnMouse.containsMouse ? root.pal.textPrimary : root.pal.textSecondary))
                                    : (parent.parent.canFetch && lyricsBtnMouse.containsMouse ? root.pal.textPrimary : root.pal.textDim)
                                opacity: bridge.hasLyrics ? 1.0 : (parent.parent.canFetch ? 0.65 : 0.32)
                                font.pixelSize: 16
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                width: 4
                                height: 4
                                radius: 2
                                color: root.pal.accent
                                visible: bridge.hasLyrics && root.lyricsOpen
                            }
                        }

                        MouseArea {
                            id: lyricsBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: (bridge.hasLyrics || parent.canFetch) ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (bridge.hasLyrics) {
                                    root.lyricsOpen = !root.lyricsOpen
                                } else if (parent.canFetch) {
                                    root.pendingLyricsAutoOpen = true
                                    bridge.fetchCurrentLyrics()
                                }
                            }
                        }

                        ToolTip {
                            id: lyricsToolTip
                            visible: lyricsBtnMouse.containsMouse
                            delay: 250
                            text: bridge.isFetchingLyrics
                                ? "Searching synced lyrics..."
                                : (bridge.hasLyrics
                                    ? (root.lyricsOpen ? "Hide synced lyrics" : "Toggle synced lyrics")
                                    : (bridge.isOnline && bridge.currentTrackPath !== ""
                                        ? "Fetch synced lyrics"
                                        : "No lyrics available (Offline)"))
                            background: Rectangle {
                                radius: 6
                                color: root.pal.windowBg
                                border.color: root.pal.rimLight
                                border.width: 1
                            }
                            contentItem: Text {
                                text: lyricsToolTip.text
                                color: root.pal.textPrimary
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Up Next / Queue Toggle (Playlist icon, borderless + active dot)
                    Item {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: queueBtnMouse.containsMouse ? root.pal.controlHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰲸"
                                color: bridge.viewMode === "queue"
                                    ? root.pal.accent
                                    : (queueBtnMouse.containsMouse ? root.pal.textPrimary : root.pal.textSecondary)
                                font.pixelSize: 16
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                width: 4
                                height: 4
                                radius: 2
                                color: root.pal.accent
                                visible: bridge.viewMode === "queue"
                            }
                        }

                        MouseArea {
                            id: queueBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                            if (root.nowPlayingOpen) {
                                root.nowPlayingOpen = false
                                if (bridge.viewMode !== "queue") {
                                    bridge.toggleQueueView()
                                }
                            } else {
                                bridge.toggleQueueView()
                            }
                        }
                        }

                        ToolTip {
                            id: queueToolTip
                            visible: queueBtnMouse.containsMouse
                            delay: 250
                            text: bridge.viewMode === "queue" ? "Close Up Next" : "Show Up Next"
                            background: Rectangle {
                                radius: 6
                                color: root.pal.windowBg
                                border.color: root.pal.rimLight
                                border.width: 1
                            }
                            contentItem: Text {
                                text: queueToolTip.text
                                color: root.pal.textPrimary
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Equalizer Popover Toggle
                    Item {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: eqBtnMouse.containsMouse ? root.pal.controlHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰺢"
                                color: (eqPopup.opened || bridge.eqEnabled)
                                    ? root.pal.accent
                                    : (eqBtnMouse.containsMouse ? root.pal.textPrimary : root.pal.textSecondary)
                                opacity: bridge.eqSupported ? 1.0 : 0.35
                                font.pixelSize: 16
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                width: 4
                                height: 4
                                radius: 2
                                color: root.pal.accent
                                visible: bridge.eqEnabled && bridge.eqSupported
                            }
                        }

                        MouseArea {
                            id: eqBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: eqPopup.opened ? eqPopup.close() : eqPopup.open()
                        }

                        ToolTip {
                            id: eqToolTip
                            visible: eqBtnMouse.containsMouse
                            delay: 250
                            text: bridge.eqSupported
                                ? (bridge.eqEnabled ? "Equalizer (" + bridge.eqPreset + ")" : "Equalizer")
                                : "Equalizer (install libmpv2)"
                            background: Rectangle {
                                radius: 6
                                color: root.pal.windowBg
                                border.color: root.pal.rimLight
                                border.width: 1
                            }
                            contentItem: Text {
                                text: eqToolTip.text
                                color: root.pal.textPrimary
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Subtle vertical hairline divider
                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 18
                        Layout.leftMargin: 4
                        Layout.rightMargin: 4
                        color: root.pal.hairline
                    }

                    // Clickable Mute / Volume Icon
                    Item {
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26

                        Text {
                            anchors.centerIn: parent
                            text: bridge.volume <= 0.001 ? "󰝟" : "󰕾"
                            color: muteMouse.containsMouse ? root.pal.textPrimary : root.pal.textSecondary
                            font.pixelSize: 15
                            Behavior on color { ColorAnimation { duration: 120 } }
                        }

                        MouseArea {
                            id: muteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (bridge.volume > 0.001) {
                                    root.lastVolume = bridge.volume
                                    bridge.setVolume(0)
                                } else {
                                    bridge.setVolume(root.lastVolume > 0.05 ? root.lastVolume : 0.85)
                                }
                            }
                        }
                    }

                    Slider {
                        id: volumeSlider
                        Layout.preferredWidth: 92
                        from: 0
                        to: 1
                        value: bridge.volume
                        onMoved: bridge.setVolume(value)

                        background: Rectangle {
                            x: volumeSlider.leftPadding
                            y: volumeSlider.topPadding + volumeSlider.availableHeight / 2 - height / 2
                            implicitWidth: 92
                            implicitHeight: (volumeSlider.hovered || volumeSlider.pressed) ? 6 : 4
                            width: volumeSlider.availableWidth
                            height: implicitHeight
                            radius: height / 2
                            color: root.pal.hairline
                            Behavior on implicitHeight { NumberAnimation { duration: 120 } }

                            Rectangle {
                                width: volumeSlider.visualPosition * parent.width
                                height: parent.height
                                radius: parent.radius
                                color: root.pal.accent
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        handle: Rectangle {
                            x: volumeSlider.leftPadding + volumeSlider.visualPosition * (volumeSlider.availableWidth - width)
                            y: volumeSlider.topPadding + volumeSlider.availableHeight / 2 - height / 2
                            implicitWidth: (volumeSlider.hovered || volumeSlider.pressed) ? 9 : 0
                            implicitHeight: implicitWidth
                            radius: implicitWidth / 2
                            color: root.pal.textPrimary
                            opacity: (volumeSlider.hovered || volumeSlider.pressed) ? 1.0 : 0.0
                            Behavior on implicitWidth { NumberAnimation { duration: 120 } }
                            Behavior on opacity { NumberAnimation { duration: 120 } }
                        }
                    }
                }
            }
        }
    }
    }
}
