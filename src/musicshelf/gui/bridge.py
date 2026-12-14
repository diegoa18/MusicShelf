from __future__ import annotations

import hashlib
import random
from pathlib import Path
from typing import Any

import mutagen
from PySide6.QtCore import Property, QObject, QThread, QUrl, Signal, Slot
from PySide6.QtGui import QDesktopServices
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer

from musicshelf.config import MusicShelfConfig, load_config, save_config
from musicshelf.exceptions import MusicShelfError
from musicshelf.gui.covers import CoverImageProvider, get_or_create_cover_file
from musicshelf.gui.lrc import LyricLine, active_line_index, load_lrc_file
from musicshelf.gui.theme import GlassPalette, build_palette_from_track
from musicshelf.library import LibraryIndex, LibraryTrack
from musicshelf.pipeline import PipelineCallbacks, process_songs
from musicshelf.providers import UrlType, get_provider


def _extract_audio_badge(audio_path: Path | None) -> str:
    """Return a concise technical badge like 'FLAC · 24-bit / 96 kHz' or 'M4A · 258 kbps'."""
    if audio_path is None or not audio_path.exists():
        return ""
    ext = audio_path.suffix.lstrip(".").upper() or "AUDIO"
    try:
        audio = mutagen.File(audio_path)
    except (mutagen.MutagenError, OSError):
        return ext
    if audio is None or not getattr(audio, "info", None):
        return ext

    info = audio.info
    bits = getattr(info, "bits_per_sample", 0) or 0
    sample_rate = getattr(info, "sample_rate", 0) or 0
    bitrate = getattr(info, "bitrate", 0) or 0

    if bits and sample_rate:
        khz = sample_rate / 1000.0
        khz_str = f"{int(khz)}" if khz.is_integer() else f"{khz:.1f}"
        return f"{ext} · {bits}-bit / {khz_str} kHz"

    if bitrate:
        kbps = max(1, round(bitrate / 1000))
        return f"{ext} · {kbps} kbps"

    return ext


class _DownloadWorker(QObject):
    progress = Signal(str, float)
    finished = Signal(str)
    failed = Signal(str)

    def __init__(self, url: str, config: MusicShelfConfig) -> None:
        super().__init__()
        self._url = url
        self._config = config

    @Slot()
    def run(self) -> None:
        try:
            provider = get_provider(self._url)
            url_type = provider.validate_url(self._url)
            self.progress.emit(f"Inspecting {provider.name}...", 0.05)

            if url_type == UrlType.ALBUM:
                songs = provider.inspect_album(self._url)
            elif url_type == UrlType.PLAYLIST:
                songs = provider.inspect_playlist(self._url)
            else:
                songs = [provider.inspect_song(self._url)]

            total = max(len(songs), 1)
            done = 0

            def on_dl_progress(song: Any) -> None:
                nonlocal done
                done += 1
                self.progress.emit(
                    f"Downloaded ({done}/{total}): {song.title}",
                    0.1 + 0.55 * (done / total),
                )

            processed = 0

            def on_organized(song: Any, target: Path) -> None:
                nonlocal processed
                processed += 1
                self.progress.emit(
                    f"Organized: {song.title}",
                    0.65 + 0.35 * (processed / total),
                )

            callbacks = PipelineCallbacks(
                on_download_start=lambda n, name: self.progress.emit(
                    f"Downloading {n} track(s) from {name}...", 0.1
                ),
                on_download_progress=on_dl_progress,
                on_track_organized=on_organized,
            )

            result = process_songs(
                provider,
                songs,
                self._config.format,
                self._config.directory,
                overwrite=self._config.overwrite,
                lyrics=self._config.lyrics,
                callbacks=callbacks,
            )
            self.finished.emit(
                f"Done — Processed: {result.processed} | "
                f"Skipped: {result.skipped} | Failed: {result.failed}"
            )
        except MusicShelfError as exc:
            self.failed.emit(str(exc))
        except Exception as exc:  # noqa: BLE001
            self.failed.emit(f"Unexpected error: {exc}")


class MusicShelfBridge(QObject):
    tracksChanged = Signal()
    playbackChanged = Signal()
    positionChanged = Signal()
    lyricsChanged = Signal()
    downloadStateChanged = Signal()
    configChanged = Signal()
    themeChanged = Signal()
    viewChanged = Signal()
    queueChanged = Signal()

    def __init__(
        self,
        cover_provider: CoverImageProvider | None = None,
        parent: QObject | None = None,
    ) -> None:
        super().__init__(parent)
        self._cover_provider = cover_provider or CoverImageProvider()
        self._config = load_config()
        self._index = LibraryIndex()

        self._all_tracks: list[LibraryTrack] = []
        self._albums: list[dict[str, Any]] = []
        self._queue: list[LibraryTrack] = []
        self._current_track: LibraryTrack | None = None
        self._current_audio_badge = ""
        self._current_queue_index = -1
        self._queue_context_album: tuple[str, str] | None = None

        self._search_query = ""
        self._album_sort_mode = "artist"  # "artist" | "album" | "year" | "recent"
        self._view_mode = "albums"  # "albums" | "artist" | "album" | "queue"
        self._previous_view_mode = "albums"
        self._selected_artist = ""
        self._selected_album = ""
        self._selected_album_artist = ""
        self._selected_album_year = 0
        self._selected_album_badge = ""
        self._selected_album_cover = ""
        self._selected_album_tracks: list[dict[str, Any]] = []

        self._palette = GlassPalette()
        self._lyric_lines: list[LyricLine] = []
        self._active_lyric_index = -1

        self._downloading = False
        self._download_status = ""
        self._download_progress = 0.0
        self._worker_thread: QThread | None = None
        self._worker: _DownloadWorker | None = None

        self._audio_output = QAudioOutput(self)
        self._audio_output.setVolume(0.85)
        self._player = QMediaPlayer(self)
        self._player.setAudioOutput(self._audio_output)

        self._player.playbackStateChanged.connect(self._on_playback_state_changed)
        self._player.positionChanged.connect(self._on_position_changed)
        self._player.durationChanged.connect(lambda _: self.positionChanged.emit())
        self._player.mediaStatusChanged.connect(self._on_media_status_changed)

        self.refreshLibrary()

    def _cover_url_for_track(self, track: LibraryTrack) -> str:
        cached_path = get_or_create_cover_file(track.path)
        key = hashlib.md5(str(track.path).encode()).hexdigest()
        return self._cover_provider.register_cover(key, cached_path)

    def _serialize_track(self, t: LibraryTrack, idx: int) -> dict[str, Any]:
        return {
            "index": idx,
            "path": str(t.path),
            "title": t.title,
            "artist": t.artist,
            "album": t.album,
            "trackNumber": t.track_number or 0,
            "year": t.year or 0,
            "duration": t.duration or 0,
            "hasLyrics": t.lrc_path is not None,
        }

    def _build_shuffled_tail(self, exclude_paths: set[Path]) -> list[LibraryTrack]:
        tail = [t for t in self._all_tracks if t.path not in exclude_paths]
        random.shuffle(tail)
        return tail

    def _get_album_tracks(self, album: str, artist: str) -> list[LibraryTrack]:
        return [
            t
            for t in self._all_tracks
            if t.album == album and (not artist or t.artist == artist)
        ]

    def _rebuild_albums_and_views(self) -> None:
        grouped: dict[tuple[str, str], list[LibraryTrack]] = {}
        for track in self._all_tracks:
            grouped.setdefault((track.artist, track.album), []).append(track)

        albums_list: list[dict[str, Any]] = []
        for (artist, album), items in grouped.items():
            if self._view_mode == "artist" and self._selected_artist:
                if artist.lower() != self._selected_artist.lower():
                    continue
            if self._search_query:
                q = self._search_query.lower()
                if q not in album.lower() and q not in artist.lower():
                    continue

            first = items[0]
            cover_url = self._cover_url_for_track(first)
            years = [it.year for it in items if it.year]
            mtimes = []
            for it in items:
                try:
                    mtimes.append(it.path.stat().st_mtime)
                except OSError:
                    pass
            albums_list.append(
                {
                    "album": album,
                    "artist": artist,
                    "year": max(years) if years else 0,
                    "mtime": max(mtimes) if mtimes else 0.0,
                    "trackCount": len(items),
                    "coverUrl": cover_url,
                }
            )

        if self._album_sort_mode == "album":
            albums_list.sort(
                key=lambda a: (str(a["album"]).lower(), str(a["artist"]).lower())
            )
        elif self._album_sort_mode == "year":
            albums_list.sort(
                key=lambda a: (-int(a["year"]), str(a["album"]).lower())
            )
        elif self._album_sort_mode == "recent":
            albums_list.sort(
                key=lambda a: (-float(a["mtime"]), str(a["album"]).lower())
            )
        else:
            albums_list.sort(
                key=lambda a: (str(a["artist"]).lower(), str(a["album"]).lower())
            )

        self._albums = albums_list

        if self._view_mode == "album":
            album_items = self._get_album_tracks(
                self._selected_album, self._selected_album_artist
            )
            if self._search_query:
                q = self._search_query.lower()
                album_items = [
                    t
                    for t in album_items
                    if q in t.title.lower()
                    or q in t.artist.lower()
                    or q in t.album.lower()
                ]
            self._selected_album_tracks = [
                self._serialize_track(t, i) for i, t in enumerate(album_items)
            ]
            years = [t.year for t in album_items if t.year]
            self._selected_album_year = max(years) if years else 0
            if album_items:
                self._selected_album_cover = self._cover_url_for_track(album_items[0])
                self._selected_album_badge = _extract_audio_badge(album_items[0].path)
            else:
                self._selected_album_cover = ""
                self._selected_album_badge = ""
        else:
            self._selected_album_tracks = []
            self._selected_album_cover = ""
            self._selected_album_year = 0
            self._selected_album_badge = ""

    # --- Theme ---

    @Property("QVariantMap", notify=themeChanged)
    def palette(self) -> dict[str, str]:
        return {
            "windowBg": self._palette.window_bg,
            "surface": self._palette.surface,
            "card": self._palette.card,
            "controlBg": self._palette.control_bg,
            "controlHover": self._palette.control_hover,
            "hairline": self._palette.hairline,
            "rimLight": self._palette.rim_light,
            "accent": self._palette.accent,
            "accentSoft": self._palette.accent_soft,
            "accentBorder": self._palette.accent_border,
            "accentText": self._palette.accent_text,
            "textPrimary": self._palette.text_primary,
            "textSecondary": self._palette.text_secondary,
            "textMuted": self._palette.text_muted,
            "textDim": self._palette.text_dim,
        }

    # --- Library & Navigation ---

    @Property(list, notify=tracksChanged)
    def albums(self) -> list[dict[str, Any]]:
        return self._albums

    @Property(str, notify=viewChanged)
    def albumSortMode(self) -> str:
        return self._album_sort_mode

    @Slot(str)
    def setAlbumSortMode(self, mode: str) -> None:
        if mode not in {"artist", "album", "year", "recent"}:
            return
        if self._album_sort_mode == mode:
            return
        self._album_sort_mode = mode
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()

    @Property(int, notify=tracksChanged)
    def totalTracks(self) -> int:
        return len(self._all_tracks)

    @Property(str, notify=viewChanged)
    def viewMode(self) -> str:
        return self._view_mode

    @Property(str, notify=viewChanged)
    def selectedArtist(self) -> str:
        return self._selected_artist

    @Property(str, notify=viewChanged)
    def selectedAlbum(self) -> str:
        return self._selected_album

    @Property(str, notify=viewChanged)
    def selectedAlbumArtist(self) -> str:
        return self._selected_album_artist

    @Property(int, notify=viewChanged)
    def selectedAlbumYear(self) -> int:
        return self._selected_album_year

    @Property(str, notify=viewChanged)
    def selectedAlbumBadge(self) -> str:
        return self._selected_album_badge

    @Property(str, notify=viewChanged)
    def selectedAlbumCover(self) -> str:
        return self._selected_album_cover

    @Property(list, notify=tracksChanged)
    def selectedAlbumTracks(self) -> list[dict[str, Any]]:
        return self._selected_album_tracks

    @Property(str, notify=configChanged)
    def libraryDirectory(self) -> str:
        return str(self._config.directory.expanduser().resolve())

    @Slot(str)
    def setLibraryDirectory(self, folder_url_or_path: str) -> None:
        cleaned = folder_url_or_path.strip()
        if cleaned.startswith("file://"):
            cleaned = QUrl(cleaned).toLocalFile()
        if not cleaned:
            return
        self._config.directory = Path(cleaned)
        save_config(self._config)
        self.configChanged.emit()
        self.refreshLibrary()

    @Slot()
    def refreshLibrary(self) -> None:
        target = self._config.directory.expanduser()
        if target.exists() and target.is_dir():
            try:
                self._index.scan(target)
            except MusicShelfError:
                pass
        self._all_tracks = self._index.list_tracks()
        self._rebuild_albums_and_views()
        self.tracksChanged.emit()
        self.viewChanged.emit()

    @Slot(str)
    def setSearchQuery(self, query: str) -> None:
        self._search_query = query.strip()
        self._rebuild_albums_and_views()
        self.tracksChanged.emit()

    @Slot()
    def showAllAlbums(self) -> None:
        self._view_mode = "albums"
        self._selected_artist = ""
        self._selected_album = ""
        self._selected_album_artist = ""
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()

    @Slot(str, str)
    def openAlbumView(self, album: str, artist: str) -> None:
        self._view_mode = "album"
        self._selected_album = album
        self._selected_album_artist = artist
        self._selected_artist = ""
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()

    @Slot(str)
    def openArtistView(self, artist: str) -> None:
        self._view_mode = "artist"
        self._selected_artist = artist
        self._selected_album = ""
        self._selected_album_artist = ""
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()

    @Slot(str, str)
    def openAlbumFolder(self, album: str, artist: str) -> None:
        tracks = self._get_album_tracks(album, artist)
        if not tracks:
            return
        folder = tracks[0].path.parent
        if folder.exists():
            QDesktopServices.openUrl(QUrl.fromLocalFile(str(folder)))

    @Slot()
    def toggleQueueView(self) -> None:
        if self._view_mode == "queue":
            self._view_mode = self._previous_view_mode
        else:
            self._previous_view_mode = self._view_mode
            self._view_mode = "queue"
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()
        self.queueChanged.emit()

    # --- Queue ---

    @Property(bool, notify=queueChanged)
    def hasQueue(self) -> bool:
        return len(self._queue) > 0

    @Property(list, notify=queueChanged)
    def queueTracks(self) -> list[dict[str, Any]]:
        if not self._queue or self._current_queue_index < 0:
            return []
        result: list[dict[str, Any]] = []
        for q_idx in range(self._current_queue_index, len(self._queue)):
            t = self._queue[q_idx]
            result.append(
                {
                    "queueIndex": q_idx,
                    "path": str(t.path),
                    "title": t.title,
                    "artist": t.artist,
                    "album": t.album,
                    "duration": t.duration or 0,
                    "hasLyrics": t.lrc_path is not None,
                    "coverUrl": self._cover_url_for_track(t),
                    "isCurrent": q_idx == self._current_queue_index,
                }
            )
        return result

    @Slot(int)
    def playQueueIndex(self, queue_index: int) -> None:
        if not (0 <= queue_index < len(self._queue)):
            return
        if queue_index == self._current_queue_index:
            self.togglePlayPause()
            return
        self._current_queue_index = queue_index
        self._start_track(self._queue[queue_index])
        self.queueChanged.emit()

    @Slot(int)
    def removeFromQueue(self, queue_index: int) -> None:
        if self._current_queue_index < 0:
            return
        if queue_index <= self._current_queue_index or queue_index >= len(self._queue):
            return
        self._queue.pop(queue_index)
        self.queueChanged.emit()

    @Slot(str, str)
    def playAlbumNext(self, album: str, artist: str) -> None:
        album_tracks = self._get_album_tracks(album, artist)
        if not album_tracks:
            return
        if self._current_track is None or self._current_queue_index < 0:
            self.playAlbumFromStart(album, artist)
            return
        insert_pos = self._current_queue_index + 1
        self._queue[insert_pos:insert_pos] = album_tracks
        self.queueChanged.emit()

    @Slot(str, str)
    def addAlbumToQueue(self, album: str, artist: str) -> None:
        album_tracks = self._get_album_tracks(album, artist)
        if not album_tracks:
            return
        if self._current_track is None or self._current_queue_index < 0:
            self.playAlbumFromStart(album, artist)
            return
        self._queue.extend(album_tracks)
        self.queueChanged.emit()

    @Slot()
    def shuffleLibrary(self) -> None:
        if not self._all_tracks:
            return
        shuffled = list(self._all_tracks)
        random.shuffle(shuffled)
        self._queue = shuffled
        self._current_queue_index = 0
        self._queue_context_album = None
        self._start_track(self._queue[0])
        self.queueChanged.emit()

    @Slot()
    def shuffleQueue(self) -> None:
        if (
            self._current_track is None
            or not self._queue
            or self._current_queue_index < 0
        ):
            self.shuffleLibrary()
            return

        head = self._queue[: self._current_queue_index + 1]
        remaining = self._queue[self._current_queue_index + 1 :]

        if self._queue_context_album is not None:
            ctx_artist, ctx_album = self._queue_context_album
            same_album = [
                t for t in remaining if t.artist == ctx_artist and t.album == ctx_album
            ]
            others = [
                t
                for t in remaining
                if not (t.artist == ctx_artist and t.album == ctx_album)
            ]
            random.shuffle(same_album)
            random.shuffle(others)
            self._queue = head + same_album + others
        else:
            random.shuffle(remaining)
            self._queue = head + remaining

        self.queueChanged.emit()

    # --- Playback ---

    @Property(bool, notify=playbackChanged)
    def isPlaying(self) -> bool:
        return self._player.playbackState() == QMediaPlayer.PlaybackState.PlayingState

    @Property(str, notify=playbackChanged)
    def currentTrackPath(self) -> str:
        return str(self._current_track.path) if self._current_track is not None else ""

    @Property(str, notify=playbackChanged)
    def currentAlbum(self) -> str:
        return self._current_track.album if self._current_track is not None else ""

    @Property(str, notify=playbackChanged)
    def currentAlbumArtist(self) -> str:
        return self._current_track.artist if self._current_track is not None else ""

    @Property(str, notify=playbackChanged)
    def currentAudioBadge(self) -> str:
        return self._current_audio_badge

    @Property(str, notify=playbackChanged)
    def currentTitle(self) -> str:
        if self._current_track is not None:
            return self._current_track.title
        return "No track playing"

    @Property(str, notify=playbackChanged)
    def currentArtist(self) -> str:
        if self._current_track is not None:
            return f"{self._current_track.artist} — {self._current_track.album}"
        return "Select an album or paste a URL to download"

    @Property(str, notify=playbackChanged)
    def currentCoverUrl(self) -> str:
        if self._current_track is not None:
            return self._cover_url_for_track(self._current_track)
        return ""

    @Property(int, notify=positionChanged)
    def positionMs(self) -> int:
        return int(self._player.position())

    @Property(int, notify=positionChanged)
    def durationMs(self) -> int:
        return max(int(self._player.duration()), 0)

    @Property(float, notify=playbackChanged)
    def volume(self) -> float:
        return float(self._audio_output.volume())

    @Slot(float)
    def setVolume(self, value: float) -> None:
        clamped = max(0.0, min(1.0, float(value)))
        self._audio_output.setVolume(clamped)
        self.playbackChanged.emit()

    def _start_track(self, track: LibraryTrack) -> None:
        self._current_track = track
        self._current_audio_badge = _extract_audio_badge(track.path)
        self._lyric_lines = load_lrc_file(track.lrc_path)
        self._active_lyric_index = -1
        self.lyricsChanged.emit()

        self._palette = build_palette_from_track(track.path)
        self.themeChanged.emit()

        self._player.setSource(QUrl.fromLocalFile(str(track.path)))
        self._player.play()
        self.playbackChanged.emit()

    @Slot(str, str)
    def playAlbumFromStart(self, album: str, artist: str) -> None:
        if (
            self._current_track is not None
            and self._current_track.album == album
            and self._current_track.artist == artist
        ):
            self.togglePlayPause()
            return

        album_tracks = self._get_album_tracks(album, artist)
        if not album_tracks:
            return
        tail = self._build_shuffled_tail({t.path for t in album_tracks})
        self._queue = album_tracks + tail
        self._current_queue_index = 0
        self._queue_context_album = (album_tracks[0].artist, album_tracks[0].album)
        self._start_track(album_tracks[0])
        self.queueChanged.emit()

    @Slot(int)
    def playSelectedAlbumTrack(self, index: int) -> None:
        album_tracks = self._get_album_tracks(
            self._selected_album, self._selected_album_artist
        )
        if not (0 <= index < len(album_tracks)):
            return

        target = album_tracks[index]
        if self._current_track is not None and self._current_track.path == target.path:
            self.togglePlayPause()
            return

        tail = self._build_shuffled_tail({t.path for t in album_tracks})
        self._queue = album_tracks + tail
        self._current_queue_index = index
        self._queue_context_album = (target.artist, target.album)
        self._start_track(target)
        self.queueChanged.emit()

    @Slot()
    def togglePlayPause(self) -> None:
        if self.isPlaying:
            self._player.pause()
        elif self._current_track is not None:
            self._player.play()
        elif self._all_tracks:
            self.shuffleLibrary()

    @Slot()
    def nextTrack(self) -> None:
        if (
            not self._queue
            or self._current_queue_index < 0
            or self._current_queue_index + 1 >= len(self._queue)
        ):
            return
        self._current_queue_index += 1
        self._start_track(self._queue[self._current_queue_index])
        self.queueChanged.emit()

    @Slot()
    def previousTrack(self) -> None:
        if self._current_track is None:
            return
        if self._player.position() > 5000 or self._current_queue_index <= 0:
            self.seek(0)
            return
        self._current_queue_index -= 1
        self._start_track(self._queue[self._current_queue_index])
        self.queueChanged.emit()

    @Slot(int)
    def seek(self, position_ms: int) -> None:
        self._player.setPosition(max(0, int(position_ms)))

    def _on_playback_state_changed(self, _state: object) -> None:
        self.playbackChanged.emit()

    def _on_position_changed(self, pos_ms: int) -> None:
        self.positionChanged.emit()
        new_idx = active_line_index(self._lyric_lines, int(pos_ms))
        if new_idx != self._active_lyric_index:
            self._active_lyric_index = new_idx
            self.lyricsChanged.emit()

    def _on_media_status_changed(self, status: QMediaPlayer.MediaStatus) -> None:
        if status == QMediaPlayer.MediaStatus.EndOfMedia:
            self.nextTrack()

    # --- Synced Lyrics ---

    @Property(bool, notify=lyricsChanged)
    def hasLyrics(self) -> bool:
        return len(self._lyric_lines) > 0

    @Property(list, notify=lyricsChanged)
    def lyricLines(self) -> list[str]:
        return [line.text for line in self._lyric_lines]

    @Property(int, notify=lyricsChanged)
    def activeLyricIndex(self) -> int:
        return self._active_lyric_index

    @Slot(int)
    def seekToLyric(self, index: int) -> None:
        if 0 <= index < len(self._lyric_lines):
            target_ms = self._lyric_lines[index].time_ms
            self.seek(target_ms)
            self._active_lyric_index = index
            self.lyricsChanged.emit()

    # --- Background Downloads ---

    @Property(bool, notify=downloadStateChanged)
    def isDownloading(self) -> bool:
        return self._downloading

    @Property(str, notify=downloadStateChanged)
    def downloadStatus(self) -> str:
        return self._download_status

    @Property(float, notify=downloadStateChanged)
    def downloadProgress(self) -> float:
        return self._download_progress

    @Slot(str)
    def downloadUrl(self, url: str) -> None:
        cleaned = url.strip()
        if not cleaned or self._downloading:
            return

        self._downloading = True
        self._download_status = "Starting download..."
        self._download_progress = 0.02
        self.downloadStateChanged.emit()

        thread = QThread(self)
        worker = _DownloadWorker(cleaned, self._config)
        worker.moveToThread(thread)

        thread.started.connect(worker.run)
        worker.progress.connect(self._on_download_progress)
        worker.finished.connect(self._on_download_finished)
        worker.failed.connect(self._on_download_failed)
        worker.finished.connect(thread.quit)
        worker.failed.connect(thread.quit)
        thread.finished.connect(worker.deleteLater)
        thread.finished.connect(thread.deleteLater)

        self._worker_thread = thread
        self._worker = worker
        thread.start()

    def _on_download_progress(self, status: str, progress: float) -> None:
        self._download_status = status
        self._download_progress = progress
        self.downloadStateChanged.emit()

    def _on_download_finished(self, summary: str) -> None:
        self._downloading = False
        self._download_status = summary
        self._download_progress = 1.0
        self.downloadStateChanged.emit()
        self.refreshLibrary()

    def _on_download_failed(self, message: str) -> None:
        self._downloading = False
        self._download_status = f"Error: {message}"
        self._download_progress = 0.0
        self.downloadStateChanged.emit()
