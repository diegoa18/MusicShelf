from __future__ import annotations

import colorsys
import io
from dataclasses import dataclass
from pathlib import Path

from PIL import Image

from musicshelf.gui.covers import extract_cover_bytes

DEFAULT_ACCENT = "#7DD3FC"


@dataclass(slots=True, frozen=True)
class GlassPalette:
    window_bg: str = "#DF0B0D12"
    surface: str = "#9E10131A"
    card: str = "#66161A24"
    control_bg: str = "#3812161F"
    control_hover: str = "#16FFFFFF"
    hairline: str = "#1CFFFFFF"
    rim_light: str = "#2EFFFFFF"
    accent: str = DEFAULT_ACCENT
    accent_soft: str = "#247DD3FC"
    accent_border: str = "#887DD3FC"
    accent_text: str = "#090C10"
    text_primary: str = "#FFFFFF"
    text_secondary: str = "#D4D4D8"
    text_muted: str = "#A1A1AA"
    text_dim: str = "#6C7086"
    blob1: str = "#2A3B55"
    blob2: str = "#1E293B"
    blob3: str = "#3B2F4A"
    blob4: str = "#162030"
    blob5: str = "#243B4A"
    blob6: str = "#42273B"


def _rgb_to_hex(r: int, g: int, b: int) -> str:
    return (
        f"#{max(0, min(255, int(r))):02X}"
        f"{max(0, min(255, int(g))):02X}"
        f"{max(0, min(255, int(b))):02X}"
    )


def _with_alpha(hex_rgb: str, alpha_hex: str) -> str:
    clean = hex_rgb.lstrip("#")
    return f"#{alpha_hex}{clean}"


def extract_dominant_color(audio_path: Path | None) -> tuple[int, int, int]:
    """Extract the most prominent color from embedded cover art."""
    raw = extract_cover_bytes(audio_path)
    if not raw:
        return (125, 211, 252)

    try:
        with Image.open(io.BytesIO(raw)) as img:
            small = img.convert("RGB").resize((64, 64))
            quantized = small.quantize(colors=6, method=Image.Quantize.MEDIANCUT)
            palette = quantized.getpalette() or []
            counts = quantized.getcolors() or []
            if not counts or not palette:
                return (125, 211, 252)

            best_rgb: tuple[int, int, int] | None = None
            best_score = -1.0

            for count, idx in counts:
                base = idx * 3
                if base + 2 >= len(palette):
                    continue
                r, g, b = palette[base], palette[base + 1], palette[base + 2]
                _, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
                if v < 0.12 or (v > 0.94 and s < 0.12):
                    continue
                score = count * (0.65 + 0.75 * s) * (0.5 + 0.5 * v)
                if score > best_score:
                    best_score = score
                    best_rgb = (r, g, b)

            if best_rgb is not None:
                return best_rgb

            _, top_idx = max(counts, key=lambda item: item[0])
            base = top_idx * 3
            return (palette[base], palette[base + 1], palette[base + 2])
    except Exception:  # noqa: BLE001
        return (125, 211, 252)


def _shape_strong_accent(r: int, g: int, b: int) -> tuple[int, int, int]:
    """Produce a vivid, legible accent derived from the album's dominant hue."""
    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    if s < 0.14:
        return (228, 228, 231)

    tuned_s = max(0.45, min(0.82, s * 1.08))
    tuned_v = max(0.72, min(0.96, v * 1.12))
    nr, ng, nb = colorsys.hsv_to_rgb(h, tuned_s, tuned_v)
    return (round(nr * 255), round(ng * 255), round(nb * 255))


def build_palette_from_track(audio_path: Path | None) -> GlassPalette:
    raw_r, raw_g, raw_b = extract_dominant_color(audio_path)
    acc_r, acc_g, acc_b = _shape_strong_accent(raw_r, raw_g, raw_b)
    accent_hex = _rgb_to_hex(acc_r, acc_g, acc_b)

    h, _, _ = colorsys.rgb_to_hsv(raw_r / 255.0, raw_g / 255.0, raw_b / 255.0)
    bg_r, bg_g, bg_b = colorsys.hsv_to_rgb(h, 0.34, 0.07)
    surf_r, surf_g, surf_b = colorsys.hsv_to_rgb(h, 0.32, 0.11)
    card_r, card_g, card_b = colorsys.hsv_to_rgb(h, 0.28, 0.16)

    bg_hex = _rgb_to_hex(round(bg_r * 255), round(bg_g * 255), round(bg_b * 255))
    surf_hex = _rgb_to_hex(
        round(surf_r * 255), round(surf_g * 255), round(surf_b * 255)
    )
    card_hex = _rgb_to_hex(
        round(card_r * 255), round(card_g * 255), round(card_b * 255)
    )

    luminance = 0.2126 * acc_r + 0.7152 * acc_g + 0.0722 * acc_b
    accent_text = "#090C10" if luminance > 145 else "#FFFFFF"

    return GlassPalette(
        window_bg=_with_alpha(bg_hex, "E0"),
        surface=_with_alpha(surf_hex, "A4"),
        card=_with_alpha(card_hex, "6B"),
        control_bg=_with_alpha(surf_hex, "52"),
        control_hover="#16FFFFFF",
        hairline="#1CFFFFFF",
        rim_light="#2EFFFFFF",
        accent=accent_hex,
        accent_soft=_with_alpha(accent_hex, "24"),
        accent_border=_with_alpha(accent_hex, "88"),
        accent_text=accent_text,
        text_primary="#FFFFFF",
        text_secondary="#D4D4D8",
        text_muted="#A1A1AA",
        text_dim="#6C7086",
    )


def extract_ambient_blobs(
    track_path: Path | None,
) -> tuple[str, str, str, str, str, str]:
    """Extract 6 predominant + contrasting hex colors for the organic animated backdrop."""
    default = ("#2E4A7D", "#1B2A4A", "#5C3A6B", "#1A3A4A", "#3D5A6C", "#4A2545")
    if track_path is None:
        return default
    try:
        import colorsys
        from PIL import Image
        from musicshelf.gui.covers import get_or_create_cover_file

        cover = get_or_create_cover_file(track_path)
        if cover is None or not cover.exists():
            return default

        with Image.open(cover) as img:
            rgb = img.convert("RGB").resize((80, 80))
            quantized = rgb.quantize(colors=12, method=Image.Quantize.MEDIANCUT)
            palette = quantized.getpalette() or []
            counts = sorted(quantized.getcolors() or [], reverse=True)

        candidates: list[tuple[int, int, int]] = []
        for _count, idx in counts:
            base = idx * 3
            if base + 2 >= len(palette):
                continue
            r, g, b = palette[base], palette[base + 1], palette[base + 2]
            h, l, s = colorsys.rgb_to_hls(r / 255.0, g / 255.0, b / 255.0)
            # Keep colors rich and clearly distinguishable without blinding highlights
            l = max(0.18, min(0.58, l))
            s = min(0.85, max(s * 1.25, 0.22 if s > 0.06 else s))
            nr, ng, nb = colorsys.hls_to_rgb(h, l, s)
            rgb_t = (int(nr * 255), int(ng * 255), int(nb * 255))
            # Avoid near-duplicates so the 6 blobs create real tonal depth
            if all(
                abs(rgb_t[0] - c[0]) + abs(rgb_t[1] - c[1]) + abs(rgb_t[2] - c[2]) > 45
                for c in candidates
            ):
                candidates.append(rgb_t)
            if len(candidates) == 6:
                break

        hex_colors = [f"#{r:02X}{g:02X}{b:02X}" for r, g, b in candidates]
        while len(hex_colors) < 6:
            hex_colors.append(
                hex_colors[len(hex_colors) % len(hex_colors)]
                if hex_colors
                else default[len(hex_colors)]
            )
        return (
            hex_colors[0],
            hex_colors[1],
            hex_colors[2],
            hex_colors[3],
            hex_colors[4],
            hex_colors[5],
        )
    except Exception:  # noqa: BLE001
        return default
