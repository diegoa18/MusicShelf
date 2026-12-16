from __future__ import annotations

import hashlib
import io
import os
from pathlib import Path

import mutagen
from mutagen.flac import FLAC
from mutagen.id3 import ID3
from mutagen.mp4 import MP4
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from PIL import Image
from PySide6.QtCore import QSize, Qt
from PySide6.QtGui import QImage
from PySide6.QtQuick import QQuickImageProvider


def get_cover_cache_dir() -> Path:
    xdg_cache = os.environ.get("XDG_CACHE_HOME")
    base = Path(xdg_cache).expanduser() if xdg_cache else Path.home() / ".cache"
    return base / "musicshelf" / "covers"


def extract_cover_bytes(audio_path: Path | None) -> bytes | None:
    if audio_path is None or not audio_path.exists():
        return None
    try:
        audio = mutagen.File(audio_path)
    except (mutagen.MutagenError, OSError):
        return None

    if audio is None:
        return None

    if isinstance(audio, FLAC) and audio.pictures:
        return bytes(audio.pictures[0].data)

    if isinstance(audio, ID3):
        for tag in audio.values():
            if tag.FrameID == "APIC" and getattr(tag, "data", None):
                return bytes(tag.data)

    if isinstance(audio, MP4):
        covers = audio.tags.get("covr") if audio.tags else None
        if covers:
            return bytes(covers[0])

    if isinstance(audio, (OggVorbis, OggOpus)):
        pics = getattr(audio, "pictures", None) or []
        if pics:
            return bytes(pics[0].data)

    return None


_FOLDER_COVER_NAMES = ("cover.jpg", "cover.jpeg", "cover.png", "folder.jpg", "folder.png")


def _find_folder_cover(audio_path: Path) -> Path | None:
    folder = audio_path.parent
    for name in _FOLDER_COVER_NAMES:
        candidate = folder / name
        if candidate.exists() and candidate.is_file():
            return candidate
    return None


def get_or_create_cover_file(
    audio_path: Path | None, cache_dir: Path | None = None
) -> Path | None:
    if audio_path is None or not audio_path.exists():
        return None

    folder_cover = _find_folder_cover(audio_path)
    if folder_cover is not None:
        return folder_cover

    try:
        mtime_ns = audio_path.stat().st_mtime_ns
    except OSError:
        mtime_ns = 0

    digest = hashlib.sha256(
        f"{audio_path.resolve()}:{mtime_ns}".encode()
    ).hexdigest()[:24]
    out_dir = cache_dir or get_cover_cache_dir()
    out_dir.mkdir(parents=True, exist_ok=True)
    cached = out_dir / f"{digest}.jpg"

    if cached.exists():
        return cached

    raw = extract_cover_bytes(audio_path)
    if not raw:
        return None

    try:
        with Image.open(io.BytesIO(raw)) as img:
            rgb = img.convert("RGB")
            rgb.thumbnail((800, 800), Image.Resampling.LANCZOS)
            rgb.save(cached, format="JPEG", quality=92)
        return cached
    except Exception:  # noqa: BLE001
        return None


class CoverImageProvider(QQuickImageProvider):
    """Serves album cover art to QML via image://covers/<id>."""

    def __init__(self) -> None:
        super().__init__(QQuickImageProvider.ImageType.Image)
        self._registry: dict[str, Path] = {}

    def register_cover(self, key: str, cover_path: Path | None) -> str:
        if cover_path is not None and cover_path.exists():
            self._registry[key] = cover_path
            return f"image://covers/{key}"
        return ""

    def requestImage(
        self, id: str, size: QSize, requestedSize: QSize
    ) -> QImage:  # noqa: N802
        cover_path = self._registry.get(id)
        if cover_path is None or not cover_path.exists():
            return QImage()
        image = QImage(str(cover_path))
        if image.isNull():
            return QImage()
        if (
            requestedSize.isValid()
            and requestedSize.width() > 0
            and requestedSize.height() > 0
        ):
            return image.scaled(
                requestedSize,
                Qt.AspectRatioMode.KeepAspectRatio,
                Qt.TransformationMode.SmoothTransformation,
            )
        return image
