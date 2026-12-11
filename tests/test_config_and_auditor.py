from __future__ import annotations

from pathlib import Path

import pytest

from musicshelf.auditor import audit_library
from musicshelf.config import MusicShelfConfig, load_config, save_config
from musicshelf.converter import AudioFormat
from musicshelf.exceptions import ValidationError


def test_load_config_returns_defaults_when_missing(tmp_path: Path) -> None:
    cfg = load_config(tmp_path / "missing.toml")
    assert cfg == MusicShelfConfig(
        directory=Path("."),
        format=AudioFormat.M4A,
        overwrite=False,
        lyrics=True,
    )


def test_save_and_load_config_roundtrip(tmp_path: Path) -> None:
    cfg_path = tmp_path / "musicshelf" / "config.toml"
    original = MusicShelfConfig(
        directory=tmp_path / "Music",
        format=AudioFormat.FLAC,
        overwrite=True,
        lyrics=False,
    )

    save_config(original, cfg_path)
    loaded = load_config(cfg_path)

    assert loaded == original


def test_load_config_rejects_invalid_format(tmp_path: Path) -> None:
    cfg_path = tmp_path / "config.toml"
    cfg_path.write_text('format = "invalid"\n', encoding="utf-8")

    with pytest.raises(ValidationError, match="Invalid format"):
        load_config(cfg_path)


def test_audit_library_raises_for_missing_directory(tmp_path: Path) -> None:
    with pytest.raises(ValidationError, match="does not exist"):
        audit_library(tmp_path / "nope")


def test_audit_library_detects_misplaced_and_corrupted_files(tmp_path: Path) -> None:
    misplaced = tmp_path / "loose.mp3"
    misplaced.write_bytes(b"not audio")

    nested = tmp_path / "Artist" / "Album" / "track.flac"
    nested.parent.mkdir(parents=True)
    nested.write_bytes(b"corrupt")

    report = audit_library(tmp_path)

    assert report.total_files == 2
    reasons = {str(issue.path): issue.reason for issue in report.issues}
    assert "Incorrect structure" in reasons["loose.mp3"]
    assert reasons["Artist/Album/track.flac"] in {
        "File corrupted or format not recognized by Mutagen",
        "Error reading file",
    }
