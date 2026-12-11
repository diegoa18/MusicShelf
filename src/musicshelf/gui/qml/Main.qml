import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import QtQuick.Layouts

ApplicationWindow {
    id: root
    visible: true
    width: 1120
    height: 720
    minimumWidth: 820
    minimumHeight: 520
    title: "MusicShelf"
    color: bridge.palette.windowBg

    readonly property var pal: bridge.palette

    function formatTime(ms) {
        var totalSec = Math.floor(ms / 1000)
        var mins = Math.floor(totalSec / 60)
        var secs = totalSec % 60
        return mins + ":" + (secs < 10 ? "0" : "") + secs
    }

    FolderDialog {
        id: libraryFolderDialog
        title: "Seleccionar carpeta base de la biblioteca"
        currentFolder: "file://" + bridge.libraryDirectory
        onAccepted: bridge.setLibraryDirectory(selectedFolder)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 12

        // Top Bar: Brand + URL Downloader + Search
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Label {
                text: "MusicShelf"
                color: root.pal.textPrimary
                font.pixelSize: 20
                font.bold: true
            }

            Rectangle {
                Layout.fillWidth: true
                height: 38
                radius: 8
                color: root.pal.surface
                border.color: root.pal.border
                border.width: 1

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
                            text: "Pegar URL de Spotify, YouTube Music, Bandcamp o SoundCloud..."
                            color: root.pal.textMuted
                            visible: !urlInput.text && !urlInput.activeFocus
                            anchors.verticalCenter: parent.verticalCenter
                            font.pixelSize: 13
                        }
                    }

                    Button {
                        text: bridge.isDownloading ? "Descargando..." : "Descargar"
                        enabled: !bridge.isDownloading && urlInput.text.trim().length > 0
                        onClicked: {
                            bridge.downloadUrl(urlInput.text)
                            urlInput.text = ""
                        }
                        background: Rectangle {
                            radius: 6
                            color: parent.enabled ? root.pal.accent : "#334155"
                            implicitHeight: 28
                            implicitWidth: 96
                        }
                        contentItem: Text {
                            text: parent.text
                            color: root.pal.accentText
                            font.bold: true
                            font.pixelSize: 12
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 240
                height: 38
                radius: 8
                color: root.pal.surface
                border.color: root.pal.border
                border.width: 1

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
                        text: "Buscar en biblioteca..."
                        color: root.pal.textMuted
                        visible: !searchInput.text && !searchInput.activeFocus
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: 13
                    }
                }
            }

            Button {
                text: "↻"
                onClicked: bridge.refreshLibrary()
                background: Rectangle {
                    radius: 8
                    color: root.pal.surface
                    border.color: root.pal.border
                    implicitWidth: 38
                    implicitHeight: 38
                }
                contentItem: Text {
                    text: parent.text
                    color: root.pal.textPrimary
                    font.pixelSize: 16
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }

        // Download Status Strip
        Rectangle {
            Layout.fillWidth: true
            height: 30
            radius: 8
            color: root.pal.surface
            border.color: root.pal.border
            visible: bridge.downloadStatus.length > 0

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 12

                Label {
                    text: bridge.downloadStatus
                    color: root.pal.textPrimary
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }

                ProgressBar {
                    from: 0
                    to: 1
                    value: bridge.downloadProgress
                    Layout.preferredWidth: 160
                    visible: bridge.isDownloading
                }
            }
        }

        // Main Content: Library List + Synced Lyrics Panel
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            // Library Tracks
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 10
                color: root.pal.surface
                border.color: root.pal.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: "Biblioteca (" + bridge.tracks.length + ")"
                            color: root.pal.textPrimary
                            font.bold: true
                            font.pixelSize: 14
                        }

                        Item { Layout.fillWidth: true }

                        Button {
                            id: folderButton
                            onClicked: libraryFolderDialog.open()
                            background: Rectangle {
                                radius: 6
                                color: folderButton.hovered ? root.pal.accentSoft : root.pal.card
                                border.color: root.pal.border
                                implicitHeight: 28
                            }
                            contentItem: RowLayout {
                                spacing: 6
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10

                                Label {
                                    text: "📁 " + bridge.libraryDirectory
                                    color: root.pal.textMuted
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                    Layout.maximumWidth: 280
                                    leftPadding: 8
                                }

                                Label {
                                    text: "Cambiar"
                                    color: root.pal.accent
                                    font.pixelSize: 11
                                    font.bold: true
                                    rightPadding: 8
                                }
                            }
                        }
                    }

                    ListView {
                        id: trackList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: bridge.tracks

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 10
                            visible: bridge.tracks.length === 0

                            Label {
                                Layout.alignment: Qt.AlignHCenter
                                text: "Tu biblioteca está vacía"
                                color: root.pal.textPrimary
                                font.pixelSize: 16
                                font.bold: true
                            }

                            Label {
                                Layout.alignment: Qt.AlignHCenter
                                text: "Define tu carpeta base de música o pega una URL arriba para empezar."
                                color: root.pal.textMuted
                                font.pixelSize: 12
                            }

                            Button {
                                Layout.alignment: Qt.AlignHCenter
                                text: "Elegir carpeta de biblioteca"
                                onClicked: libraryFolderDialog.open()
                                background: Rectangle {
                                    radius: 6
                                    color: root.pal.accent
                                    implicitHeight: 34
                                    implicitWidth: 210
                                }
                                contentItem: Text {
                                    text: parent.text
                                    color: root.pal.accentText
                                    font.bold: true
                                    font.pixelSize: 12
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                        }

                        delegate: Rectangle {
                            width: trackList.width
                            height: 52
                            radius: 8
                            color: index === bridge.currentIndex ? root.pal.accentSoft : root.pal.card
                            border.color: index === bridge.currentIndex ? root.pal.accent : "transparent"
                            border.width: 1

                            MouseArea {
                                anchors.fill: parent
                                onClicked: bridge.playIndex(index)
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Label {
                                        text: modelData.title
                                        color: root.pal.textPrimary
                                        font.bold: index === bridge.currentIndex
                                        font.pixelSize: 13
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Label {
                                        text: modelData.artist + " • " + modelData.album
                                        color: root.pal.textMuted
                                        font.pixelSize: 11
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }

                                Label {
                                    text: modelData.hasLyrics ? "LRC" : ""
                                    color: root.pal.accent
                                    font.pixelSize: 10
                                    font.bold: true
                                }

                                Label {
                                    text: modelData.duration > 0 ? root.formatTime(modelData.duration * 1000) : "--:--"
                                    color: root.pal.textMuted
                                    font.pixelSize: 12
                                }
                            }
                        }
                    }
                }
            }

            // Synced Lyrics Panel
            Rectangle {
                Layout.preferredWidth: 340
                Layout.fillHeight: true
                radius: 10
                color: root.pal.surface
                border.color: root.pal.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    Label {
                        text: "Letras Sincronizadas"
                        color: root.pal.textPrimary
                        font.bold: true
                        font.pixelSize: 14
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

                        delegate: Text {
                            width: lyricsView.width
                            text: modelData
                            wrapMode: Text.Wrap
                            color: index === bridge.activeLyricIndex ? root.pal.textPrimary : root.pal.textMuted
                            font.pixelSize: index === bridge.activeLyricIndex ? 16 : 13
                            font.bold: index === bridge.activeLyricIndex
                            opacity: index === bridge.activeLyricIndex ? 1.0 : 0.65
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "Sin archivo .lrc para esta pista"
                            color: root.pal.textMuted
                            font.pixelSize: 12
                            visible: bridge.lyricLines.length === 0
                        }
                    }
                }
            }
        }

        // Bottom Playback Bar
        Rectangle {
            Layout.fillWidth: true
            height: 76
            radius: 10
            color: root.pal.surface
            border.color: root.pal.border

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 16

                ColumnLayout {
                    Layout.preferredWidth: 260
                    spacing: 2

                    Label {
                        text: bridge.currentTitle
                        color: root.pal.textPrimary
                        font.bold: true
                        font.pixelSize: 14
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Label {
                        text: bridge.currentArtist
                        color: root.pal.textMuted
                        font.pixelSize: 12
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 14

                        Button {
                            text: "⏮"
                            onClicked: bridge.previousTrack()
                            background: Rectangle { color: "transparent" }
                            contentItem: Text { text: parent.text; color: root.pal.textPrimary; font.pixelSize: 16 }
                        }

                        Button {
                            text: bridge.isPlaying ? "⏸" : "▶"
                            onClicked: bridge.togglePlayPause()
                            background: Rectangle {
                                radius: 18
                                color: root.pal.accent
                                implicitWidth: 36
                                implicitHeight: 36
                            }
                            contentItem: Text {
                                text: parent.text
                                color: root.pal.accentText
                                font.pixelSize: 15
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        Button {
                            text: "⏭"
                            onClicked: bridge.nextTrack()
                            background: Rectangle { color: "transparent" }
                            contentItem: Text { text: parent.text; color: root.pal.textPrimary; font.pixelSize: 16 }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: root.formatTime(bridge.positionMs)
                            color: root.pal.textMuted
                            font.pixelSize: 11
                        }

                        Slider {
                            id: seekSlider
                            Layout.fillWidth: true
                            from: 0
                            to: Math.max(bridge.durationMs, 1)
                            value: pressed ? value : bridge.positionMs
                            onMoved: bridge.seek(value)
                        }

                        Label {
                            text: root.formatTime(bridge.durationMs)
                            color: root.pal.textMuted
                            font.pixelSize: 11
                        }
                    }
                }

                RowLayout {
                    Layout.preferredWidth: 140
                    spacing: 6

                    Label {
                        text: "🔊"
                        color: root.pal.textMuted
                        font.pixelSize: 13
                    }

                    Slider {
                        Layout.fillWidth: true
                        from: 0
                        to: 1
                        value: bridge.volume
                        onMoved: bridge.setVolume(value)
                    }
                }
            }
        }
    }
}
