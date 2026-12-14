from __future__ import annotations

from typing import TYPE_CHECKING, Any

from PySide6.QtCore import ClassInfo, Property, QObject, Slot
from PySide6.QtDBus import (
    QDBusAbstractAdaptor,
    QDBusConnection,
    QDBusMessage,
    QDBusObjectPath,
)

if TYPE_CHECKING:
    from musicshelf.gui.bridge import MusicShelfBridge

MPRIS_OBJECT_PATH = "/org/mpris/MediaPlayer2"
MPRIS_SERVICE_NAME = "org.mpris.MediaPlayer2.musicshelf"
MPRIS_ROOT_IFACE = "org.mpris.MediaPlayer2"
MPRIS_PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"
DBUS_PROPS_IFACE = "org.freedesktop.DBus.Properties"


@ClassInfo({"D-Bus Interface": MPRIS_ROOT_IFACE})
class _MprisRootAdaptor(QDBusAbstractAdaptor):
    def __init__(self, parent: QObject, bridge: MusicShelfBridge) -> None:
        super().__init__(parent)
        self._bridge = bridge

    @Property(bool)
    def CanQuit(self) -> bool:  # noqa: N802
        return False

    @Property(bool)
    def CanRaise(self) -> bool:  # noqa: N802
        return False

    @Property(bool)
    def HasTrackList(self) -> bool:  # noqa: N802
        return False

    @Property(str)
    def Identity(self) -> str:  # noqa: N802
        return "MusicShelf"

    @Property(str)
    def DesktopEntry(self) -> str:  # noqa: N802
        return "musicshelf"

    @Property("QStringList")
    def SupportedUriSchemes(self) -> list[str]:  # noqa: N802
        return ["file"]

    @Property("QStringList")
    def SupportedMimeTypes(self) -> list[str]:  # noqa: N802
        return [
            "audio/mpeg",
            "audio/flac",
            "audio/mp4",
            "audio/ogg",
            "audio/x-opus+ogg",
        ]

    @Slot()
    def Raise(self) -> None:  # noqa: N802
        pass

    @Slot()
    def Quit(self) -> None:  # noqa: N802
        pass


@ClassInfo({"D-Bus Interface": MPRIS_PLAYER_IFACE})
class _MprisPlayerAdaptor(QDBusAbstractAdaptor):
    def __init__(self, parent: QObject, bridge: MusicShelfBridge) -> None:
        super().__init__(parent)
        self._bridge = bridge

    def build_metadata(self) -> dict[str, Any]:
        if not self._bridge.currentTrackPath:
            return {}
        track_id = QDBusObjectPath("/org/mpris/MediaPlayer2/Track/current")
        meta: dict[str, Any] = {
            "mpris:trackid": track_id,
            "mpris:length": int(self._bridge.durationMs) * 1000,
            "xesam:title": self._bridge.currentTitle,
            "xesam:album": self._bridge.currentAlbum,
            "xesam:artist": [self._bridge.currentAlbumArtist]
            if self._bridge.currentAlbumArtist
            else [],
        }
        art_uri = self._bridge.currentCoverFileUri
        if art_uri:
            meta["mpris:artUrl"] = art_uri
        return meta

    def playback_status_str(self) -> str:
        if not self._bridge.currentTrackPath:
            return "Stopped"
        return "Playing" if self._bridge.isPlaying else "Paused"

    def loop_status_str(self) -> str:
        mode = self._bridge.repeatMode
        if mode == "track":
            return "Track"
        if mode == "queue":
            return "Playlist"
        return "None"

    @Property(str)
    def PlaybackStatus(self) -> str:  # noqa: N802
        return self.playback_status_str()

    @Property(str)
    def LoopStatus(self) -> str:  # noqa: N802
        return self.loop_status_str()

    @LoopStatus.setter
    def LoopStatus(self, value: str) -> None:  # noqa: N802
        mapping = {"None": "off", "Playlist": "queue", "Track": "track"}
        target = mapping.get(value)
        if target:
            self._bridge.setRepeatMode(target)

    @Property(float)
    def Rate(self) -> float:  # noqa: N802
        return 1.0

    @Property(float)
    def MinimumRate(self) -> float:  # noqa: N802
        return 1.0

    @Property(float)
    def MaximumRate(self) -> float:  # noqa: N802
        return 1.0

    @Property(bool)
    def Shuffle(self) -> bool:  # noqa: N802
        return False

    @Shuffle.setter
    def Shuffle(self, enabled: bool) -> None:  # noqa: N802
        if enabled:
            self._bridge.shuffleQueue()

    @Property("QVariantMap")
    def Metadata(self) -> dict[str, Any]:  # noqa: N802
        return self.build_metadata()

    @Property(float)
    def Volume(self) -> float:  # noqa: N802
        return self._bridge.volume

    @Volume.setter
    def Volume(self, value: float) -> None:  # noqa: N802
        self._bridge.setVolume(value)

    @Property("qlonglong")
    def Position(self) -> int:  # noqa: N802
        return int(self._bridge.positionMs) * 1000

    @Property(bool)
    def CanGoNext(self) -> bool:  # noqa: N802
        return True

    @Property(bool)
    def CanGoPrevious(self) -> bool:  # noqa: N802
        return True

    @Property(bool)
    def CanPlay(self) -> bool:  # noqa: N802
        return True

    @Property(bool)
    def CanPause(self) -> bool:  # noqa: N802
        return True

    @Property(bool)
    def CanSeek(self) -> bool:  # noqa: N802
        return True

    @Property(bool)
    def CanControl(self) -> bool:  # noqa: N802
        return True

    @Slot()
    def Next(self) -> None:  # noqa: N802
        self._bridge.nextTrack()

    @Slot()
    def Previous(self) -> None:  # noqa: N802
        self._bridge.previousTrack()

    @Slot()
    def Pause(self) -> None:  # noqa: N802
        if self._bridge.isPlaying:
            self._bridge.togglePlayPause()

    @Slot()
    def Play(self) -> None:  # noqa: N802
        if not self._bridge.isPlaying:
            self._bridge.togglePlayPause()

    @Slot()
    def PlayPause(self) -> None:  # noqa: N802
        self._bridge.togglePlayPause()

    @Slot()
    def Stop(self) -> None:  # noqa: N802
        if self._bridge.isPlaying:
            self._bridge.togglePlayPause()
        self._bridge.seek(0)

    @Slot("qlonglong")
    def Seek(self, offset_us: int) -> None:  # noqa: N802
        target_ms = self._bridge.positionMs + int(offset_us // 1000)
        self._bridge.seek(max(0, target_ms))

    @Slot(QDBusObjectPath, "qlonglong")
    def SetPosition(self, _track_id: QDBusObjectPath, position_us: int) -> None:  # noqa: N802
        self._bridge.seek(max(0, int(position_us // 1000)))


class MprisController(QObject):
    """Exposes MusicShelf over D-Bus MPRIS2 when a session bus is available."""

    def __init__(
        self, bridge: MusicShelfBridge, parent: QObject | None = None
    ) -> None:
        super().__init__(parent)
        self._bridge = bridge
        self._bus = QDBusConnection.sessionBus()
        self._active = False
        self._root_adaptor: _MprisRootAdaptor | None = None
        self._player_adaptor: _MprisPlayerAdaptor | None = None

        if not self._bus.isConnected():
            return

        self._root_adaptor = _MprisRootAdaptor(self, bridge)
        self._player_adaptor = _MprisPlayerAdaptor(self, bridge)

        if not self._bus.registerService(MPRIS_SERVICE_NAME):
            return
        if not self._bus.registerObject(MPRIS_OBJECT_PATH, self):
            return

        self._active = True
        self._bridge.playbackChanged.connect(self._emit_player_properties)

    def _emit_player_properties(self) -> None:
        if not self._active or self._player_adaptor is None:
            return
        changed = {
            "PlaybackStatus": self._player_adaptor.playback_status_str(),
            "LoopStatus": self._player_adaptor.loop_status_str(),
            "Metadata": self._player_adaptor.build_metadata(),
            "Volume": self._bridge.volume,
        }
        msg = QDBusMessage.createSignal(
            MPRIS_OBJECT_PATH, DBUS_PROPS_IFACE, "PropertiesChanged"
        )
        msg.setArguments([MPRIS_PLAYER_IFACE, changed, []])
        self._bus.send(msg)
