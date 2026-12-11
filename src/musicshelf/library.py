from __future__ import annotations

import os
import re
import sqlite3
from dataclasses import dataclass
from pathlib import Path
from typing import Self

import mutagen

from musicshelf.exceptions import ValidationError

_SUPPORTED_EXT = {".flac", ".mp3", ".ogg", ".opus", ".m4a", ".wav"}
_YEAR_RE = re.compile(r"\b(19\d{2}|20\d{2})\b")

_SCHEMA = """
CREATE TABLE IF NOT EXISTS tracks (
    path TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    artist TEXT NOT NULL,
    album TEXT NOT NULL,
    track_number INTEGER,
    year INTEGER,
    duration INTEGER,
    lrc_path TEXT,
    mtime_ns INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_tracks_artist ON tracks(artist);
CREATE INDEX IF NOT EXISTS idx_tracks_album ON tracks(artist, album);
"""


@dataclass(slots=True, frozen=True)
class LibraryTrack:
    path: Path
    title: str
    artist: str
    album: str
    track_number: int | None = None
    year: int | None = None
    duration: int | None = None
    lrc_path: Path | None = None
    mtime_ns: int = 0


@dataclass(slots=True)
class ScanStats:
    scanned: int = 0
    added: int = 0
    updated: int = 0
    removed: int = 0
    skipped: int = 0


def get_default_db_path() -> Path:
    xdg_data = os.environ.get("XDG_DATA_HOME")
    base = Path(xdg_data).expanduser() if xdg_data else Path.home() / ".local" / "share"
    return base / "musicshelf" / "library.db"


def _first_tag(tags: object, key: str) -> str | None:
    if tags is None:
        return None
    try:
        value = tags.get(key)  # type: ignore[attr-defined]
    except Exception:  # noqa: BLE001
        return None
    if isinstance(value, list) and value:
        first = str(value[0]).strip()
        return first or None
    if isinstance(value, str) and value.strip():
        return value.strip()
    return None


def _parse_track_number(raw: str | None) -> int | None:
    if not raw:
        return None
    head = raw.split("/", 1)[0].strip()
    return int(head) if head.isdigit() else None


def _parse_year(raw: str | None) -> int | None:
    if not raw:
        return None
    match = _YEAR_RE.search(raw)
    return int(match.group(1)) if match else None


def _read_track_metadata(path: Path, root: Path, mtime_ns: int) -> LibraryTrack:
    rel = path.relative_to(root)
    fallback_artist = rel.parts[0] if len(rel.parts) >= 3 else "Unknown"
    fallback_album = rel.parts[1] if len(rel.parts) >= 3 else "Unknown Album"
    fallback_title = path.stem

    title = fallback_title
    artist = fallback_artist
    album = fallback_album
    track_number: int | None = None
    year: int | None = None
    duration: int | None = None

    try:
        audio = mutagen.File(path, easy=True)
        if audio is not None:
            title = _first_tag(audio, "title") or fallback_title
            artist = _first_tag(audio, "artist") or fallback_artist
            album = _first_tag(audio, "album") or fallback_album
            track_number = _parse_track_number(_first_tag(audio, "tracknumber"))
            year = _parse_year(_first_tag(audio, "date"))
            info = getattr(audio, "info", None)
            length = getattr(info, "length", None)
            if isinstance(length, (int, float)) and length > 0:
                duration = int(round(length))
    except (mutagen.MutagenError, OSError):
        pass

    candidate_lrc = path.with_suffix(".lrc")
    lrc_path = candidate_lrc if candidate_lrc.exists() else None

    return LibraryTrack(
        path=path,
        title=title,
        artist=artist,
        album=album,
        track_number=track_number,
        year=year,
        duration=duration,
        lrc_path=lrc_path,
        mtime_ns=mtime_ns,
    )


def _row_to_track(row: sqlite3.Row) -> LibraryTrack:
    return LibraryTrack(
        path=Path(row["path"]),
        title=row["title"],
        artist=row["artist"],
        album=row["album"],
        track_number=row["track_number"],
        year=row["year"],
        duration=row["duration"],
        lrc_path=Path(row["lrc_path"]) if row["lrc_path"] else None,
        mtime_ns=row["mtime_ns"],
    )


class LibraryIndex:
    """SQLite-backed local music library index for fast GUI/CLI queries."""

    def __init__(self, db_path: Path | None = None) -> None:
        self.db_path = db_path or get_default_db_path()
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(self.db_path)
        self._conn.row_factory = sqlite3.Row
        self._conn.executescript(_SCHEMA)

    def close(self) -> None:
        self._conn.close()

    def __enter__(self) -> Self:
        return self

    def __exit__(self, *args: object) -> None:
        self.close()

    def scan(self, directory: Path) -> ScanStats:
        """Incrementally index audio files under directory and prune deleted ones."""
        root = directory.expanduser().resolve()
        if not root.exists() or not root.is_dir():
            raise ValidationError(f"Directory '{directory}' does not exist.")

        stats = ScanStats()
        existing: dict[str, int] = {
            row["path"]: row["mtime_ns"]
            for row in self._conn.execute("SELECT path, mtime_ns FROM tracks")
        }
        seen_paths: set[str] = set()

        with self._conn:
            for walk_root, _, files in os.walk(root):
                walk_path = Path(walk_root)
                for filename in files:
                    file_path = walk_path / filename
                    if file_path.suffix.lower() not in _SUPPORTED_EXT:
                        continue

                    stats.scanned += 1
                    key = str(file_path)
                    seen_paths.add(key)

                    try:
                        mtime_ns = file_path.stat().st_mtime_ns
                    except OSError:
                        continue

                    prev_mtime = existing.get(key)
                    if prev_mtime == mtime_ns:
                        stats.skipped += 1
                        continue

                    track = _read_track_metadata(file_path, root, mtime_ns)
                    self._conn.execute(
                        """
                        INSERT INTO tracks (
                            path, title, artist, album, track_number,
                            year, duration, lrc_path, mtime_ns
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(path) DO UPDATE SET
                            title = excluded.title,
                            artist = excluded.artist,
                            album = excluded.album,
                            track_number = excluded.track_number,
                            year = excluded.year,
                            duration = excluded.duration,
                            lrc_path = excluded.lrc_path,
                            mtime_ns = excluded.mtime_ns
                        """,
                        (
                            key,
                            track.title,
                            track.artist,
                            track.album,
                            track.track_number,
                            track.year,
                            track.duration,
                            str(track.lrc_path) if track.lrc_path else None,
                            track.mtime_ns,
                        ),
                    )
                    if prev_mtime is None:
                        stats.added += 1
                    else:
                        stats.updated += 1

            prefix = str(root) + os.sep
            stale = [
                path_str
                for path_str in existing
                if path_str.startswith(prefix) and path_str not in seen_paths
            ]
            if stale:
                self._conn.executemany(
                    "DELETE FROM tracks WHERE path = ?",
                    [(p,) for p in stale],
                )
                stats.removed = len(stale)

        return stats

    def list_tracks(
        self,
        *,
        artist: str | None = None,
        album: str | None = None,
        query: str | None = None,
    ) -> list[LibraryTrack]:
        clauses: list[str] = []
        params: list[object] = []

        if artist is not None:
            clauses.append("artist = ?")
            params.append(artist)
        if album is not None:
            clauses.append("album = ?")
            params.append(album)
        if query:
            like = f"%{query.strip()}%"
            clauses.append("(title LIKE ? OR artist LIKE ? OR album LIKE ?)")
            params.extend([like, like, like])

        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        sql = (
            f"SELECT * FROM tracks {where} "
            "ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE, "
            "COALESCE(track_number, 9999), title COLLATE NOCASE"
        )
        rows = self._conn.execute(sql, params).fetchall()
        return [_row_to_track(row) for row in rows]

    def list_artists(self) -> list[str]:
        rows = self._conn.execute(
            "SELECT DISTINCT artist FROM tracks ORDER BY artist COLLATE NOCASE"
        ).fetchall()
        return [str(row["artist"]) for row in rows]

    def list_albums(
        self, artist: str | None = None
    ) -> list[tuple[str, str, int | None]]:
        if artist is not None:
            rows = self._conn.execute(
                """
                SELECT album, artist, MAX(year) AS year
                FROM tracks
                WHERE artist = ?
                GROUP BY artist, album
                ORDER BY COALESCE(year, 9999), album COLLATE NOCASE
                """,
                (artist,),
            ).fetchall()
        else:
            rows = self._conn.execute(
                """
                SELECT album, artist, MAX(year) AS year
                FROM tracks
                GROUP BY artist, album
                ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE
                """
            ).fetchall()
        return [(str(r["album"]), str(r["artist"]), r["year"]) for r in rows]
