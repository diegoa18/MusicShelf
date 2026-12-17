from __future__ import annotations

from dataclasses import replace

import hashlib
import json
import os
import random
import re
import socket
import threading
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

import mutagen
from PySide6.QtCore import Property, QObject, QThread, QTimer, QUrl, Signal, Slot
from PySide6.QtGui import QDesktopServices

from musicshelf.config import MusicShelfConfig, load_config, save_config
from musicshelf.converter import AudioFormat
from musicshelf.exceptions import MusicShelfError
from musicshelf.gui.covers import CoverImageProvider, get_or_create_cover_file
from musicshelf.gui.equalizer import (
    EQ_LABELS,
    EQ_PRESETS,
    EqualizerState,
    load_eq_state,
    save_eq_state,
)
from musicshelf.gui.player import AudioPlayer
from musicshelf.gui.lrc import LyricLine, active_line_index, load_lrc_file
from musicshelf.gui.session import PlaybackSession, load_session, save_session
from musicshelf.gui.scrobbler import ScrobbleConfig, ScrobbleManager
from musicshelf.gui.theme import GlassPalette, build_palette_from_track, extract_ambient_blobs
from musicshelf.library import LibraryIndex, LibraryTrack
from musicshelf.lyrics import fetch_lyrics, write_lrc_file
from musicshelf.models import Song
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




def _extract_track_number(audio_path: Path, fallback: int | None = None) -> tuple[int, int]:
    """Return (disc_number, track_number) supporting M4A (trkn), MP3 (TRCK), FLAC and filenames."""
    disc = 1
    track = fallback if (fallback and fallback > 0) else 0
    try:
        audio = mutagen.File(audio_path)
        tags = getattr(audio, "tags", None)
        if tags:
            # MP4 / M4A
            if "trkn" in tags and tags["trkn"]:
                raw = tags["trkn"][0]
                if isinstance(raw, tuple) and raw[0]:
                    track = int(raw[0])
            if "disk" in tags and tags["disk"]:
                raw_d = tags["disk"][0]
                if isinstance(raw_d, tuple) and raw_d[0]:
                    disc = int(raw_d[0])
            # FLAC / Vorbis / Opus
            if track <= 0 and "tracknumber" in tags and tags["tracknumber"]:
                m = re.match(r"(\d+)", str(tags["tracknumber"][0]).strip())
                if m:
                    track = int(m.group(1))
            if "discnumber" in tags and tags["discnumber"]:
                m = re.match(r"(\d+)", str(tags["discnumber"][0]).strip())
                if m:
                    disc = int(m.group(1))
            # ID3 / MP3
            if track <= 0 and "TRCK" in tags:
                m = re.match(r"(\d+)", str(tags["TRCK"]).strip())
                if m:
                    track = int(m.group(1))
            if "TPOS" in tags:
                m = re.match(r"(\d+)", str(tags["TPOS"]).strip())
                if m:
                    disc = int(m.group(1))
    except Exception:  # noqa: BLE001
        pass

    if track <= 0:
        m = re.match(r"^(\d{1,3})[\s._-]+", audio_path.name)
        if m:
            track = int(m.group(1))

    return (disc, track if track > 0 else 9999)



def _get_track_order_path() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME")
    base = Path(xdg).expanduser() if xdg else Path.home() / ".local" / "state"
    return base / "musicshelf" / "track_order.json"


def _norm_key(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", value.lower())


def _load_track_order_cache() -> dict[str, dict[str, int]]:
    path = _get_track_order_path()
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _save_track_order_cache(cache: dict[str, dict[str, int]]) -> None:
    path = _get_track_order_path()
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(cache, indent=2), encoding="utf-8")
    except OSError:
        pass


def _fetch_itunes_album_order(artist: str, album: str) -> dict[str, int]:
    """Query iTunes Search API for official track numbers of an album."""
    term = f"{artist} {album}".strip()
    if not term:
        return {}
    params = urllib.parse.urlencode(
        {"term": term, "entity": "song", "limit": "50"}
    )
    url = f"https://itunes.apple.com/search?{params}"
    req = urllib.request.Request(url, headers={"User-Agent": "MusicShelf/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        return {}

    target_album = _norm_key(album)
    target_artist = _norm_key(artist)
    mapping: dict[str, int] = {}
    for item in payload.get("results", []):
        if not isinstance(item, dict):
            continue
        col = _norm_key(str(item.get("collectionName", "")))
        art = _norm_key(str(item.get("artistName", "")))
        t_name = str(item.get("trackName", ""))
        t_num = item.get("trackNumber")
        d_num = item.get("discNumber") or 1
        if not t_name or not isinstance(t_num, int) or t_num <= 0:
            continue
        # Match album name loosely (handles remastered suffixes) and artist
        album_match = (
            target_album in col or col in target_album
            if (target_album and col)
            else False
        )
        artist_match = (
            target_artist in art or art in target_artist
            if (target_artist and art)
            else True
        )
        if album_match and artist_match:
            key = _norm_key(t_name)
            score = int(d_num) * 1000 + int(t_num)
            if key not in mapping:
                mapping[key] = score
    return mapping


class _SmartRefreshWorker(QObject):
    finished = Signal(dict)

    def __init__(
        self,
        albums: list[tuple[str, str]],
        existing_cache: dict[str, dict[str, int]],
    ) -> None:
        super().__init__()
        self._albums = albums
        self._cache = dict(existing_cache)

    @Slot()
    def run(self) -> None:
        updated = False
        for artist, album in self._albums:
            album_key = f"{_norm_key(artist)}::{_norm_key(album)}"
            if album_key in self._cache and self._cache[album_key]:
                continue
            found = _fetch_itunes_album_order(artist, album)
            if found:
                self._cache[album_key] = found
                updated = True
        if updated:
            _save_track_order_cache(self._cache)
        self.finished.emit(self._cache)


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


class _LyricsFetchWorker(QObject):
    finished = Signal(str, bool, str)

    def __init__(self, track: LibraryTrack) -> None:
        super().__init__()
        self._track = track

    @Slot()
    def run(self) -> None:
        song = Song(
            title=self._track.title,
            artist=self._track.artist,
            album=self._track.album,
            duration=self._track.duration,
        )
        synced, _plain = fetch_lyrics(song)
        if not synced:
            self.finished.emit(str(self._track.path), False, "No synced lyrics found")
            return
        try:
            lrc_path = write_lrc_file(self._track.path, synced)
            self.finished.emit(str(self._track.path), True, str(lrc_path))
        except OSError as exc:
            self.finished.emit(str(self._track.path), False, f"Failed to save .lrc: {exc}")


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
    connectivityChanged = Signal()
    scrobbleChanged = Signal()
    refreshingChanged = Signal()
    eqChanged = Signal()
    favoritesChanged = Signal()
    playlistsChanged = Signal()
    statsChanged = Signal()
    maintenanceChanged = Signal()
    _batchProgress = Signal(bool, int, int, int, str)
    _connectivityResult = Signal(bool)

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
        self._track_order_cache: dict[str, dict[str, int]] = _load_track_order_cache()
        self._is_refreshing = False
        self._refresh_thread: QThread | None = None
        self._refresh_worker: _SmartRefreshWorker | None = None
        self._albums: list[dict[str, Any]] = []
        self._queue: list[LibraryTrack] = []
        self._current_track: LibraryTrack | None = None
        self._current_audio_badge = ""
        self._current_queue_index = -1
        self._queue_context_album: tuple[str, str] | None = None
        self._repeat_mode = "off"  # "off" | "queue" | "track"
        self._pending_seek_ms: int | None = None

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
        self._favorite_paths: set[str] = set()
        self._playlists: list[dict[str, Any]] = []
        self._selected_playlist_id: int = -1
        self._selected_playlist_name: str = ""
        self._collection_tracks: list[dict[str, Any]] = []
        self._search_results: list[dict[str, Any]] = []
        self._stats_days: int = 30
        self._audit_summary: dict[str, Any] = {
            "ran": False, "corrupted": 0, "misplaced": 0,
            "missingLyrics": 0, "issues": [], "message": "",
        }
        self._lyrics_batch: dict[str, Any] = {
            "running": False, "current": 0, "total": 0,
            "found": 0, "message": "",
        }
        self._batchProgress.connect(self._on_batch_progress)
        self._listening_stats: dict[str, Any] = {
            "totalPlays": 0, "uniqueTracks": 0,
            "topArtists": [], "topAlbums": [], "topTracks": [],
        }

        self._palette = GlassPalette()
        self._lyric_lines: list[LyricLine] = []
        self._active_lyric_index = -1

        self._is_online = True
        self._scrobbler = ScrobbleManager()
        self._track_scrobbled = False
        self._fetching_lyrics = False
        self._lyrics_thread: QThread | None = None
        self._lyrics_worker: _LyricsFetchWorker | None = None

        self._downloading = False
        self._download_status = ""
        self._download_progress = 0.0
        self._worker_thread: QThread | None = None
        self._worker: _DownloadWorker | None = None

        self._eq_state: EqualizerState = load_eq_state()
        self._eq_save_timer = QTimer(self)
        self._eq_save_timer.setSingleShot(True)
        self._eq_save_timer.setInterval(250)
        self._eq_save_timer.timeout.connect(lambda: save_eq_state(self._eq_state))
        self._player = AudioPlayer(self)
        self._player.set_volume(0.85)
        self._player.apply_equalizer(self._eq_state)

        self._player.playbackStateChanged.connect(self._on_playback_state_changed)
        self._player.positionChanged.connect(self._on_position_changed)
        self._player.durationChanged.connect(lambda _: self.positionChanged.emit())
        self._player.mediaLoaded.connect(self._on_media_loaded)
        self._player.endOfMedia.connect(self._on_end_of_media)
        self._player.gaplessAdvanced.connect(self._on_gapless_advanced)
        self._replaygain_mode = "off"
        self._gapless_enabled = True

        self.refreshLibrary()
        self._restore_session()
        self._connectivityResult.connect(self._apply_connectivity)
        self._net_timer = QTimer(self)
        self._net_timer.setInterval(15000)
        self._net_timer.timeout.connect(self._check_connectivity_async)
        self._net_timer.start()
        self._check_connectivity_async()

    def _cover_url_for_track(self, track: LibraryTrack) -> str:
        cached_path = get_or_create_cover_file(track.path)
        key = hashlib.md5(str(track.path).encode()).hexdigest()
        return self._cover_provider.register_cover(key, cached_path)

    def _serialize_track(self, t: LibraryTrack, idx: int) -> dict[str, Any]:
        resolved_track = self._resolved_track_order(t)[1]
        return {
            "index": idx,
            "path": str(t.path),
            "title": t.title,
            "artist": t.artist,
            "album": t.album,
            "trackNumber": resolved_track if resolved_track < 9999 else (idx + 1),
            "year": t.year or 0,
            "duration": t.duration or 0,
            "hasLyrics": t.lrc_path is not None,
            "isFavorite": str(t.path) in self._favorite_paths,
            "coverUrl": self._cover_url_for_track(t),
        }

    def _build_shuffled_tail(self, exclude_paths: set[Path]) -> list[LibraryTrack]:
        tail = [t for t in self._all_tracks if t.path not in exclude_paths]
        random.shuffle(tail)
        return tail

    def _resolved_track_order(self, track: LibraryTrack) -> tuple[int, int]:
        album_key = f"{_norm_key(track.artist)}::{_norm_key(track.album)}"
        cached = self._track_order_cache.get(album_key)
        if cached:
            t_key = _norm_key(track.title)
            if t_key in cached:
                val = cached[t_key]
                return (val // 1000, val % 1000)
            for k, val in cached.items():
                if k and (k in t_key or t_key in k):
                    return (val // 1000, val % 1000)
        return _extract_track_number(track.path, track.track_number)

    def _get_album_tracks(self, album: str, artist: str) -> list[LibraryTrack]:
        items = [
            t
            for t in self._all_tracks
            if t.album == album and (not artist or t.artist == artist)
        ]
        items.sort(
            key=lambda t: (
                self._resolved_track_order(t),
                t.path.name.lower(),
                t.title.lower(),
            )
        )
        return items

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

        if self._view_mode == "favorites":
            fav_items = self._index.list_favorites()
            if self._search_query:
                q = self._search_query.lower()
                fav_items = [
                    t for t in fav_items
                    if q in t.title.lower() or q in t.artist.lower() or q in t.album.lower()
                ]
            self._collection_tracks = [
                self._serialize_track(t, i) for i, t in enumerate(fav_items)
            ]
        elif self._view_mode == "playlist" and self._selected_playlist_id > 0:
            pl_items = self._index.list_playlist_tracks(self._selected_playlist_id)
            if self._search_query:
                q = self._search_query.lower()
                pl_items = [
                    t for t in pl_items
                    if q in t.title.lower() or q in t.artist.lower() or q in t.album.lower()
                ]
            self._collection_tracks = [
                self._serialize_track(t, i) for i, t in enumerate(pl_items)
            ]
        else:
            self._collection_tracks = []

        if len(self._search_query.strip()) >= 2:
            matched = self._index.search_tracks(self._search_query, limit=12)
            self._search_results = [
                self._serialize_track(t, i) for i, t in enumerate(matched)
            ]
        else:
            self._search_results = []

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
            "blob1": self._palette.blob1,
            "blob2": self._palette.blob2,
            "blob3": self._palette.blob3,
            "blob4": self._palette.blob4,
            "blob5": self._palette.blob5,
            "blob6": self._palette.blob6,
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

    @Property(str, notify=configChanged)
    def downloadFormat(self) -> str:
        return self._config.format.value

    @Property(bool, notify=configChanged)
    def downloadOverwrite(self) -> bool:
        return self._config.overwrite

    @Property(bool, notify=configChanged)
    def downloadLyrics(self) -> bool:
        return self._config.lyrics

    @Property(list, constant=True)
    def availableFormats(self) -> list[str]:
        return [f.value for f in AudioFormat]

    @Slot(str, bool, bool)
    def saveGeneralSettings(self, fmt: str, overwrite: bool, lyrics: bool) -> None:
        try:
            parsed_fmt = AudioFormat(fmt.lower())
        except ValueError:
            parsed_fmt = self._config.format
        self._config.format = parsed_fmt
        self._config.overwrite = bool(overwrite)
        self._config.lyrics = bool(lyrics)
        save_config(self._config)
        self.configChanged.emit()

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
        self._favorite_paths = self._index.list_favorite_paths()
        self._playlists = self._index.list_playlists()
        self._rebuild_albums_and_views()
        self.tracksChanged.emit()
        self.favoritesChanged.emit()
        self.playlistsChanged.emit()
        self.viewChanged.emit()

    @Property(bool, notify=refreshingChanged)
    def isRefreshing(self) -> bool:
        return self._is_refreshing

    @Slot()
    def smartRefresh(self) -> None:
        if self._is_refreshing:
            return
        self.refreshLibrary()
        if not self._is_online or not self._all_tracks:
            return

        unique_albums = sorted({(t.artist, t.album) for t in self._all_tracks})
        self._is_refreshing = True
        self.refreshingChanged.emit()

        thread = QThread(self)
        worker = _SmartRefreshWorker(unique_albums, self._track_order_cache)
        worker.moveToThread(thread)

        thread.started.connect(worker.run)
        worker.finished.connect(self._on_smart_refresh_done)
        worker.finished.connect(thread.quit)
        thread.finished.connect(worker.deleteLater)
        thread.finished.connect(thread.deleteLater)

        self._refresh_thread = thread
        self._refresh_worker = worker
        thread.start()

    def _on_smart_refresh_done(self, updated_cache: dict[str, dict[str, int]]) -> None:
        self._track_order_cache = updated_cache
        self._is_refreshing = False
        self._rebuild_albums_and_views()
        self.refreshingChanged.emit()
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
        if not self._queue:
            return []
        result: list[dict[str, Any]] = []
        for idx, t in enumerate(self._queue):
            result.append(
                {
                    "queueIndex": idx,
                    "path": str(t.path),
                    "title": t.title,
                    "artist": t.artist,
                    "album": t.album,
                    "duration": t.duration,
                    "hasLyrics": t.lrc_path is not None,
                    "isFavorite": str(t.path) in self._favorite_paths,
                    "coverUrl": self._cover_url_for_track(t),
                    "isCurrent": idx == self._current_queue_index,
                    "isPast": idx < self._current_queue_index,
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
        if not (0 <= queue_index < len(self._queue)):
            return
        if queue_index == self._current_queue_index:
            return
        self._queue.pop(queue_index)
        if queue_index < self._current_queue_index:
            self._current_queue_index -= 1
        self._sync_gapless_next()
        self.queueChanged.emit()
    @Slot(int, int)
    def moveQueueItem(self, from_index: int, to_index: int) -> None:
        n = len(self._queue)
        if not (0 <= from_index < n and 0 <= to_index < n) or from_index == to_index:
            return
        item = self._queue.pop(from_index)
        self._queue.insert(to_index, item)
        if from_index == self._current_queue_index:
            self._current_queue_index = to_index
        elif from_index < self._current_queue_index <= to_index:
            self._current_queue_index -= 1
        elif to_index <= self._current_queue_index < from_index:
            self._current_queue_index += 1
        self._sync_gapless_next()
        self.queueChanged.emit()
    @Slot()
    def clearUpcomingQueue(self) -> None:
        if self._current_queue_index < 0 or self._current_queue_index + 1 >= len(self._queue):
            return
        self._queue = self._queue[: self._current_queue_index + 1]
        self._sync_gapless_next()
        self.queueChanged.emit()

    # --- Favorites & Local Playlists ---

    @Property(bool, notify=favoritesChanged)
    def isCurrentFavorite(self) -> bool:
        if self._current_track is None:
            return False
        return str(self._current_track.path) in self._favorite_paths

    @Property(int, notify=favoritesChanged)
    def favoritesCount(self) -> int:
        return len(self._favorite_paths)

    @Property(list, notify=playlistsChanged)
    def playlists(self) -> list[dict[str, Any]]:
        return self._playlists

    @Property(int, notify=viewChanged)
    def selectedPlaylistId(self) -> int:
        return self._selected_playlist_id

    @Property(str, notify=viewChanged)
    def selectedPlaylistName(self) -> str:
        return self._selected_playlist_name

    @Property(list, notify=tracksChanged)
    def collectionTracks(self) -> list[dict[str, Any]]:
        return self._collection_tracks

    @Slot()
    def toggleCurrentFavorite(self) -> None:
        if self._current_track is None:
            return
        self.toggleFavorite(str(self._current_track.path))

    @Slot(str)
    def toggleFavorite(self, track_path: str) -> None:
        if not track_path:
            return
        added = self._index.toggle_favorite(track_path)
        if added:
            self._favorite_paths.add(track_path)
        else:
            self._favorite_paths.discard(track_path)
        self._rebuild_albums_and_views()
        self.favoritesChanged.emit()
        self.tracksChanged.emit()
        self.queueChanged.emit()

    @Slot()
    def openFavoritesView(self) -> None:
        self._view_mode = "favorites"
        self._selected_artist = ""
        self._selected_album = ""
        self._selected_album_artist = ""
        self._selected_playlist_id = -1
        self._selected_playlist_name = ""
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()

    @Slot(str)
    def createPlaylist(self, name: str) -> None:
        pl_id = self._index.create_playlist(name)
        if pl_id is None:
            return
        self._playlists = self._index.list_playlists()
        self.playlistsChanged.emit()

    @Slot(int)
    def deletePlaylist(self, playlist_id: int) -> None:
        self._index.delete_playlist(playlist_id)
        self._playlists = self._index.list_playlists()
        self.playlistsChanged.emit()
        if self._view_mode == "playlist" and self._selected_playlist_id == playlist_id:
            self.showAllAlbums()

    @Slot(int, str)
    def addTrackToPlaylist(self, playlist_id: int, track_path: str) -> None:
        if not track_path or playlist_id <= 0:
            return
        self._index.add_to_playlist(playlist_id, track_path)
        self._playlists = self._index.list_playlists()
        if self._view_mode == "playlist" and self._selected_playlist_id == playlist_id:
            self._rebuild_albums_and_views()
            self.tracksChanged.emit()
        self.playlistsChanged.emit()

    @Slot(int, str)
    def removeTrackFromPlaylist(self, playlist_id: int, track_path: str) -> None:
        if not track_path or playlist_id <= 0:
            return
        self._index.remove_from_playlist(playlist_id, track_path)
        self._playlists = self._index.list_playlists()
        if self._view_mode == "playlist" and self._selected_playlist_id == playlist_id:
            self._rebuild_albums_and_views()
            self.tracksChanged.emit()
        self.playlistsChanged.emit()

    @Slot(int, int, int)
    def movePlaylistTrack(
        self, playlist_id: int, from_index: int, to_index: int
    ) -> None:
        if playlist_id <= 0 or from_index == to_index:
            return
        self._index.move_playlist_track(playlist_id, from_index, to_index)
        if self._view_mode == "playlist" and self._selected_playlist_id == playlist_id:
            self._rebuild_albums_and_views()
            self.tracksChanged.emit()


    def _tracks_for_album(self, artist: str, album: str) -> list[LibraryTrack]:
        return [
            t
            for t in self._all_tracks
            if t.album == album
            and (t.artist == artist or getattr(t, "album_artist", "") == artist)
        ]

    @Slot(int, str, str)
    def addAlbumToPlaylist(self, playlist_id: int, artist: str, album: str) -> None:
        if playlist_id <= 0:
            return
        tracks = self._tracks_for_album(artist, album)
        if not tracks:
            return
        self._index.add_many_to_playlist(playlist_id, [t.path for t in tracks])
        self._playlists = self._index.list_playlists()
        if self._view_mode == "playlist" and self._selected_playlist_id == playlist_id:
            self._rebuild_albums_and_views()
            self.tracksChanged.emit()
        self.playlistsChanged.emit()

    @Slot(str, str)
    def createPlaylistAndAddTrack(self, name: str, track_path: str) -> None:
        pl_id = self._index.create_playlist(name)
        if pl_id is None:
            return
        if track_path:
            self._index.add_to_playlist(pl_id, track_path)
        self._playlists = self._index.list_playlists()
        if self._view_mode == "playlist" and self._selected_playlist_id == pl_id:
            self._rebuild_albums_and_views()
            self.tracksChanged.emit()
        self.playlistsChanged.emit()

    @Slot(str, str, str)
    def createPlaylistAndAddAlbum(self, name: str, artist: str, album: str) -> None:
        pl_id = self._index.create_playlist(name)
        if pl_id is None:
            return
        tracks = self._tracks_for_album(artist, album)
        if tracks:
            self._index.add_many_to_playlist(pl_id, [t.path for t in tracks])
        self._playlists = self._index.list_playlists()
        if self._view_mode == "playlist" and self._selected_playlist_id == pl_id:
            self._rebuild_albums_and_views()
            self.tracksChanged.emit()
        self.playlistsChanged.emit()

    @Slot(int)
    def openPlaylistView(self, playlist_id: int) -> None:
        match = next((pl for pl in self._playlists if pl["id"] == playlist_id), None)
        if match is None:
            return
        self._view_mode = "playlist"
        self._selected_playlist_id = int(playlist_id)
        self._selected_playlist_name = str(match["name"])
        self._selected_artist = ""
        self._selected_album = ""
        self._selected_album_artist = ""
        self._rebuild_albums_and_views()
        self.viewChanged.emit()
        self.tracksChanged.emit()

    def _current_collection_library_tracks(self) -> list[LibraryTrack]:
        if self._view_mode == "favorites":
            return self._index.list_favorites()
        if self._view_mode == "playlist" and self._selected_playlist_id > 0:
            return self._index.list_playlist_tracks(self._selected_playlist_id)
        return []

    @Slot(int)
    def playCollectionTrack(self, index: int) -> None:
        items = self._current_collection_library_tracks()
        if not (0 <= index < len(items)):
            return
        target = items[index]
        if self._current_track is not None and self._current_track.path == target.path:
            self.togglePlayPause()
            return
        self._queue = list(items)
        self._current_queue_index = index
        self._queue_context_album = None
        self._start_track(target)
        self.queueChanged.emit()

    @Slot()
    def playCollectionFromStart(self) -> None:
        self.playCollectionTrack(0)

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
        return self._player.is_playing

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

    @Property(str, notify=playbackChanged)
    def currentCoverFileUri(self) -> str:
        if self._current_track is not None:
            cached = get_or_create_cover_file(self._current_track.path)
            if cached is not None and cached.exists():
                return cached.as_uri()
        return ""

    @Property(int, notify=positionChanged)
    def positionMs(self) -> int:
        return self._player.position_ms

    @Property(int, notify=positionChanged)
    def durationMs(self) -> int:
        return self._player.duration_ms

    @Property(str, notify=playbackChanged)
    def repeatMode(self) -> str:
        return self._repeat_mode

    @Slot()
    def cycleRepeatMode(self) -> None:
        order = ("off", "queue", "track")
        idx = order.index(self._repeat_mode) if self._repeat_mode in order else 0
        self._repeat_mode = order[(idx + 1) % len(order)]
        self._sync_gapless_next()
        self.favoritesChanged.emit()
        self.playbackChanged.emit()

    @Slot(str)
    def setRepeatMode(self, mode: str) -> None:
        if mode in {"off", "queue", "track"} and self._repeat_mode != mode:
            self._repeat_mode = mode
            self.playbackChanged.emit()

    @Slot()
    def saveSession(self) -> None:
        session = PlaybackSession(
            track_path=str(self._current_track.path) if self._current_track else "",
            position_ms=self._player.position_ms,
            volume=self._player.volume,
            repeat_mode=self._repeat_mode,
            queue_paths=[],
            queue_index=-1,
            replaygain_mode=self._replaygain_mode,
            gapless=self._gapless_enabled,
        )
        save_session(session)
        self._player.shutdown()

    def _restore_session(self) -> None:
        session = load_session()
        self._player.set_volume(session.volume)
        self._repeat_mode = session.repeat_mode
        self._replaygain_mode = session.replaygain_mode
        self._gapless_enabled = session.gapless
        self._player.set_replaygain(self._replaygain_mode)
        self._player.set_gapless(self._gapless_enabled)

        by_path = {str(t.path): t for t in self._all_tracks}
        restored_queue = [by_path[p] for p in session.queue_paths if p in by_path]

        target_track = by_path.get(session.track_path)
        if target_track is None:
            self.playbackChanged.emit()
            return

        if restored_queue:
            self._queue = restored_queue
            if 0 <= session.queue_index < len(restored_queue) and restored_queue[session.queue_index].path == target_track.path:
                self._current_queue_index = session.queue_index
            else:
                self._current_queue_index = next(
                    (i for i, t in enumerate(restored_queue) if t.path == target_track.path),
                    0,
                )
        else:
            self._queue = [target_track]
            self._current_queue_index = 0

        self._current_track = target_track
        self._current_audio_badge = _extract_audio_badge(target_track.path)
        self._lyric_lines = load_lrc_file(target_track.lrc_path)
        self._active_lyric_index = active_line_index(self._lyric_lines, session.position_ms)
        self._palette = build_palette_from_track(target_track.path)
        b1, b2, b3, b4, b5, b6 = extract_ambient_blobs(target_track.path)
        self._palette = replace(self._palette, blob1=b1, blob2=b2, blob3=b3, blob4=b4, blob5=b5, blob6=b6)
        self._pending_seek_ms = session.position_ms

        self._player.set_source(target_track.path, autoplay=False)
        self.lyricsChanged.emit()
        self.themeChanged.emit()
        self.queueChanged.emit()
        self.playbackChanged.emit()

    @Property(float, notify=playbackChanged)
    def volume(self) -> float:
        return self._player.volume

    @Slot(float)
    def setVolume(self, value: float) -> None:
        clamped = max(0.0, min(1.0, float(value)))
        self._player.set_volume(clamped)
        self.playbackChanged.emit()

    def _sync_gapless_next(self) -> None:
        if not self._gapless_enabled or self._current_track is None:
            self._player.preload_next(None)
            return
        if self._repeat_mode == "track":
            self._player.preload_next(self._current_track.path)
            return
        if self._queue and 0 <= self._current_queue_index + 1 < len(self._queue):
            self._player.preload_next(self._queue[self._current_queue_index + 1].path)
            return
        if self._repeat_mode == "queue" and self._queue:
            self._player.preload_next(self._queue[0].path)
            return
        self._player.preload_next(None)

    def _on_gapless_advanced(self, new_path: str) -> None:
        if self._repeat_mode == "track":
            self._track_scrobbled = False
            self._active_lyric_index = -1
            self.lyricsChanged.emit()
            self._sync_gapless_next()
            return

        next_idx = self._current_queue_index + 1
        if next_idx >= len(self._queue) and self._repeat_mode == "queue" and self._queue:
            next_idx = 0
        if not (0 <= next_idx < len(self._queue)):
            return

        track = self._queue[next_idx]
        if str(track.path) != new_path:
            return

        self._current_queue_index = next_idx
        self._current_track = track
        self._track_scrobbled = False
        self._current_audio_badge = _extract_audio_badge(track.path)
        self._lyric_lines = load_lrc_file(track.lrc_path)
        self._active_lyric_index = -1
        self.lyricsChanged.emit()

        self._palette = build_palette_from_track(track.path)
        b1, b2, b3, b4, b5, b6 = extract_ambient_blobs(track.path)
        self._palette = replace(self._palette, blob1=b1, blob2=b2, blob3=b3, blob4=b4, blob5=b5, blob6=b6)
        self.themeChanged.emit()
        self.queueChanged.emit()
        self.playbackChanged.emit()
        self._record_track_play(track)
        self._sync_gapless_next()

    def _start_track(self, track: LibraryTrack) -> None:
        self._current_track = track
        self._track_scrobbled = False
        self._current_audio_badge = _extract_audio_badge(track.path)
        self._lyric_lines = load_lrc_file(track.lrc_path)
        self._active_lyric_index = -1
        self.lyricsChanged.emit()

        self._palette = build_palette_from_track(track.path)
        b1, b2, b3, b4, b5, b6 = extract_ambient_blobs(track.path)
        self._palette = replace(self._palette, blob1=b1, blob2=b2, blob3=b3, blob4=b4, blob5=b5, blob6=b6)
        self.themeChanged.emit()

        self._player.set_source(track.path, autoplay=True)
        self._record_track_play(track)
        self._sync_gapless_next()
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
        if self._player.position_ms > 5000 or self._current_queue_index <= 0:
            self.seek(0)
            return
        self._current_queue_index -= 1
        self._start_track(self._queue[self._current_queue_index])
        self.queueChanged.emit()

    @Slot(int)
    def seek(self, position_ms: int) -> None:
        self._player.seek(position_ms)

    def _on_playback_state_changed(self) -> None:
        self.playbackChanged.emit()

    def _on_position_changed(self, pos_ms: int) -> None:
        self.positionChanged.emit()
        new_idx = active_line_index(self._lyric_lines, int(pos_ms))
        if new_idx != self._active_lyric_index:
            self._active_lyric_index = new_idx
            self.lyricsChanged.emit()

        if (
            not self._track_scrobbled
            and self._current_track is not None
            and self.isPlaying
        ):
            dur_ms = self._player.duration_ms
            if dur_ms >= 30000:
                threshold_ms = min(dur_ms // 2, 240000)
                if pos_ms >= threshold_ms:
                    self._track_scrobbled = True
                    enqueued = self._scrobbler.enqueue(
                        self._current_track.artist,
                        self._current_track.title,
                        self._current_track.album,
                        dur_ms // 1000,
                    )
                    if enqueued:
                        self.scrobbleChanged.emit()
                        self._scrobbler.flush_async(
                            self._is_online,
                            on_done=lambda: self.scrobbleChanged.emit(),
                        )

    def _on_media_loaded(self) -> None:
        if self._pending_seek_ms is not None:
            seek_ms = self._pending_seek_ms
            self._pending_seek_ms = None
            if seek_ms > 0:
                self._player.seek(seek_ms)
                self.positionChanged.emit()

    def _on_end_of_media(self) -> None:
        if self._repeat_mode == "track":
            if self._current_track is not None:
                self._player.set_source(self._current_track.path, autoplay=True)
            return
        if (
            self._repeat_mode == "queue"
            and self._queue
            and self._current_queue_index + 1 >= len(self._queue)
        ):
            self._current_queue_index = 0
            self._start_track(self._queue[0])
            self.queueChanged.emit()
            return
        self.nextTrack()

    # --- Equalizer (10-band real-time DSP via libmpv) ---

    @Property(bool, constant=True)
    def eqSupported(self) -> bool:
        return self._player.eq_supported

    @Property(bool, notify=eqChanged)
    def eqEnabled(self) -> bool:
        return self._eq_state.enabled

    @Property(str, notify=eqChanged)
    def eqPreset(self) -> str:
        return self._eq_state.preset

    @Property(float, notify=eqChanged)
    def eqPreamp(self) -> float:
        return self._eq_state.preamp_db

    @Property(list, notify=eqChanged)
    def eqGains(self) -> list[float]:
        return list(self._eq_state.gains)

    @Property(list, constant=True)
    def eqBandLabels(self) -> list[str]:
        return list(EQ_LABELS)

    @Property(list, notify=eqChanged)
    def eqPresets(self) -> list[str]:
        return list(EQ_PRESETS.keys()) + list(self._eq_state.custom_presets.keys())

    @Property(list, notify=eqChanged)
    def eqCustomPresets(self) -> list[str]:
        return list(self._eq_state.custom_presets.keys())

    @Property(str, notify=eqChanged)
    def replaygainMode(self) -> str:
        return self._replaygain_mode

    @Slot(str)
    def setReplaygainMode(self, mode: str) -> None:
        if mode not in {"off", "track", "album"} or self._replaygain_mode == mode:
            return
        self._replaygain_mode = mode
        self._player.set_replaygain(mode)
        self.eqChanged.emit()

    @Property(bool, notify=eqChanged)
    def gaplessEnabled(self) -> bool:
        return self._gapless_enabled

    @Slot(bool)
    def setGaplessEnabled(self, enabled: bool) -> None:
        val = bool(enabled)
        if self._gapless_enabled == val:
            return
        self._gapless_enabled = val
        self._player.set_gapless(val)
        self._sync_gapless_next()
        self.eqChanged.emit()

    def _commit_eq(self) -> None:
        self._player.apply_equalizer(self._eq_state)
        self._eq_save_timer.start()
        self.eqChanged.emit()

    @Slot(bool)
    def setEqEnabled(self, enabled: bool) -> None:
        if self._eq_state.enabled == bool(enabled):
            return
        self._eq_state.enabled = bool(enabled)
        self._commit_eq()

    @Slot(int, float)
    def setEqBand(self, index: int, gain_db: float) -> None:
        if not (0 <= index < len(self._eq_state.gains)):
            return
        clamped = round(max(-12.0, min(12.0, float(gain_db))), 1)
        if self._eq_state.gains[index] == clamped:
            return
        self._eq_state.gains[index] = clamped
        self._eq_state.preset = "Custom"
        if not self._eq_state.enabled:
            self._eq_state.enabled = True
        self._commit_eq()

    @Slot(float)
    def setEqPreamp(self, preamp_db: float) -> None:
        clamped = round(max(-12.0, min(12.0, float(preamp_db))), 1)
        if self._eq_state.preamp_db == clamped:
            return
        self._eq_state.preamp_db = clamped
        self._commit_eq()

    @Slot(str)
    def applyEqPreset(self, name: str) -> None:
        gains = EQ_PRESETS.get(name) or self._eq_state.custom_presets.get(name)
        if gains is None:
            return
        self._eq_state.gains = list(gains)
        self._eq_state.preset = name
        if name != "Flat":
            self._eq_state.enabled = True
        self._commit_eq()

    @Slot(str)
    def saveCustomEqPreset(self, name: str) -> None:
        cleaned = name.strip()
        if not cleaned or cleaned in EQ_PRESETS:
            return
        self._eq_state.custom_presets[cleaned] = list(self._eq_state.gains)
        self._eq_state.preset = cleaned
        self._commit_eq()

    @Slot(str)
    def deleteCustomEqPreset(self, name: str) -> None:
        if name in self._eq_state.custom_presets:
            del self._eq_state.custom_presets[name]
            if self._eq_state.preset == name:
                self._eq_state.preset = "Custom"
            self._commit_eq()

    @Slot()
    def resetEq(self) -> None:
        self._eq_state.gains = [0.0] * len(self._eq_state.gains)
        self._eq_state.preamp_db = 0.0
        self._eq_state.preset = "Flat"
        self._commit_eq()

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

    @Property(bool, notify=connectivityChanged)
    def isOnline(self) -> bool:
        return self._is_online

    def _check_connectivity_async(self) -> None:
        def _probe() -> None:
            online = False
            for host, port in (("1.1.1.1", 53), ("8.8.8.8", 53)):
                try:
                    with socket.create_connection((host, port), timeout=1.5):
                        online = True
                        break
                except OSError:
                    continue
            self._connectivityResult.emit(online)

        threading.Thread(target=_probe, daemon=True).start()

    def _apply_connectivity(self, online: bool) -> None:
        if self._is_online != online:
            self._is_online = online
            self.connectivityChanged.emit()
        if online:
            self._scrobbler.flush_async(
                True, on_done=lambda: self.scrobbleChanged.emit()
            )

    # --- Scrobbling Settings ---

    @Property("QVariantMap", notify=scrobbleChanged)
    def scrobbleSettings(self) -> dict[str, Any]:
        c = self._scrobbler.config
        return {
            "listenbrainzEnabled": c.listenbrainz_enabled,
            "listenbrainzToken": c.listenbrainz_token,
            "lastfmEnabled": c.lastfm_enabled,
            "lastfmApiKey": c.lastfm_api_key,
            "lastfmApiSecret": c.lastfm_api_secret,
            "lastfmSessionKey": c.lastfm_session_key,
            "pendingCount": self._scrobbler.pending_count(),
        }

    @Slot(bool, str, bool, str, str, str)
    def saveScrobbleSettings(
        self,
        lb_enabled: bool,
        lb_token: str,
        lfm_enabled: bool,
        lfm_api_key: str,
        lfm_api_secret: str,
        lfm_session_key: str,
    ) -> None:
        self._scrobbler.update_config(
            ScrobbleConfig(
                listenbrainz_enabled=lb_enabled,
                listenbrainz_token=lb_token,
                lastfm_enabled=lfm_enabled,
                lastfm_api_key=lfm_api_key,
                lastfm_api_secret=lfm_api_secret,
                lastfm_session_key=lfm_session_key,
            )
        )
        self.scrobbleChanged.emit()
        self.syncScrobblesNow()

    @Slot()
    def syncScrobblesNow(self) -> None:
        self._scrobbler.flush_async(
            self._is_online, on_done=lambda: self.scrobbleChanged.emit()
        )

    @Property(bool, notify=lyricsChanged)
    def isFetchingLyrics(self) -> bool:
        return self._fetching_lyrics

    @Slot()
    def fetchCurrentLyrics(self) -> None:
        if (
            self._current_track is None
            or not self._is_online
            or self._fetching_lyrics
            or len(self._lyric_lines) > 0
        ):
            return

        self._fetching_lyrics = True
        self.lyricsChanged.emit()

        thread = QThread(self)
        worker = _LyricsFetchWorker(self._current_track)
        worker.moveToThread(thread)

        thread.started.connect(worker.run)
        worker.finished.connect(self._on_lyrics_fetched)
        worker.finished.connect(thread.quit)
        thread.finished.connect(worker.deleteLater)
        thread.finished.connect(thread.deleteLater)

        self._lyrics_thread = thread
        self._lyrics_worker = worker
        thread.start()

    def _on_lyrics_fetched(self, track_path: str, found: bool, info: str) -> None:
        self._fetching_lyrics = False
        if found:
            lrc_file = Path(info)
            if self._current_track is not None and str(self._current_track.path) == track_path:
                self._lyric_lines = load_lrc_file(lrc_file)
                self._active_lyric_index = active_line_index(
                    self._lyric_lines, self._player.position_ms
                )
            self.refreshLibrary()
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

    def _record_track_play(self, track: LibraryTrack) -> None:
        try:
            self._index.record_play(track)
            if self._view_mode == "stats":
                self._refresh_stats()
        except Exception:  # noqa: BLE001
            pass

    def _refresh_stats(self) -> None:
        raw = self._index.get_listening_stats(self._stats_days)
        by_path = {str(t.path): t for t in self._all_tracks}
        for alb in raw.get("topAlbums", []):
            sample = by_path.get(str(alb.get("samplePath", "")))
            alb["coverUrl"] = self._cover_url_for_track(sample) if sample else ""
        for tr in raw.get("topTracks", []):
            found = by_path.get(str(tr.get("path", "")))
            tr["coverUrl"] = self._cover_url_for_track(found) if found else ""
        self._listening_stats = raw
        self.statsChanged.emit()

    @Property(list, notify=tracksChanged)
    def searchResults(self) -> list[dict[str, Any]]:
        return self._search_results

    @Property("QVariantMap", notify=statsChanged)
    def listeningStats(self) -> dict[str, Any]:
        return self._listening_stats

    @Property(int, notify=statsChanged)
    def statsDays(self) -> int:
        return self._stats_days

    @Slot(int)
    def setStatsDays(self, days: int) -> None:
        if days not in {7, 30, 0}:
            return
        self._stats_days = days
        self._refresh_stats()

    @Slot()
    def openStatsView(self) -> None:
        self._view_mode = "stats"
        self._selected_artist = ""
        self._selected_album = ""
        self._selected_album_artist = ""
        self._selected_playlist_id = -1
        self._selected_playlist_name = ""
        self._refresh_stats()
        self.viewChanged.emit()

    @Slot(str)
    def playTrackByPath(self, track_path: str) -> None:
        target = next((t for t in self._all_tracks if str(t.path) == track_path), None)
        if target is None:
            return
        if self._current_track is not None and self._current_track.path == target.path:
            self.togglePlayPause()
            return
        album_tracks = [
            t for t in self._all_tracks
            if t.artist == target.artist and t.album == target.album
        ]
        self._queue = album_tracks if album_tracks else [target]
        try:
            self._current_queue_index = self._queue.index(target)
        except ValueError:
            self._current_queue_index = 0
        self._queue_context_album = (target.artist, target.album)
        self._start_track(target)
        self.queueChanged.emit()

    @Slot(str)
    def enqueueTrackByPath(self, track_path: str) -> None:
        target = next((t for t in self._all_tracks if str(t.path) == track_path), None)
        if target is None:
            return
        if not self._queue:
            self._queue = [target]
            self._current_queue_index = 0
            self._start_track(target)
        else:
            self._queue.append(target)
            self._sync_gapless_next()
        self.queueChanged.emit()

    # --- Metadata & Cover Editor ---

    @Slot(str, str, str, str, str, str)
    def updateAlbumMetadata(
        self,
        old_artist: str,
        old_album: str,
        new_artist: str,
        new_album: str,
        new_year: str,
        new_cover_url: str,
    ) -> None:
        import shutil
        from urllib.parse import unquote, urlparse

        import mutagen

        tracks = self._tracks_for_album(old_artist, old_album)
        if not tracks:
            return

        cleaned_artist = new_artist.strip() or old_artist
        cleaned_album = new_album.strip() or old_album
        cleaned_year = new_year.strip()

        for track in tracks:
            try:
                audio = mutagen.File(track.path, easy=True)
                if audio is None:
                    continue
                audio["artist"] = [cleaned_artist]
                audio["album"] = [cleaned_album]
                if cleaned_year:
                    audio["date"] = [cleaned_year]
                audio.save()
            except Exception:  # noqa: BLE001
                continue

        if new_cover_url.strip():
            raw_url = new_cover_url.strip()
            if raw_url.startswith("file://"):
                src_path = Path(unquote(urlparse(raw_url).path))
            else:
                src_path = Path(raw_url)
            if src_path.is_file():
                album_dir = tracks[0].path.parent
                dest_cover = album_dir / "cover.jpg"
                try:
                    shutil.copyfile(src_path, dest_cover)
                except Exception:  # noqa: BLE001
                    pass

        self.refreshLibrary()

    # --- Library Audit & Batch Missing Lyrics ---

    @Property("QVariantMap", notify=maintenanceChanged)
    def auditSummary(self) -> dict[str, Any]:
        return self._audit_summary

    @Property("QVariantMap", notify=maintenanceChanged)
    def lyricsBatchStatus(self) -> dict[str, Any]:
        return self._lyrics_batch

    @Slot()
    def runLibraryAudit(self) -> None:
        from musicshelf.auditor import audit_library

        missing_lyrics = sum(1 for t in self._all_tracks if t.lrc_path is None)
        issues: list[str] = []
        corrupted = 0
        misplaced = 0
        message = "Library looks healthy."

        try:
            report = audit_library(self._config.directory)
            corrupted_items = getattr(report, "corrupted", None) or getattr(report, "corrupted_files", None) or []
            misplaced_items = getattr(report, "misplaced", None) or getattr(report, "misplaced_files", None) or []
            corrupted = len(corrupted_items)
            misplaced = len(misplaced_items)
            for item in list(corrupted_items)[:12]:
                issues.append(f"Corrupted: {item}")
            for item in list(misplaced_items)[:12]:
                issues.append(f"Misplaced: {item}")
            if corrupted or misplaced:
                message = f"Found {corrupted} corrupted and {misplaced} misplaced file(s)."
            elif missing_lyrics:
                message = f"No file issues. {missing_lyrics} track(s) missing synced lyrics."
        except Exception as exc:  # noqa: BLE001
            message = f"Audit error: {exc}"

        self._audit_summary = {
            "ran": True,
            "corrupted": corrupted,
            "misplaced": misplaced,
            "missingLyrics": missing_lyrics,
            "issues": issues,
            "message": message,
        }
        self.maintenanceChanged.emit()

    def _on_batch_progress(
        self, running: bool, current: int, total: int, found: int, message: str
    ) -> None:
        self._lyrics_batch = {
            "running": running,
            "current": current,
            "total": total,
            "found": found,
            "message": message,
        }
        self.maintenanceChanged.emit()
        if not running and found > 0:
            self.refreshLibrary()

    @Slot()
    def fetchMissingLyricsBatch(self) -> None:
        import threading

        if self._lyrics_batch.get("running"):
            return

        missing = [t for t in self._all_tracks if t.lrc_path is None]
        if not missing:
            self._batchProgress.emit(False, 0, 0, 0, "All tracks already have lyrics.")
            return

        total = len(missing)
        self._batchProgress.emit(True, 0, total, 0, f"Fetching 0 / {total}...")

        def _worker() -> None:
            from musicshelf.lyrics import fetch_lyrics, write_lrc_file

            found = 0
            for idx, track in enumerate(missing, 1):
                try:
                    res = fetch_lyrics(
                        artist=track.artist,
                        title=track.title,
                        album=track.album,
                        duration=track.duration or None,
                    )
                    if res and getattr(res, "synced", None):
                        write_lrc_file(track.path, res.synced)
                        found += 1
                except Exception:  # noqa: BLE001
                    pass
                self._batchProgress.emit(
                    True, idx, total, found, f"Fetching {idx} / {total} ({found} found)..."
                )
            self._batchProgress.emit(
                False, total, total, found, f"Done: {found} / {total} lyrics downloaded."
            )

        threading.Thread(target=_worker, daemon=True).start()
