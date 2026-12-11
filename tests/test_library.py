from __future__ import annotations

import os
from pathlib import Path

import pytest

from musicshelf.exceptions import ValidationError
from musicshelf.library import LibraryIndex


def _create_track(root: Path, artist: str, album: str, filename: str) -> Path:
    target = root / artist / album / filename
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(b"fake audio")
    return target


def test_scan_raises_for_missing_directory(tmp_path: Path) -> None:
    with LibraryIndex(tmp_path / "lib.db") as index:
        with pytest.raises(ValidationError, match="does not exist"):
            index.scan(tmp_path / "missing")


def test_scan_indexes_tracks_lrc_and_skips_unchanged(tmp_path: Path) -> None:
    music_dir = tmp_path / "Music"
    track1 = _create_track(music_dir, "Tame Impala", "Currents", "01 - Let It Happen.m4a")
    lrc1 = track1.with_suffix(".lrc")
    lrc1.write_text("[00:10.00] Line\n", encoding="utf-8")
    _create_track(music_dir, "Daft Punk", "Discovery", "01 - One More Time.flac")

    with LibraryIndex(tmp_path / "lib.db") as index:
        first = index.scan(music_dir)
        assert first.scanned == 2
        assert first.added == 2
        assert first.updated == 0
        assert first.skipped == 0

        second = index.scan(music_dir)
        assert second.scanned == 2
        assert second.added == 0
        assert second.skipped == 2

        assert index.list_artists() == ["Daft Punk", "Tame Impala"]
        assert index.list_albums() == [
            ("Discovery", "Daft Punk", None),
            ("Currents", "Tame Impala", None),
        ]

        results = index.list_tracks(query="Let It Happen")
        assert len(results) == 1
        assert results[0].lrc_path == lrc1


def test_scan_updates_modified_and_prunes_deleted(tmp_path: Path) -> None:
    music_dir = tmp_path / "Music"
    track = _create_track(music_dir, "Artist", "Album", "Song.m4a")

    with LibraryIndex(tmp_path / "lib.db") as index:
        index.scan(music_dir)

        stat = track.stat()
        os.utime(track, ns=(stat.st_atime_ns, stat.st_mtime_ns + 1_000_000_000))
        updated = index.scan(music_dir)
        assert updated.updated == 1

        track.unlink()
        pruned = index.scan(music_dir)
        assert pruned.removed == 1
        assert index.list_tracks() == []
