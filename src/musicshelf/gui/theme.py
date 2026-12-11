from __future__ import annotations

import io
from dataclasses import dataclass
from pathlib import Path

import mutagen
from mutagen.flac import FLAC
from mutagen.id3 import ID3
from mutagen.mp4 import MP4
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from PIL import Image, ImageStat

DEFAULT_ACCENT = "#38BDF8"


@dataclass(slots=True, frozen=True)
class GlassPalette:
    window_bg: str = "#EE0B0F17"
    surface: str = "#C4131A26"
    card: str = "#9E1B2434"
    border: str = "#2EFFFFFF"
    accent: str = DEFAULT_ACCENT
    accent_soft: str = "#3838BDF8"
    accent_text: str = "#090D14"
    text_primary: str = "#F8FAFC"
    text_muted: str = "#A1B0C4"


def _extract_cover_bytes(audio_path: Path) -> bytes | None:
    if not audio_path.exists():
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


def _rgb_to_hex(r: int, g: int, b: int) -> str:
    return f"#{max(0, min(255, r)):02X}{max(0, min(255, g)):02X}{max(0, min(255, b)):02X}"


def _boost_for_ui(r: int, g: int, b: int) -> tuple[int, int, int]:
    """Ensure the extracted dominant color remains legible and vibrant on dark glass."""
    max_c = max(r, g, b)
    min_c = min(r, g, b)
    sat = (max_c - min_c) / max(max_c, 1)

    # If the cover is near-monochrome or too dark, fall back to balanced accent
    if max_c < 45 or sat < 0.14:
        return (56, 189, 248)

    # Lift dark tones slightly while keeping hue fidelity
    if max_c < 140:
        scale = 155 / max_c
        r = min(255, int(r * scale))
        g = min(255, int(g * scale))
        b = min(255, int(b * scale))

    return (r, g, b)


def extract_dominant_color(audio_path: Path | None) -> tuple[int, int, int]:
    if audio_path is None:
        return (56, 189, 248)

    raw = _extract_cover_bytes(audio_path)
    if not raw:
        return (56, 189, 248)

    try:
        with Image.open(io.BytesIO(raw)) as img:
            rgb = img.convert("RGB").resize((48, 48))
            stat = ImageStat.Stat(rgb)
            r, g, b = (int(round(v)) for v in stat.mean[:3])
            return _boost_for_ui(r, g, b)
    except Exception:  # noqa: BLE001
        return (56, 189, 248)


def build_palette_from_track(audio_path: Path | None) -> GlassPalette:
    r, g, b = extract_dominant_color(audio_path)
    accent_hex = _rgb_to_hex(r, g, b)
    tint_r = int(r * 0.14)
    tint_g = int(g * 0.14)
    tint_b = int(b * 0.14)

    return GlassPalette(
        window_bg=f"#EE{_rgb_to_hex(max(9, tint_r // 2), max(12, tint_g // 2), max(20, tint_b // 2))[1:]}",
        surface=f"#C8{_rgb_to_hex(max(16, tint_r), max(21, tint_g), max(32, tint_b))[1:]}",
        card=f"#A6{_rgb_to_hex(max(24, int(r * 0.20)), max(30, int(g * 0.20)), max(44, int(b * 0.20)))[1:]}",
        border="#2EFFFFFF",
        accent=accent_hex,
        accent_soft=f"#38{accent_hex[1:]}",
        accent_text="#090D14",
        text_primary="#F8FAFC",
        text_muted="#A6B4C8",
    )
