from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from pathlib import Path


def get_session_path() -> Path:
    xdg_state = os.environ.get("XDG_STATE_HOME")
    base = (
        Path(xdg_state).expanduser()
        if xdg_state
        else Path.home() / ".local" / "state"
    )
    return base / "musicshelf" / "session.json"


@dataclass(slots=True)
class PlaybackSession:
    track_path: str = ""
    position_ms: int = 0
    volume: float = 0.85
    repeat_mode: str = "off"
    queue_paths: list[str] = field(default_factory=list)
    queue_index: int = -1
    replaygain_mode: str = "off"
    gapless: bool = True


def load_session(path: Path | None = None) -> PlaybackSession:
    target = path or get_session_path()
    if not target.exists():
        return PlaybackSession()
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return PlaybackSession()
        repeat = str(data.get("repeat_mode", "off"))
        if repeat not in {"off", "queue", "track"}:
            repeat = "off"
        volume = float(data.get("volume", 0.85))
        volume = max(0.0, min(1.0, volume))
        raw_queue = data.get("queue_paths", [])
        queue_paths = [str(p) for p in raw_queue] if isinstance(raw_queue, list) else []
        return PlaybackSession(
            track_path=str(data.get("track_path", "")),
            position_ms=max(0, int(data.get("position_ms", 0))),
            volume=volume,
            repeat_mode=repeat,
            queue_paths=queue_paths,
            queue_index=int(data.get("queue_index", -1)),
            replaygain_mode=str(data.get("replaygain_mode", "off"))
            if str(data.get("replaygain_mode", "off")) in {"off", "track", "album"}
            else "off",
            gapless=bool(data.get("gapless", True)),
        )
    except (OSError, ValueError, TypeError):
        return PlaybackSession()


def save_session(session: PlaybackSession, path: Path | None = None) -> None:
    target = path or get_session_path()
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "track_path": session.track_path,
            "position_ms": max(0, int(session.position_ms)),
            "volume": max(0.0, min(1.0, float(session.volume))),
            "repeat_mode": session.repeat_mode,
            "queue_paths": session.queue_paths,
            "queue_index": session.queue_index,
            "replaygain_mode": session.replaygain_mode,
            "gapless": session.gapless,
        }
        target.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    except OSError:
        pass
