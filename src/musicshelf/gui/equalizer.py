from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from pathlib import Path

EQ_FREQUENCIES: tuple[int, ...] = (
    32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000
)
EQ_LABELS: tuple[str, ...] = (
    "32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"
)

EQ_PRESETS: dict[str, list[float]] = {
    "Flat":       [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    "Bass Boost": [6.0, 5.0, 3.5, 1.5, 0.0, 0.0, 0.0, 0.5, 1.0, 1.5],
    "Vocal":      [-2.0, -1.5, 0.0, 2.0, 4.0, 4.0, 3.0, 1.5, 0.0, -1.0],
    "Rock":       [4.5, 3.0, 1.0, -1.0, -0.5, 1.0, 2.5, 3.5, 4.0, 3.5],
    "Electronic": [5.0, 4.0, 1.5, 0.0, -1.5, 1.0, 2.5, 3.5, 4.5, 5.0],
    "Acoustic":   [2.5, 2.0, 1.0, 0.5, 1.5, 1.5, 2.0, 2.5, 2.0, 1.5],
    "Late Night": [-3.0, -1.5, 0.5, 1.5, 2.0, 1.5, 1.0, 0.0, -1.5, -2.5],
}


def _get_eq_config_path() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg).expanduser() if xdg else Path.home() / ".config"
    return base / "musicshelf" / "equalizer.json"


@dataclass(slots=True)
class EqualizerState:
    enabled: bool = False
    preamp_db: float = 0.0
    gains: list[float] = field(default_factory=lambda: [0.0] * len(EQ_FREQUENCIES))
    preset: str = "Flat"
    custom_presets: dict[str, list[float]] = field(default_factory=dict)


def _clamp_db(value: float) -> float:
    return round(max(-12.0, min(12.0, float(value))), 1)


def load_eq_state(path: Path | None = None) -> EqualizerState:
    target = path or _get_eq_config_path()
    if not target.exists():
        return EqualizerState()
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return EqualizerState()
        raw_gains = data.get("gains", [])
        gains = [_clamp_db(g) for g in raw_gains[: len(EQ_FREQUENCIES)]]
        while len(gains) < len(EQ_FREQUENCIES):
            gains.append(0.0)
        raw_custom = data.get("custom_presets", {})
        custom_presets: dict[str, list[float]] = {}
        if isinstance(raw_custom, dict):
            for k, v in raw_custom.items():
                if isinstance(k, str) and isinstance(v, list):
                    cleaned = [_clamp_db(g) for g in v[: len(EQ_FREQUENCIES)]]
                    while len(cleaned) < len(EQ_FREQUENCIES):
                        cleaned.append(0.0)
                    custom_presets[k.strip()] = cleaned
        return EqualizerState(
            enabled=bool(data.get("enabled", False)),
            preamp_db=_clamp_db(float(data.get("preamp_db", 0.0))),
            gains=gains,
            preset=str(data.get("preset", "Custom")),
            custom_presets=custom_presets,
        )
    except (OSError, ValueError, TypeError):
        return EqualizerState()


def save_eq_state(state: EqualizerState, path: Path | None = None) -> None:
    target = path or _get_eq_config_path()
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "enabled": state.enabled,
            "preamp_db": state.preamp_db,
            "gains": state.gains,
            "preset": state.preset,
            "custom_presets": state.custom_presets,
        }
        target.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    except OSError:
        pass


def effective_gains(state: EqualizerState) -> list[float]:
    """Return active per-band gains (all 0.0 dB when bypassed)."""
    if not state.enabled:
        return [0.0] * len(EQ_FREQUENCIES)
    return [float(g) for g in state.gains]


def effective_preamp(state: EqualizerState) -> float:
    """Return active preamp in dB (0.0 dB when bypassed)."""
    return float(state.preamp_db) if state.enabled else 0.0


def build_mpv_af_string(state: EqualizerState) -> str:
    """Build a persistent labeled mpv filter chain updatable live via af-command."""
    preamp = effective_preamp(state)
    gains = effective_gains(state)
    filters = [f"@eq_pre:lavfi=[volume={preamp:.1f}dB]"]
    filters.extend(
        f"@eq{idx}:lavfi=[equalizer=f={freq}:t=q:w=1.41:g={gain:.1f}]"
        for idx, (freq, gain) in enumerate(zip(EQ_FREQUENCIES, gains, strict=True))
    )
    # Soft limiter prevents digital clipping when bands are boosted
    filters.append("@eq_lim:lavfi=[alimiter=limit=0.95:attack=5:release=50]")
    return ",".join(filters)
