from __future__ import annotations

import shutil
from pathlib import Path

from musicshelf.converter import AudioFormat
from musicshelf.models import Song
from musicshelf.pipeline import PipelineCallbacks, process_songs
from musicshelf.providers.base import MusicProvider, UrlType


class _DummyProvider(MusicProvider):
    @property
    def name(self) -> str:
        return "Dummy"

    @property
    def supported_hosts(self) -> set[str]:
        return {"example.com"}

    def detect_url_type(self, url: str) -> UrlType:
        return UrlType.SONG

    def validate_url(self, url: str) -> UrlType:
        return UrlType.SONG

    def inspect_song(self, url: str) -> Song:
        raise NotImplementedError

    def inspect_album(self, url: str) -> list[Song]:
        raise NotImplementedError

    def download_track(self, song: Song, temp_dir: Path) -> Song:
        raw = temp_dir / f"{song.source_id}.m4a"
        raw.write_bytes(b"audio")
        song.download_path = raw
        return song


def test_pipeline_runs_headless_and_emits_callbacks(tmp_path: Path) -> None:
    songs = [
        Song(title="One", artist="Artist", album="Album", source_id="1", track=1),
        Song(title="Two", artist="Artist", album="Album", source_id="2", track=2),
    ]
    events: list[str] = []

    callbacks = PipelineCallbacks(
        on_download_start=lambda total, name: events.append(f"dl_start:{total}:{name}"),
        on_download_progress=lambda s: events.append(f"dl_prog:{s.title}"),
        on_download_finish=lambda: events.append("dl_finish"),
        on_track_organized=lambda s, p: events.append(f"org:{s.title}"),
        on_track_lyrics=lambda s, p: events.append(f"lrc:{p.name}"),
    )

    def fake_convert(src: Path, fmt: AudioFormat, work_dir: Path) -> Path:
        dst = work_dir / f"{src.stem}-conv.{fmt.value}"
        shutil.copyfile(src, dst)
        return dst

    result = process_songs(
        _DummyProvider(),
        songs,
        AudioFormat.M4A,
        tmp_path,
        callbacks=callbacks,
        convert_fn=fake_convert,
        write_metadata_fn=lambda s: None,
        fetch_lyrics_fn=lambda s: ("[00:01.00] Hi", "Hi"),
    )

    assert result.downloaded == 2
    assert result.processed == 2
    assert result.skipped == 0
    assert result.failed == 0
    assert len(result.organized_paths) == 2
    assert "dl_start:2:Dummy" in events
    assert "dl_finish" in events
    assert "org:One" in events
    assert "lrc:01 - One.lrc" in events
