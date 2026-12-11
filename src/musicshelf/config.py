from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass
from pathlib import Path

from musicshelf.converter import AudioFormat
from musicshelf.exceptions import ValidationError


@dataclass(slots=True)
class MusicShelfConfig:
    directory: Path = Path(".")
    format: AudioFormat = AudioFormat.M4A
    overwrite: bool = False
    lyrics: bool = True


def get_config_path() -> Path:
    xdg_home = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg_home).expanduser() if xdg_home else Path.home() / ".config"
    return base / "musicshelf" / "config.toml"


def load_config(path: Path | None = None) -> MusicShelfConfig:
    config_path = path or get_config_path()
    if not config_path.exists():
        return MusicShelfConfig()

    try:
        raw = tomllib.loads(config_path.read_text(encoding="utf-8"))
    except (OSError, tomllib.TOMLDecodeError) as e:
        raise ValidationError(f"Invalid config file '{config_path}': {e}") from None

    directory = Path(str(raw.get("directory", "."))).expanduser()

    raw_format = str(raw.get("format", AudioFormat.M4A.value)).lower()
    try:
        fmt = AudioFormat(raw_format)
    except ValueError:
        valid = ", ".join(f.value for f in AudioFormat)
        raise ValidationError(
            f"Invalid format '{raw_format}' in config. Valid formats: {valid}."
        ) from None

    overwrite = bool(raw.get("overwrite", False))
    lyrics = bool(raw.get("lyrics", True))

    return MusicShelfConfig(
        directory=directory,
        format=fmt,
        overwrite=overwrite,
        lyrics=lyrics,
    )


def save_config(config: MusicShelfConfig, path: Path | None = None) -> Path:
    config_path = path or get_config_path()
    config_path.parent.mkdir(parents=True, exist_ok=True)

    escaped_dir = str(config.directory).replace("\\", "\\\\").replace('"', '\\"')
    content = (
        f'directory = "{escaped_dir}"\n'
        f'format = "{config.format.value}"\n'
        f"overwrite = {'true' if config.overwrite else 'false'}\n"
        f"lyrics = {'true' if config.lyrics else 'false'}\n"
    )
    config_path.write_text(content, encoding="utf-8")
    return config_path
