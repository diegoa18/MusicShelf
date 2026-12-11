from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path


@dataclass(slots=True)
class Song:
    title: str
    artist: str
    album: str
    source_id: str | None = None
    track: int | None = None
    year: int | None = None
    date: str | None = None
    duration: int | None = None
    cover_url: str | None = None
    source_url: str | None = None
    download_path: Path | None = None
    final_path: Path | None = None
    lyrics: str | None = None
    synced_lyrics: str | None = None
