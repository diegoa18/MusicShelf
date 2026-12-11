from __future__ import annotations

import json
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import urlencode

from musicshelf.models import Song

_LRCLIB_GET_URL = "https://lrclib.net/api/get"
_USER_AGENT = "MusicShelf/0.1.0 (https://github.com/musicshelf)"
_FETCH_TIMEOUT = 10


def _clean_text(value: object) -> str | None:
    if isinstance(value, str):
        cleaned = value.strip()
        if cleaned:
            return cleaned
    return None


def fetch_lyrics(song: Song) -> tuple[str | None, str | None]:
    """Fetch (synced_lyrics, plain_lyrics) from LRCLIB.

    Best-effort: returns (None, None) on 404, instrumental tracks,
    timeouts, network errors, or invalid payloads.
    """
    if not song.artist or not song.title:
        return None, None

    params: dict[str, str | int] = {
        "artist_name": song.artist,
        "track_name": song.title,
    }
    if song.album:
        params["album_name"] = song.album
    if song.duration is not None and song.duration > 0:
        params["duration"] = int(song.duration)

    url = f"{_LRCLIB_GET_URL}?{urlencode(params)}"
    req = urllib.request.Request(url, headers={"User-Agent": _USER_AGENT})

    try:
        with urllib.request.urlopen(req, timeout=_FETCH_TIMEOUT) as resp:
            payload = json.loads(resp.read().decode("utf-8", errors="replace"))
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        return None, None

    if not isinstance(payload, dict) or payload.get("instrumental") is True:
        return None, None

    synced = _clean_text(payload.get("syncedLyrics"))
    plain = _clean_text(payload.get("plainLyrics"))
    return synced, plain


def write_lrc_file(audio_path: Path, synced_lyrics: str) -> Path:
    """Write a sidecar .lrc file next to the organized audio file."""
    lrc_path = audio_path.with_suffix(".lrc")
    lrc_path.write_text(synced_lyrics.strip() + "\n", encoding="utf-8")
    return lrc_path
