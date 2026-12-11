from __future__ import annotations

from pathlib import Path
from typing import Any

from PySide6.QtCore import Property, QObject, QThread, QUrl, Signal, Slot
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer

from musicshelf.config import MusicShelfConfig, load_config, save_config
from musicshelf.exceptions import MusicShelfError
from musicshelf.gui.lrc import LyricLine, active_line_index, load_lrc_file
from musicshelf.gui.theme import GlassPalette, build_palette_from_track
from musicshelf.library import LibraryIndex, LibraryTrack
from musicshelf.pipeline import PipelineCallbacks, process_songs
from musicshelf.providers import UrlType, get_provider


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
            self.progress.emit(f"Inspeccionando {provider.name}...", 0.05)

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
                    f"Descargado ({done}/{total}): {song.title}",
                    0.1 + 0.55 * (done / total),
                )

            processed = 0

            def on_organized(song: Any, target: Path) -> None:
                nonlocal processed
                processed += 1
                self.progress.emit(
                    f"Organizado: {song.title}",
                    0.65 + 0.35 * (processed / total),
                )

            callbacks = PipelineCallbacks(
                on_download_start=lambda n, name: self.progress.emit(
                    f"Descargando {n} pista(s) desde {name}...", 0.1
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
                f"Listo — Procesadas: {result.processed} | "
                f"Omitidas: {result.skipped} | Errores: {result.failed}"
            )
        except MusicShelfError as exc:
            self.failed.emit(str(exc))
        except Exception as exc:  # noqa: BLE001
            self.failed.emit(f"Error inesperado: {exc}")


class MusicShelfBridge(QObject):
    tracksChanged = Signal()
    playbackChanged = Signal()
    positionChanged = Signal()
    lyricsChanged = Signal()
    downloadStateChanged = Signal()
    configChanged = Signal()
    themeChanged = Signal()

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._config = load_config()
        self._index = LibraryIndex()
        self._tracks: list[LibraryTrack] = []
        self._current_index = -1
        self._search_query = ""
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

    # --- Theme ---

    @Property("QVariantMap", notify=themeChanged)
    def palette(self) -> dict[str, str]:
        return {
            "windowBg": self._palette.window_bg,
            "surface": self._palette.surface,
            "card": self._palette.card,
            "border": self._palette.border,
            "accent": self._palette.accent,
            "accentSoft": self._palette.accent_soft,
            "accentText": self._palette.accent_text,
            "textPrimary": self._palette.text_primary,
            "textMuted": self._palette.text_muted,
        }

    # --- Library ---

    @Property(list, notify=tracksChanged)
    def tracks(self) -> list[dict[str, Any]]:
        return [
            {
                "path": str(t.path),
                "title": t.title,
                "artist": t.artist,
                "album": t.album,
                "trackNumber": t.track_number or 0,
                "year": t.year or 0,
                "duration": t.duration or 0,
                "hasLyrics": t.lrc_path is not None,
            }
            for t in self._tracks
        ]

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
        self._tracks = self._index.list_tracks(query=self._search_query or None)
        self.tracksChanged.emit()

    @Slot(str)
    def setSearchQuery(self, query: str) -> None:
        self._search_query = query.strip()
        self._tracks = self._index.list_tracks(query=self._search_query or None)
        self.tracksChanged.emit()

    # --- Playback ---

    @Property(bool, notify=playbackChanged)
    def isPlaying(self) -> bool:
        return self._player.playbackState() == QMediaPlayer.PlaybackState.PlayingState

    @Property(str, notify=playbackChanged)
    def currentTitle(self) -> str:
        if 0 <= self._current_index < len(self._tracks):
            return self._tracks[self._current_index].title
        return "Sin reproducción"

    @Property(str, notify=playbackChanged)
    def currentArtist(self) -> str:
        if 0 <= self._current_index < len(self._tracks):
            track = self._tracks[self._current_index]
            return f"{track.artist} — {track.album}"
        return "Selecciona una pista o descarga una URL"

    @Property(int, notify=playbackChanged)
    def currentIndex(self) -> int:
        return self._current_index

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

    @Slot(int)
    def playIndex(self, index: int) -> None:
        if not (0 <= index < len(self._tracks)):
            return
        self._current_index = index
        track = self._tracks[index]
        self._lyric_lines = load_lrc_file(track.lrc_path)
        self._active_lyric_index = -1
        self.lyricsChanged.emit()

        self._palette = build_palette_from_track(track.path)
        self.themeChanged.emit()

        self._player.setSource(QUrl.fromLocalFile(str(track.path)))
        self._player.play()
        self.playbackChanged.emit()

    @Slot()
    def togglePlayPause(self) -> None:
        if self.isPlaying:
            self._player.pause()
        elif self._current_index >= 0:
            self._player.play()
        elif self._tracks:
            self.playIndex(0)

    @Slot()
    def nextTrack(self) -> None:
        if not self._tracks:
            return
        next_idx = (self._current_index + 1) % len(self._tracks)
        self.playIndex(next_idx)

    @Slot()
    def previousTrack(self) -> None:
        if not self._tracks:
            return
        prev_idx = (self._current_index - 1) % len(self._tracks)
        self.playIndex(prev_idx)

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

    @Property(list, notify=lyricsChanged)
    def lyricLines(self) -> list[str]:
        return [line.text for line in self._lyric_lines]

    @Property(int, notify=lyricsChanged)
    def activeLyricIndex(self) -> int:
        return self._active_lyric_index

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
        self._download_status = "Iniciando descarga..."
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
