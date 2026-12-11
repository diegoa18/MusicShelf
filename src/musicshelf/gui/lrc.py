from __future__ import annotations

import bisect
import re
from dataclasses import dataclass
from pathlib import Path

_TIMESTAMP_RE = re.compile(r"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]")


@dataclass(slots=True, frozen=True)
class LyricLine:
    time_ms: int
    text: str


def parse_lrc(content: str) -> list[LyricLine]:
    """Parse standard LRC text into sorted (time_ms, text) entries."""
    lines: list[LyricLine] = []

    for raw_line in content.splitlines():
        matches = list(_TIMESTAMP_RE.finditer(raw_line))
        if not matches:
            continue
        text = _TIMESTAMP_RE.sub("", raw_line).strip()
        for match in matches:
            minutes = int(match.group(1))
            seconds = int(match.group(2))
            frac = match.group(3) or "0"
            millis = int(frac.ljust(3, "0")[:3])
            total_ms = (minutes * 60 + seconds) * 1000 + millis
            lines.append(LyricLine(time_ms=total_ms, text=text))

    lines.sort(key=lambda item: item.time_ms)
    return lines


def load_lrc_file(path: Path | None) -> list[LyricLine]:
    if path is None or not path.exists():
        return []
    try:
        return parse_lrc(path.read_text(encoding="utf-8", errors="replace"))
    except OSError:
        return []


def active_line_index(lines: list[LyricLine], position_ms: int) -> int:
    """Return index of the active lyric line for position_ms, or -1."""
    if not lines:
        return -1
    timestamps = [line.time_ms for line in lines]
    idx = bisect.bisect_right(timestamps, position_ms) - 1
    return idx if idx >= 0 else -1
