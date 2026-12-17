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


def test_favorites_and_local_playlists(tmp_path: Path) -> None:
    music_dir = tmp_path / "Music"
    track1 = _create_track(music_dir, "Artist", "Album", "01 - One.m4a")
    track2 = _create_track(music_dir, "Artist", "Album", "02 - Two.m4a")

    with LibraryIndex(tmp_path / "lib.db") as index:
        index.scan(music_dir)

        assert index.toggle_favorite(track1) is True
        assert [t.path for t in index.list_favorites()] == [track1]
        assert index.toggle_favorite(track1) is False
        assert index.list_favorites() == []

        pl_id = index.create_playlist("Night Drive")
        assert pl_id is not None
        assert index.add_to_playlist(pl_id, track1) is True
        assert index.add_to_playlist(pl_id, track2) is True
        assert [t.path for t in index.list_playlist_tracks(pl_id)] == [track1, track2]

        index.remove_from_playlist(pl_id, track1)
        assert [t.path for t in index.list_playlist_tracks(pl_id)] == [track2]

        index.delete_playlist(pl_id)
        assert index.list_playlists() == []


def test_add_many_to_playlist_preserves_order_and_skips_duplicates(tmp_path: Path) -> None:
    music_dir = tmp_path / "Music"
    track1 = _create_track(music_dir, "Artist", "Album", "01 - One.m4a")
    track2 = _create_track(music_dir, "Artist", "Album", "02 - Two.m4a")
    track3 = _create_track(music_dir, "Artist", "Album", "03 - Three.m4a")

    with LibraryIndex(tmp_path / "lib.db") as index:
        index.scan(music_dir)
        pl_id = index.create_playlist("Full Album")
        assert pl_id is not None

        assert index.add_to_playlist(pl_id, track2) is True
        added = index.add_many_to_playlist(pl_id, [track1, track2, track3])
        assert added == 2
        assert [t.path for t in index.list_playlist_tracks(pl_id)] == [
            track2,
            track1,
            track3,
        ]


def test_search_tracks_and_listening_stats(tmp_path: Path) -> None:
    music_dir = tmp_path / "Music"
    t1 = _create_track(music_dir, "Parannoul", "After the Night", "01 - Polaris.m4a")
    t2 = _create_track(music_dir, "Unwound", "Leaves Turn Inside You", "01 - Radio Gra.m4a")

    with LibraryIndex(tmp_path / "lib.db") as index:
        index.scan(music_dir)
        found = index.search_tracks("polaris")
        assert [t.path for t in found] == [t1]

        tracks = {t.path: t for t in index.list_tracks()}
        index.record_play(tracks[t1])
        index.record_play(tracks[t1])
        index.record_play(tracks[t2])

        stats = index.get_listening_stats(days=30)
        assert stats["totalPlays"] == 3
        assert stats["uniqueTracks"] == 2
        assert stats["topArtists"][0] == {"artist": "Parannoul", "plays": 2}
        assert stats["topTracks"][0]["path"] == str(t1)
