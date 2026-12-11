from __future__ import annotations

import io
import json
import shutil
import urllib.error
from pathlib import Path
from typing import Self

import pytest
from typer.testing import CliRunner

import musicshelf.cli
from musicshelf.cli import app
from musicshelf.lyrics import fetch_lyrics, write_lrc_file
from musicshelf.models import Song
from musicshelf.providers.youtube import YouTubeMusicProvider

runner = CliRunner()


class _FakeResponse:
    def __init__(self, payload: dict[str, object]) -> None:
        self._body = json.dumps(payload).encode("utf-8")

    def read(self) -> bytes:
        return self._body

    def __enter__(self) -> Self:
        return self

    def __exit__(self, *args: object) -> None:
        return None


def _song() -> Song:
    return Song(
        title="Let It Happen",
        artist="Tame Impala",
        album="Currents",
        source_id="dummy123",
        duration=467,
        source_url="https://music.youtube.com/watch?v=dummy123",
    )


def test_fetch_lyrics_returns_synced_and_plain(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    payload = {
        "instrumental": False,
        "syncedLyrics": "[00:10.00] It's always around me",
        "plainLyrics": "It's always around me",
    }
    monkeypatch.setattr(
        "musicshelf.lyrics.urllib.request.urlopen",
        lambda req, timeout=10: _FakeResponse(payload),
    )

    synced, plain = fetch_lyrics(_song())

    assert synced == "[00:10.00] It's always around me"
    assert plain == "It's always around me"


def test_fetch_lyrics_ignores_instrumental(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    payload = {
        "instrumental": True,
        "syncedLyrics": "[00:10.00] should be ignored",
    }
    monkeypatch.setattr(
        "musicshelf.lyrics.urllib.request.urlopen",
        lambda req, timeout=10: _FakeResponse(payload),
    )

    assert fetch_lyrics(_song()) == (None, None)


def test_fetch_lyrics_handles_404_silently(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    def raise_404(*args: object, **kwargs: object) -> None:
        raise urllib.error.HTTPError(
            "https://lrclib.net/api/get", 404, "Not Found", {}, io.BytesIO(b"")
        )

    monkeypatch.setattr("musicshelf.lyrics.urllib.request.urlopen", raise_404)

    assert fetch_lyrics(_song()) == (None, None)


def test_write_lrc_file_creates_sidecar(tmp_path: Path) -> None:
    audio = tmp_path / "01 - Let It Happen.m4a"
    audio.touch()

    lrc = write_lrc_file(audio, "[00:10.00] It's always around me")

    assert lrc == tmp_path / "01 - Let It Happen.lrc"
    assert lrc.read_text(encoding="utf-8") == "[00:10.00] It's always around me\n"


def test_cli_writes_lrc_and_respects_no_lyrics(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    song = _song()
    monkeypatch.setattr(YouTubeMusicProvider, "inspect_song", lambda self, url: song)

    def fake_download_track(
        self: YouTubeMusicProvider, target_song: Song, temp_dir: Path
    ) -> Song:
        raw = temp_dir / "raw.m4a"
        raw.write_bytes(b"audio")
        target_song.download_path = raw
        return target_song

    def fake_convert(source: Path, fmt: object, temp_dir: Path) -> Path:
        converted = temp_dir / "converted.m4a"
        shutil.copyfile(source, converted)
        return converted

    calls: list[str] = []

    def fake_fetch_lyrics(target_song: Song) -> tuple[str | None, str | None]:
        calls.append(target_song.title)
        return "[00:10.00] Line", "Line"

    monkeypatch.setattr(YouTubeMusicProvider, "download_track", fake_download_track)
    monkeypatch.setattr(musicshelf.cli, "convert", fake_convert)
    monkeypatch.setattr(musicshelf.cli, "write_metadata", lambda s: None)
    monkeypatch.setattr(musicshelf.cli, "fetch_lyrics", fake_fetch_lyrics)

    url = "https://music.youtube.com/watch?v=dummy123"
    result_no_lyrics = runner.invoke(app, [url, "-d", str(tmp_path), "--no-lyrics"])
    assert result_no_lyrics.exit_code == 0, result_no_lyrics.stdout
    assert calls == []
    assert not (tmp_path / "Tame Impala" / "Currents" / "Let It Happen.lrc").exists()

    result_with_lyrics = runner.invoke(app, [url, "-d", str(tmp_path), "--overwrite"])
    assert result_with_lyrics.exit_code == 0, result_with_lyrics.stdout
    assert calls == ["Let It Happen"]
    assert (tmp_path / "Tame Impala" / "Currents" / "Let It Happen.lrc").exists()
