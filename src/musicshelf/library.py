from __future__ import annotations

import os
import re
import sqlite3
import time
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

CREATE TABLE IF NOT EXISTS favorites (
    track_path TEXT PRIMARY KEY,
    added_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS playlists (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS playlist_tracks (
    playlist_id INTEGER NOT NULL,
    track_path TEXT NOT NULL,
    position INTEGER NOT NULL,
    PRIMARY KEY (playlist_id, track_path),
    FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS play_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    track_path TEXT NOT NULL,
    artist TEXT NOT NULL,
    album TEXT NOT NULL,
    title TEXT NOT NULL,
    played_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_play_history_time ON play_history(played_at);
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
        self._conn.execute("PRAGMA foreign_keys = ON")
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

    # --- Favorites ---

    def list_favorite_paths(self) -> set[str]:
        rows = self._conn.execute("SELECT track_path FROM favorites").fetchall()
        return {str(row["track_path"]) for row in rows}

    def toggle_favorite(self, path: Path | str) -> bool:
        key = str(path)
        with self._conn:
            row = self._conn.execute(
                "SELECT 1 FROM favorites WHERE track_path = ?", (key,)
            ).fetchone()
            if row is not None:
                self._conn.execute(
                    "DELETE FROM favorites WHERE track_path = ?", (key,)
                )
                return False
            self._conn.execute(
                "INSERT INTO favorites (track_path, added_at) VALUES (?, ?)",
                (key, int(time.time())),
            )
            return True

    def list_favorites(self) -> list[LibraryTrack]:
        rows = self._conn.execute(
            """
            SELECT t.*
            FROM tracks t
            INNER JOIN favorites f ON f.track_path = t.path
            ORDER BY f.added_at DESC
            """
        ).fetchall()
        return [_row_to_track(row) for row in rows]

    # --- Local Playlists ---

    def list_playlists(self) -> list[dict[str, object]]:
        rows = self._conn.execute(
            """
            SELECT p.id, p.name, COUNT(t.path) AS track_count
            FROM playlists p
            LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
            LEFT JOIN tracks t ON t.path = pt.track_path
            GROUP BY p.id, p.name
            ORDER BY p.name COLLATE NOCASE
            """
        ).fetchall()
        return [
            {
                "id": int(row["id"]),
                "name": str(row["name"]),
                "trackCount": int(row["track_count"]),
            }
            for row in rows
        ]

    def create_playlist(self, name: str) -> int | None:
        cleaned = name.strip()
        if not cleaned:
            return None
        try:
            with self._conn:
                cur = self._conn.execute(
                    "INSERT INTO playlists (name, created_at) VALUES (?, ?)",
                    (cleaned, int(time.time())),
                )
                return int(cur.lastrowid) if cur.lastrowid is not None else None
        except sqlite3.IntegrityError:
            row = self._conn.execute(
                "SELECT id FROM playlists WHERE name = ?", (cleaned,)
            ).fetchone()
            return int(row["id"]) if row else None

    def delete_playlist(self, playlist_id: int) -> None:
        with self._conn:
            self._conn.execute("DELETE FROM playlists WHERE id = ?", (int(playlist_id),))

    def add_to_playlist(self, playlist_id: int, path: Path | str) -> bool:
        key = str(path)
        with self._conn:
            exists = self._conn.execute(
                "SELECT 1 FROM playlist_tracks WHERE playlist_id = ? AND track_path = ?",
                (int(playlist_id), key),
            ).fetchone()
            if exists is not None:
                return False
            row = self._conn.execute(
                "SELECT COALESCE(MAX(position), -1) + 1 AS next_pos "
                "FROM playlist_tracks WHERE playlist_id = ?",
                (int(playlist_id),),
            ).fetchone()
            next_pos = int(row["next_pos"]) if row else 0
            self._conn.execute(
                "INSERT INTO playlist_tracks (playlist_id, track_path, position) "
                "VALUES (?, ?, ?)",
                (int(playlist_id), key, next_pos),
            )
            return True

    def remove_from_playlist(self, playlist_id: int, path: Path | str) -> None:
        with self._conn:
            self._conn.execute(
                "DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_path = ?",
                (int(playlist_id), str(path)),
            )

    def list_playlist_tracks(self, playlist_id: int) -> list[LibraryTrack]:
        rows = self._conn.execute(
            """
            SELECT t.*
            FROM tracks t
            INNER JOIN playlist_tracks pt ON pt.track_path = t.path
            WHERE pt.playlist_id = ?
            ORDER BY pt.position ASC
            """,
            (int(playlist_id),),
        ).fetchall()
        return [_row_to_track(row) for row in rows]

    def move_playlist_track(
        self, playlist_id: int, from_index: int, to_index: int
    ) -> None:
        rows = self._conn.execute(
            """
            SELECT pt.track_path
            FROM playlist_tracks pt
            INNER JOIN tracks t ON t.path = pt.track_path
            WHERE pt.playlist_id = ?
            ORDER BY pt.position ASC
            """,
            (int(playlist_id),),
        ).fetchall()
        paths = [str(r["track_path"]) for r in rows]
        if not (0 <= from_index < len(paths) and 0 <= to_index < len(paths)):
            return
        if from_index == to_index:
            return
        moved = paths.pop(from_index)
        paths.insert(to_index, moved)
        with self._conn:
            for pos, track_path in enumerate(paths):
                self._conn.execute(
                    "UPDATE playlist_tracks SET position = ? "
                    "WHERE playlist_id = ? AND track_path = ?",
                    (pos, int(playlist_id), track_path),
                )

    def add_many_to_playlist(
        self, playlist_id: int, paths: list[Path | str]
    ) -> int:
        if not paths:
            return 0
        added = 0
        with self._conn:
            existing_rows = self._conn.execute(
                "SELECT track_path FROM playlist_tracks WHERE playlist_id = ?",
                (int(playlist_id),),
            ).fetchall()
            existing = {str(r["track_path"]) for r in existing_rows}
            row = self._conn.execute(
                "SELECT COALESCE(MAX(position), -1) + 1 AS next_pos "
                "FROM playlist_tracks WHERE playlist_id = ?",
                (int(playlist_id),),
            ).fetchone()
            next_pos = int(row["next_pos"]) if row else 0
            for path in paths:
                key = str(path)
                if key in existing:
                    continue
                self._conn.execute(
                    "INSERT INTO playlist_tracks (playlist_id, track_path, position) "
                    "VALUES (?, ?, ?)",
                    (int(playlist_id), key, next_pos),
                )
                existing.add(key)
                next_pos += 1
                added += 1
        return added

    # --- Global Track Search ---

    def search_tracks(self, query: str, limit: int = 12) -> list[LibraryTrack]:
        q = query.strip()
        if not q:
            return []
        like = f"%{q}%"
        rows = self._conn.execute(
            """
            SELECT * FROM tracks
            WHERE title LIKE ? COLLATE NOCASE
               OR artist LIKE ? COLLATE NOCASE
               OR album LIKE ? COLLATE NOCASE
            ORDER BY
                CASE WHEN title LIKE ? COLLATE NOCASE THEN 0 ELSE 1 END,
                artist COLLATE NOCASE,
                album COLLATE NOCASE,
                track_number ASC
            LIMIT ?
            """,
            (like, like, like, f"{q}%", int(limit)),
        ).fetchall()
        return [_row_to_track(row) for row in rows]

    # --- Local Listening Statistics ---

    def record_play(self, track: LibraryTrack) -> None:
        with self._conn:
            self._conn.execute(
                "INSERT INTO play_history (track_path, artist, album, title, played_at) "
                "VALUES (?, ?, ?, ?, ?)",
                (
                    str(track.path),
                    track.artist,
                    track.album,
                    track.title,
                    int(time.time()),
                ),
            )

    def get_listening_stats(self, days: int = 30) -> dict[str, object]:
        since = int(time.time()) - int(days) * 86400 if days > 0 else 0
        where = "WHERE played_at >= ?" if since > 0 else ""
        params: tuple[object, ...] = (since,) if since > 0 else ()

        totals = self._conn.execute(
            f"SELECT COUNT(*) AS total_plays, COUNT(DISTINCT track_path) AS unique_tracks "
            f"FROM play_history {where}",
            params,
        ).fetchone()

        top_artists = [
            {"artist": str(r["artist"]), "plays": int(r["plays"])}
            for r in self._conn.execute(
                f"SELECT artist, COUNT(*) AS plays FROM play_history {where} "
                f"GROUP BY artist ORDER BY plays DESC, artist COLLATE NOCASE LIMIT 8",
                params,
            ).fetchall()
        ]

        top_albums = [
            {
                "artist": str(r["artist"]),
                "album": str(r["album"]),
                "plays": int(r["plays"]),
                "samplePath": str(r["sample_path"]),
            }
            for r in self._conn.execute(
                f"SELECT artist, album, COUNT(*) AS plays, MIN(track_path) AS sample_path "
                f"FROM play_history {where} "
                f"GROUP BY artist, album ORDER BY plays DESC, album COLLATE NOCASE LIMIT 8",
                params,
            ).fetchall()
        ]

        top_tracks = [
            {
                "path": str(r["track_path"]),
                "title": str(r["title"]),
                "artist": str(r["artist"]),
                "album": str(r["album"]),
                "plays": int(r["plays"]),
            }
            for r in self._conn.execute(
                f"SELECT track_path, title, artist, album, COUNT(*) AS plays "
                f"FROM play_history {where} "
                f"GROUP BY track_path ORDER BY plays DESC, title COLLATE NOCASE LIMIT 10",
                params,
            ).fetchall()
        ]

        return {
            "totalPlays": int(totals["total_plays"]) if totals else 0,
            "uniqueTracks": int(totals["unique_tracks"]) if totals else 0,
            "topArtists": top_artists,
            "topAlbums": top_albums,
            "topTracks": top_tracks,
        }
