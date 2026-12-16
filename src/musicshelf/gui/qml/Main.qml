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

    FolderDialog {
        id: libraryFolderDialog
        title: "Select library root folder"
        currentFolder: "file://" + bridge.libraryDirectory
        onAccepted: bridge.setLibraryDirectory(selectedFolder)
    }

    // Settings & Scrobbling Modal (Liquid Glass)
    Popup {
        id: settingsModal
        anchors.centerIn: Overlay.overlay
        width: 440
        modal: true
        focus: true
        padding: 20
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        onAboutToShow: {
            var s = bridge.scrobbleSettings
            lbCheck.checked = Boolean(s.listenbrainzEnabled)
            lbTokenField.text = s.listenbrainzToken || ""
            lfmCheck.checked = Boolean(s.lastfmEnabled)
            lfmKeyField.text = s.lastfmApiKey || ""
            lfmSecretField.text = s.lastfmApiSecret || ""
            lfmSessionField.text = s.lastfmSessionKey || ""
        }

        background: Rectangle {
            radius: 12
            color: root.pal.windowBg
            border.color: root.pal.rimLight
            border.width: 1
        }

        contentItem: ColumnLayout {
            spacing: 14

            RowLayout {
                Layout.fillWidth: true

                Label {
                    text: "Scrobbling Settings"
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

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: root.pal.hairline
            }

            // ListenBrainz Section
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
                    color: root.pal.controlBg
                    border.color: lbTokenField.activeFocus ? root.pal.accentBorder : root.pal.hairline
                    border.width: 1
                    implicitHeight: 34
                }
            }

            // Last.fm Section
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
                    color: root.pal.controlBg
                    border.color: lfmKeyField.activeFocus ? root.pal.accentBorder : root.pal.hairline
                    border.width: 1
                    implicitHeight: 34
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
                    color: root.pal.controlBg
                    border.color: lfmSecretField.activeFocus ? root.pal.accentBorder : root.pal.hairline
                    border.width: 1
                    implicitHeight: 34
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
                    color: root.pal.controlBg
                    border.color: lfmSessionField.activeFocus ? root.pal.accentBorder : root.pal.hairline
                    border.width: 1
                    implicitHeight: 34
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: root.pal.hairline
            }

            // Footer: Offline cache count + Sync + Save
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
                        color: syncScrobbleBtn.hovered ? root.pal.controlHover : root.pal.controlBg
                        border.color: root.pal.hairline
                        border.width: 1
                        implicitHeight: 30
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

                Button {
                    id: saveScrobbleBtn
                    text: "Save"
                    onClicked: {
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
                        color: saveScrobbleBtn.hovered ? root.pal.accent : root.pal.accentSoft
                        border.color: root.pal.accentBorder
                        border.width: 1
                        implicitHeight: 30
                    }
                    contentItem: Text {
                        text: parent.text
                        color: saveScrobbleBtn.hovered ? root.pal.accentText : root.pal.textPrimary
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        leftPadding: 14
                        rightPadding: 14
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

                    RoundedCover {
                        Layout.preferredWidth: 290
                        Layout.preferredHeight: 290
                        Layout.alignment: Qt.AlignHCenter
                        source: bridge.currentCoverUrl
                        radius: 14
                        iconSize: 56
                        borderColor: root.pal.rimLight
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

                        Text {
                            id: npLyricText
                            width: parent.width
                            text: modelData
                            wrapMode: Text.Wrap
                            color: activeLine
                                ? root.pal.accent
                                : (npLyricMouse.containsMouse ? root.pal.textPrimary : root.pal.textMuted)
                            font.pixelSize: activeLine ? 22 : 17
                            font.weight: activeLine ? Font.DemiBold : Font.Normal
                            opacity: (activeLine || npLyricMouse.containsMouse) ? 1.0 : 0.55
                            Behavior on color { ColorAnimation { duration: 150 } }
                            Behavior on opacity { NumberAnimation { duration: 150 } }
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
                                        : bridge.selectedAlbum))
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

                                            background: Rectangle {
                                                implicitWidth: 144
                                                radius: 8
                                                color: root.pal.windowBg
                                                border.color: root.pal.rimLight
                                                border.width: 1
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
                    // Queue / Up Next View (replaces main library pane)
                    ListView {
                        id: queueListView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: bridge.viewMode === "queue"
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
                            readonly property bool isCurrent: Boolean(modelData.isCurrent)
                            readonly property bool isPlayingThis: isCurrent && bridge.isPlaying
                            width: queueListView.width
                            height: 52
                            radius: 8
                            color: isCurrent
                                ? root.pal.accentSoft
                                : (qMouse.containsMouse ? root.pal.controlHover : "transparent")
                            border.color: isCurrent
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
                                anchors.rightMargin: 12
                                spacing: 10

                                Item {
                                    Layout.preferredWidth: 36
                                    Layout.preferredHeight: 36

                                    RoundedCover {
                                        anchors.fill: parent
                                        source: modelData.coverUrl
                                        radius: 6
                                        iconSize: 14
                                    }

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 6
                                        color: "#9910131A"
                                        visible: qMouse.containsMouse || isCurrent

                                        Text {
                                            anchors.centerIn: parent
                                            text: isPlayingThis ? "󰏤" : "󰐊"
                                            color: isCurrent ? root.pal.accent : root.pal.textPrimary
                                            font.pixelSize: 14
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    MarqueeText {
                                        text: modelData.title
                                        color: isCurrent ? root.pal.accent : root.pal.textPrimary
                                        fontWeight: isCurrent ? Font.DemiBold : Font.Normal
                                        fontPixelSize: 13
                                        active: isCurrent || qMouse.containsMouse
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

                                Item {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    visible: !isCurrent

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 6
                                        color: rmMouse.containsMouse ? root.pal.controlHover : "transparent"
                                        opacity: (qMouse.containsMouse || rmMouse.containsMouse) ? 1.0 : 0.0
                                        Behavior on opacity { NumberAnimation { duration: 120 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "✕"
                                            color: rmMouse.containsMouse ? root.pal.accent : root.pal.textMuted
                                            font.pixelSize: 11
                                        }
                                    }

                                    MouseArea {
                                        id: rmMouse
                                        anchors.fill: parent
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
