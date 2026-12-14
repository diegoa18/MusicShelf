from __future__ import annotations

import hashlib
import json
import os
import sqlite3
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Callable


def _get_config_path() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg).expanduser() if xdg else Path.home() / ".config"
    return base / "musicshelf" / "scrobbler.json"


def _get_db_path() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME")
    base = Path(xdg).expanduser() if xdg else Path.home() / ".local" / "state"
    return base / "musicshelf" / "scrobbles.db"


@dataclass(slots=True)
class ScrobbleConfig:
    listenbrainz_enabled: bool = False
    listenbrainz_token: str = ""
    lastfm_enabled: bool = False
    lastfm_api_key: str = ""
    lastfm_api_secret: str = ""
    lastfm_session_key: str = ""

    @property
    def lb_ready(self) -> bool:
        return self.listenbrainz_enabled and bool(self.listenbrainz_token.strip())

    @property
    def lfm_ready(self) -> bool:
        return (
            self.lastfm_enabled
            and bool(self.lastfm_api_key.strip())
            and bool(self.lastfm_api_secret.strip())
            and bool(self.lastfm_session_key.strip())
        )


def load_scrobble_config(path: Path | None = None) -> ScrobbleConfig:
    target = path or _get_config_path()
    if not target.exists():
        return ScrobbleConfig()
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return ScrobbleConfig()
        return ScrobbleConfig(
            listenbrainz_enabled=bool(data.get("listenbrainz_enabled", False)),
            listenbrainz_token=str(data.get("listenbrainz_token", "")),
            lastfm_enabled=bool(data.get("lastfm_enabled", False)),
            lastfm_api_key=str(data.get("lastfm_api_key", "")),
            lastfm_api_secret=str(data.get("lastfm_api_secret", "")),
            lastfm_session_key=str(data.get("lastfm_session_key", "")),
        )
    except (OSError, ValueError, TypeError):
        return ScrobbleConfig()


def save_scrobble_config(cfg: ScrobbleConfig, path: Path | None = None) -> None:
    target = path or _get_config_path()
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "listenbrainz_enabled": cfg.listenbrainz_enabled,
            "listenbrainz_token": cfg.listenbrainz_token.strip(),
            "lastfm_enabled": cfg.lastfm_enabled,
            "lastfm_api_key": cfg.lastfm_api_key.strip(),
            "lastfm_api_secret": cfg.lastfm_api_secret.strip(),
            "lastfm_session_key": cfg.lastfm_session_key.strip(),
        }
        target.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    except OSError:
        pass


class ScrobbleManager:
    """Manages ListenBrainz & Last.fm scrobbling with an offline SQLite queue."""

    def __init__(
        self,
        config_path: Path | None = None,
        db_path: Path | None = None,
    ) -> None:
        self._config_path = config_path or _get_config_path()
        self._db_path = db_path or _get_db_path()
        self._lock = threading.Lock()
        self._flushing = False
        self.config = load_scrobble_config(self._config_path)
        self._init_db()

    def _connect(self) -> sqlite3.Connection:
        self._db_path.parent.mkdir(parents=True, exist_ok=True)
        return sqlite3.connect(self._db_path)

    def _init_db(self) -> None:
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS pending_scrobbles (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    artist TEXT NOT NULL,
                    title TEXT NOT NULL,
                    album TEXT NOT NULL,
                    duration INTEGER NOT NULL,
                    listened_at INTEGER NOT NULL,
                    lb_sent INTEGER NOT NULL DEFAULT 0,
                    lfm_sent INTEGER NOT NULL DEFAULT 0
                )
                """
            )
            conn.commit()

    def update_config(self, cfg: ScrobbleConfig) -> None:
        self.config = cfg
        save_scrobble_config(cfg, self._config_path)

    def pending_count(self) -> int:
        with self._lock, self._connect() as conn:
            row = conn.execute(
                "SELECT COUNT(*) FROM pending_scrobbles WHERE lb_sent = 0 OR lfm_sent = 0"
            ).fetchone()
            return int(row[0]) if row else 0

    def enqueue(self, artist: str, title: str, album: str, duration_s: int) -> bool:
        if not (self.config.lb_ready or self.config.lfm_ready):
            return False
        lb_sent = 0 if self.config.lb_ready else 1
        lfm_sent = 0 if self.config.lfm_ready else 1
        now = int(time.time())
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                INSERT INTO pending_scrobbles
                    (artist, title, album, duration, listened_at, lb_sent, lfm_sent)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (artist, title, album, max(0, int(duration_s)), now, lb_sent, lfm_sent),
            )
            conn.commit()
        return True

    def flush_async(
        self, is_online: bool, on_done: Callable[[], None] | None = None
    ) -> None:
        if not is_online or self._flushing:
            return
        if not (self.config.lb_ready or self.config.lfm_ready):
            return
        if self.pending_count() == 0:
            return

        self._flushing = True

        def _worker() -> None:
            try:
                self._flush_sync()
            finally:
                self._flushing = False
                if on_done is not None:
                    on_done()

        threading.Thread(target=_worker, daemon=True).start()

    def _flush_sync(self) -> None:
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                """
                SELECT id, artist, title, album, duration, listened_at, lb_sent, lfm_sent
                FROM pending_scrobbles
                WHERE lb_sent = 0 OR lfm_sent = 0
                ORDER BY listened_at ASC
                LIMIT 50
                """
            ).fetchall()

        for row_id, artist, title, album, duration, listened_at, lb_sent, lfm_sent in rows:
            new_lb = lb_sent
            new_lfm = lfm_sent

            if new_lb == 0 and self.config.lb_ready:
                if self._send_listenbrainz(artist, title, album, duration, listened_at):
                    new_lb = 1

            if new_lfm == 0 and self.config.lfm_ready:
                if self._send_lastfm(artist, title, album, listened_at):
                    new_lfm = 1

            with self._lock, self._connect() as conn:
                if new_lb == 1 and new_lfm == 1:
                    conn.execute("DELETE FROM pending_scrobbles WHERE id = ?", (row_id,))
                elif new_lb != lb_sent or new_lfm != lfm_sent:
                    conn.execute(
                        "UPDATE pending_scrobbles SET lb_sent = ?, lfm_sent = ? WHERE id = ?",
                        (new_lb, new_lfm, row_id),
                    )
                conn.commit()

    def _send_listenbrainz(
        self, artist: str, title: str, album: str, duration: int, listened_at: int
    ) -> bool:
        payload = {
            "listen_type": "single",
            "payload": [
                {
                    "listened_at": listened_at,
                    "track_metadata": {
                        "artist_name": artist,
                        "track_name": title,
                        "release_name": album,
                        "additional_info": {
                            "media_player": "MusicShelf",
                            "duration": duration,
                        },
                    },
                }
            ],
        }
        data = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(
            "https://api.listenbrainz.org/1/submit-listens",
            data=data,
            headers={
                "Authorization": f"Token {self.config.listenbrainz_token.strip()}",
                "Content-Type": "application/json",
                "User-Agent": "MusicShelf/1.0",
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=6) as resp:
                return 200 <= resp.status < 300
        except (urllib.error.URLError, TimeoutError, OSError):
            return False

    def _send_lastfm(
        self, artist: str, title: str, album: str, listened_at: int
    ) -> bool:
        params: dict[str, str] = {
            "method": "track.scrobble",
            "api_key": self.config.lastfm_api_key.strip(),
            "sk": self.config.lastfm_session_key.strip(),
            "artist": artist,
            "track": title,
            "timestamp": str(listened_at),
        }
        if album:
            params["album"] = album

        sig_raw = "".join(f"{k}{params[k]}" for k in sorted(params))
        sig_raw += self.config.lastfm_api_secret.strip()
        params["api_sig"] = hashlib.md5(sig_raw.encode("utf-8")).hexdigest()
        params["format"] = "json"

        encoded = urllib.parse.urlencode(params).encode("utf-8")
        req = urllib.request.Request(
            "https://ws.audioscrobbler.com/2.0/",
            data=encoded,
            headers={"User-Agent": "MusicShelf/1.0"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=6) as resp:
                return 200 <= resp.status < 300
        except (urllib.error.URLError, TimeoutError, OSError):
            return False
