from __future__ import annotations

import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor, as_completed
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path

from musicshelf.converter import AudioFormat, convert as default_convert
from musicshelf.exceptions import MusicShelfError
from musicshelf.lyrics import fetch_lyrics as default_fetch_lyrics
from musicshelf.lyrics import write_lrc_file
from musicshelf.metadata import save_album_cover, write_metadata as default_write_metadata
from musicshelf.models import Song
from musicshelf.organizer import get_target_path, organize
from musicshelf.providers import MusicProvider


@dataclass(slots=True)
class PipelineCallbacks:
    """UI-agnostic hooks for CLI or GUI (Qt/QML) progress reporting."""

    on_skip: Callable[[Song, Path], None] | None = None
    on_download_start: Callable[[int, str], None] | None = None
    on_download_progress: Callable[[Song], None] | None = None
    on_download_finish: Callable[[], None] | None = None
    on_download_warning: Callable[[str], None] | None = None
    on_track_start: Callable[[Song], None] | None = None
    on_track_converted: Callable[[Song, Path], None] | None = None
    on_track_metadata: Callable[[Song], None] | None = None
    on_track_lyrics: Callable[[Song, Path], None] | None = None
    on_track_organized: Callable[[Song, Path], None] | None = None
    on_track_error: Callable[[Song, Exception], None] | None = None


@dataclass(slots=True)
class PipelineResult:
    downloaded: int = 0
    processed: int = 0
    skipped: int = 0
    failed: int = 0
    organized_paths: list[Path] = field(default_factory=list)


def partition_songs(
    songs: list[Song],
    directory: Path,
    fmt: AudioFormat,
    overwrite: bool = False,
    on_skip: Callable[[Song, Path], None] | None = None,
) -> tuple[list[Song], int]:
    """Split songs into pending downloads and already-present tracks."""
    pending: list[Song] = []
    skipped = 0

    for song in songs:
        target = get_target_path(song, directory, f".{fmt.value}")
        if target.exists() and not overwrite:
            if on_skip is not None:
                on_skip(song, target)
            skipped += 1
        else:
            pending.append(song)

    return pending, skipped


@contextmanager
def temporary_workdir(temp_dir: Path | None) -> Iterator[Path]:
    """Use the caller's work dir or create one only when it is needed."""
    if temp_dir is not None:
        yield temp_dir
        return

    with tempfile.TemporaryDirectory(prefix="musicshelf-") as created:
        yield Path(created)


def process_songs(
    provider: MusicProvider,
    songs: list[Song],
    fmt: AudioFormat,
    directory: Path,
    *,
    temp_dir: Path | None = None,
    overwrite: bool = False,
    lyrics: bool = True,
    callbacks: PipelineCallbacks | None = None,
    convert_fn: Callable[[Path, AudioFormat, Path], Path] = default_convert,
    write_metadata_fn: Callable[[Song], None] = default_write_metadata,
    fetch_lyrics_fn: Callable[[Song], tuple[str | None, str | None]] = default_fetch_lyrics,
) -> PipelineResult:
    """Run the full download -> convert -> lyrics -> metadata -> organize pipeline."""
    cb = callbacks or PipelineCallbacks()
    pending, skipped = partition_songs(
        songs, directory, fmt, overwrite=overwrite, on_skip=cb.on_skip
    )
    result = PipelineResult(skipped=skipped)

    if not pending:
        return result

    with temporary_workdir(temp_dir) as work_dir:
        if cb.on_download_start is not None:
            cb.on_download_start(len(pending), provider.name)

        try:
            downloaded_batch = provider.download_tracks(
                pending,
                work_dir,
                on_progress=cb.on_download_progress,
            )
        except MusicShelfError as e:
            downloaded_batch = pending
            if cb.on_download_warning is not None:
                cb.on_download_warning(f"Download failed: {e}")
        except Exception as e:  # noqa: BLE001 - provider failures are non-fatal
            downloaded_batch = pending
            if cb.on_download_warning is not None:
                cb.on_download_warning(f"Download failed: {e}")
        finally:
            if cb.on_download_finish is not None:
                cb.on_download_finish()

        usable: list[Song] = []
        for song in downloaded_batch:
            if song.download_path and song.download_path.exists():
                usable.append(song)
            else:
                result.failed += 1
                if cb.on_download_warning is not None:
                    cb.on_download_warning(f"Download failed for '{song.title}'")

        result.downloaded = len(usable)
        if not usable:
            return result

        cb_lock = threading.Lock()
        organized_by_idx: dict[int, Path] = {}

        def _process_one(idx: int, song: Song) -> tuple[int, Path | None, Exception | None]:
            if cb.on_track_start is not None:
                with cb_lock:
                    cb.on_track_start(song)
            try:
                if song.download_path:
                    song.final_path = convert_fn(song.download_path, fmt, work_dir)
                    if cb.on_track_converted is not None:
                        with cb_lock:
                            cb.on_track_converted(song, song.final_path)

                if song.final_path:
                    if lyrics:
                        synced, plain = fetch_lyrics_fn(song)
                        song.synced_lyrics = synced
                        song.lyrics = plain
                    write_metadata_fn(song)
                    if cb.on_track_metadata is not None:
                        with cb_lock:
                            cb.on_track_metadata(song)

                if song.final_path:
                    target = organize(song, directory)
                    save_album_cover(song.cover_url, target.parent)
                    if lyrics and song.synced_lyrics:
                        lrc_path = write_lrc_file(target, song.synced_lyrics)
                        if cb.on_track_lyrics is not None:
                            with cb_lock:
                                cb.on_track_lyrics(song, lrc_path)
                    if cb.on_track_organized is not None:
                        with cb_lock:
                            cb.on_track_organized(song, target)
                    return idx, target, None
                return idx, None, None
            except Exception as e:  # noqa: BLE001 - isolate per-track failures
                if cb.on_track_error is not None:
                    with cb_lock:
                        cb.on_track_error(song, e)
                return idx, None, e

        workers = min(4, len(usable))
        with ThreadPoolExecutor(max_workers=workers) as executor:
            futures = [
                executor.submit(_process_one, idx, song)
                for idx, song in enumerate(usable)
            ]
            for future in as_completed(futures):
                idx, target, err = future.result()
                if err is not None:
                    result.failed += 1
                elif target is not None:
                    result.processed += 1
                    organized_by_idx[idx] = target

        result.organized_paths = [
            organized_by_idx[i] for i in sorted(organized_by_idx)
        ]

    return result
