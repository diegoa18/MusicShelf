from __future__ import annotations

import tempfile  # noqa: F401 - kept for test monkeypatch compatibility
from pathlib import Path
from typing import Annotated

import typer
from rich import print
from rich.console import Console
from rich.progress import BarColumn, Progress, TaskID, TaskProgressColumn, TextColumn
from rich.table import Table

from musicshelf.auditor import audit_library
from musicshelf.config import load_config
from musicshelf.converter import AudioFormat, convert
from musicshelf.exceptions import MusicShelfError
from musicshelf.lyrics import fetch_lyrics
from musicshelf.metadata import write_metadata
from musicshelf.models import Song
from musicshelf.organizer import get_target_path
from musicshelf.pipeline import PipelineCallbacks, PipelineResult, process_songs
from musicshelf.providers import MusicProvider, UrlType, get_provider

console = Console()
app = typer.Typer(add_completion=False)


def _print_summary(result: PipelineResult) -> None:
    print(
        f"\n[bold]Summary:[/bold] Downloaded: {result.downloaded} | "
        f"Processed: {result.processed} | Skipped: {result.skipped}"
    )


def _on_skip(song: Song, target: Path) -> None:
    console.print(
        f"  [yellow]↷ Skipping (already exists in the library):[/yellow] {target}",
        soft_wrap=True,
    )


def _render_audit(directory: Path) -> None:
    try:
        report = audit_library(directory)
    except MusicShelfError as e:
        console.print(f"[bold red]✖ Error:[/bold red] {e}")
        return

    console.print(
        f"[bold cyan]🔎 Auditing library at:[/bold cyan] {report.directory}\n"
    )

    if not report.issues:
        console.print(
            f"[bold green]✔ Your library is spotless![/bold green] "
            f"({report.total_files} files checked)"
        )
        return

    console.print(
        f"[bold red]⚠ Found {len(report.issues)} anomalies in "
        f"{report.total_files} files:[/bold red]"
    )
    table = Table(show_header=True, header_style="bold magenta")
    table.add_column("File", style="dim")
    table.add_column("Issue", style="red")

    for issue in report.issues:
        table.add_row(str(issue.path), issue.reason)

    console.print(table)


def _process_song(
    provider: MusicProvider,
    url: str,
    fmt: AudioFormat,
    directory: Path,
    temp_dir: Path | None = None,
    overwrite: bool = False,
    lyrics: bool = True,
) -> None:
    with console.status(
        f"[bold cyan]Fetching metadata from {provider.name}...[/bold cyan]"
    ):
        song = provider.inspect_song(url)

    status_ctx: object | None = None

    def on_download_start(total: int, provider_name: str) -> None:
        nonlocal status_ctx
        ctx = console.status(
            f"[bold cyan]Downloading audio from {provider_name}...[/bold cyan]"
        )
        ctx.__enter__()
        status_ctx = ctx

    def on_download_finish() -> None:
        nonlocal status_ctx
        if status_ctx is not None:
            status_ctx.__exit__(None, None, None)  # type: ignore[union-attr]
            status_ctx = None

    def on_track_start(s: Song) -> None:
        print(f"[bold]Title:[/bold] {s.title}")
        print(f"[bold]Artist:[/bold] {s.artist}")
        print(f"[bold]Album:[/bold] {s.album}")
        print(f"[bold]Track:[/bold] {s.track}")
        print(f"[bold]Year:[/bold] {s.year}")
        print(f"[bold]Duration:[/bold] {s.duration}")

    callbacks = PipelineCallbacks(
        on_skip=_on_skip,
        on_download_start=on_download_start,
        on_download_finish=on_download_finish,
        on_track_start=on_track_start,
        on_track_converted=lambda s, p: print(f"[green]Converted:[/green] {p}"),
        on_track_metadata=lambda s: print(
            f"[green]Metadata written:[/green] {s.final_path}"
        ),
        on_track_lyrics=lambda s, p: print(f"[green]Lyrics saved:[/green] {p}"),
        on_track_organized=lambda s, t: print(f"[green]Organized:[/green] {t}"),
        on_track_error=lambda s, e: print(
            f"[red]Failed to process {s.title}: {e}[/red]"
        ),
    )

    result = process_songs(
        provider,
        [song],
        fmt,
        directory,
        temp_dir=temp_dir,
        overwrite=overwrite,
        lyrics=lyrics,
        callbacks=callbacks,
        convert_fn=convert,
        write_metadata_fn=write_metadata,
        fetch_lyrics_fn=fetch_lyrics,
    )

    if result.skipped == 1 and result.downloaded == 0:
        print("[green]Track is already in the library.[/green]")
    elif result.downloaded == 0:
        print(
            "[bold red]Error: No audio could be downloaded for this track.[/bold red]"
        )

    _print_summary(result)


def _run_batch_cli(
    provider: MusicProvider,
    songs: list[Song],
    fmt: AudioFormat,
    directory: Path,
    *,
    kind: str,
    temp_dir: Path | None = None,
    overwrite: bool = False,
    lyrics: bool = True,
) -> None:
    progress_ctx: Progress | None = None
    task_id: TaskID | None = None
    header_printed = False

    def on_download_start(total: int, provider_name: str) -> None:
        nonlocal progress_ctx, task_id
        progress_ctx = Progress(
            TextColumn("[progress.description]{task.description}"),
            BarColumn(),
            TaskProgressColumn(),
            transient=True,
            console=console,
        )
        progress_ctx.__enter__()
        task_id = progress_ctx.add_task(
            f"[green]Downloading {total} track(s) from {provider_name}...",
            total=total,
        )

    def on_download_progress(song: Song) -> None:
        if progress_ctx is not None and task_id is not None:
            progress_ctx.update(task_id, description=f"[green]Downloaded: {song.title}")
            progress_ctx.advance(task_id)

    def on_download_finish() -> None:
        nonlocal progress_ctx, task_id
        if progress_ctx is not None:
            progress_ctx.__exit__(None, None, None)
            progress_ctx = None
            task_id = None

    def on_track_start(song: Song) -> None:
        nonlocal header_printed
        if not header_printed:
            print("\n[bold cyan]Processing and organizing tracks...[/bold cyan]")
            header_printed = True
        if kind == "playlist":
            print(f"\n[bold]  → {song.artist} — {song.album}: {song.title}[/bold]")
        else:
            print(f"\n[bold]  → {song.title}[/bold]")

    callbacks = PipelineCallbacks(
        on_skip=_on_skip,
        on_download_start=on_download_start,
        on_download_progress=on_download_progress,
        on_download_finish=on_download_finish,
        on_download_warning=lambda msg: print(f"\n  [yellow]→ Warning: {msg}[/yellow]"),
        on_track_start=on_track_start,
        on_track_organized=lambda s, t: print(f"  [green]→ {t}[/green]"),
        on_track_error=lambda s, e: print(
            f"  [red]→ Failed to process {s.title}: {e}[/red]"
        ),
    )

    result = process_songs(
        provider,
        songs,
        fmt,
        directory,
        temp_dir=temp_dir,
        overwrite=overwrite,
        lyrics=lyrics,
        callbacks=callbacks,
        convert_fn=convert,
        write_metadata_fn=write_metadata,
        fetch_lyrics_fn=fetch_lyrics,
    )

    if result.skipped == len(songs) and result.downloaded == 0:
        print("\n[green]All tracks are already in the library.[/green]")
        _print_summary(result)
        return

    if result.downloaded == 0:
        print(
            f"\n[bold red]Error: No tracks could be downloaded from this "
            f"{kind}.[/bold red]"
        )
        _print_summary(result)
        return

    _print_summary(result)
    print(f"\n[bold green]✔ {kind.capitalize()} processing complete![/bold green]")


def _process_album(
    provider: MusicProvider,
    url: str,
    fmt: AudioFormat,
    directory: Path,
    temp_dir: Path | None = None,
    overwrite: bool = False,
    lyrics: bool = True,
) -> None:
    with console.status(
        f"[bold cyan]Fetching album metadata from {provider.name}...[/bold cyan]"
    ):
        songs = provider.inspect_album(url)

    print(f"[bold]Album:[/bold] {songs[0].album}")
    print(f"[bold]Artist:[/bold] {songs[0].artist}")
    print(f"[bold]Year:[/bold] {songs[0].year}")
    print(f"[bold]Tracks found:[/bold] {len(songs)}")

    _run_batch_cli(
        provider,
        songs,
        fmt,
        directory,
        kind="album",
        temp_dir=temp_dir,
        overwrite=overwrite,
        lyrics=lyrics,
    )


def _process_playlist(
    provider: MusicProvider,
    url: str,
    fmt: AudioFormat,
    directory: Path,
    temp_dir: Path | None = None,
    overwrite: bool = False,
    lyrics: bool = True,
) -> None:
    with console.status(
        f"[bold cyan]Fetching playlist metadata from {provider.name}...[/bold cyan]"
    ):
        songs = provider.inspect_playlist(url)

    if not songs:
        print("[yellow]No tracks found in this playlist.[/yellow]")
        return

    artists = {song.artist for song in songs}
    albums = {(song.artist, song.album) for song in songs}

    print(f"[bold]Playlist:[/bold] {url}")
    print(f"[bold]Tracks found:[/bold] {len(songs)}")
    print(f"[bold]Artists:[/bold] {len(artists)}")
    print(f"[bold]Albums:[/bold] {len(albums)}")

    _run_batch_cli(
        provider,
        songs,
        fmt,
        directory,
        kind="playlist",
        temp_dir=temp_dir,
        overwrite=overwrite,
        lyrics=lyrics,
    )


def _preview_song(
    provider: MusicProvider,
    url: str,
    fmt: AudioFormat,
    directory: Path,
) -> None:
    song = provider.inspect_song(url)
    target = get_target_path(song, directory, f".{fmt.value}")

    print("[bold]Dry run[/bold]")
    print(f"[bold]Provider:[/bold] {provider.name}")
    print(f"[bold]Title:[/bold] {song.title}")
    print(f"[bold]Artist:[/bold] {song.artist}")
    print(f"[bold]Album:[/bold] {song.album}")
    print(f"[bold]Track:[/bold] {song.track}")
    print(f"[bold]Year:[/bold] {song.year}")
    print(f"[bold]Duration:[/bold] {song.duration}")
    print(f"[bold]Format:[/bold] {fmt.value}")
    print(f"[bold]Output:[/bold] {target}")


def _preview_album(
    provider: MusicProvider,
    url: str,
    fmt: AudioFormat,
    directory: Path,
) -> None:
    songs = provider.inspect_album(url)

    print("[bold]Dry run[/bold]")
    print(f"[bold]Provider:[/bold] {provider.name}")
    print(f"[bold]Album:[/bold] {songs[0].album}")
    print(f"[bold]Artist:[/bold] {songs[0].artist}")
    print(f"[bold]Year:[/bold] {songs[0].year}")
    print(f"[bold]Tracks:[/bold] {len(songs)}")

    for song in songs:
        target = get_target_path(song, directory, f".{fmt.value}")
        print(f"  → {target}")


def _preview_playlist(
    provider: MusicProvider,
    url: str,
    fmt: AudioFormat,
    directory: Path,
) -> None:
    songs = provider.inspect_playlist(url)

    artists = {song.artist for song in songs}
    albums = {(song.artist, song.album) for song in songs}

    print("[bold]Dry run[/bold]")
    print(f"[bold]Provider:[/bold] {provider.name}")
    print(f"[bold]Tracks:[/bold] {len(songs)}")
    print(f"[bold]Artists:[/bold] {len(artists)}")
    print(f"[bold]Albums:[/bold] {len(albums)}")

    for song in songs:
        target = get_target_path(song, directory, f".{fmt.value}")
        console.print(f"  → {target}", soft_wrap=True)


@app.command()
def main(
    url: Annotated[
        str | None,
        typer.Argument(help="Track, album, or playlist URL from a supported provider"),
    ] = None,
    format: Annotated[
        AudioFormat | None,
        typer.Option("-f", "--format", help="Output audio format"),
    ] = None,
    directory: Annotated[
        Path | None,
        typer.Option(
            "-d", "--directory", help="Output directory for organized library"
        ),
    ] = None,
    dry_run: Annotated[
        bool,
        typer.Option(
            "--dry-run",
            help="Preview changes without downloading or modifying files",
        ),
    ] = False,
    overwrite: Annotated[
        bool | None,
        typer.Option(
            "--overwrite/--no-overwrite",
            help="Overwrite existing files in the library",
        ),
    ] = None,
    lyrics: Annotated[
        bool | None,
        typer.Option(
            "--lyrics/--no-lyrics",
            help="Fetch synced lyrics from LRCLIB, embed them, and save .lrc files",
        ),
    ] = None,
    audit: Annotated[
        bool,
        typer.Option(
            "--audit",
            help="Audit the current library for misplaced or corrupted files",
        ),
    ] = False,
) -> None:
    try:
        cfg = load_config()
    except MusicShelfError as e:
        print(f"[red]Error:[/red] {e}")
        raise typer.Exit(1)

    resolved_format = format if format is not None else cfg.format
    resolved_dir = directory if directory is not None else cfg.directory
    resolved_overwrite = overwrite if overwrite is not None else cfg.overwrite
    resolved_lyrics = lyrics if lyrics is not None else cfg.lyrics

    if audit:
        _render_audit(resolved_dir)
        raise typer.Exit(0)
    if not url:
        print(
            "[bold red]✖ Error:[/bold red] "
            "You must provide a URL or use the --audit flag."
        )
        raise typer.Exit(1)

    try:
        provider = get_provider(url)
        url_type = provider.validate_url(url)

        if url_type == UrlType.ALBUM:
            if dry_run:
                _preview_album(provider, url, resolved_format, resolved_dir)
            else:
                _process_album(
                    provider,
                    url,
                    resolved_format,
                    resolved_dir,
                    None,
                    resolved_overwrite,
                    resolved_lyrics,
                )
        elif url_type == UrlType.PLAYLIST:
            if dry_run:
                _preview_playlist(provider, url, resolved_format, resolved_dir)
            else:
                _process_playlist(
                    provider,
                    url,
                    resolved_format,
                    resolved_dir,
                    None,
                    resolved_overwrite,
                    resolved_lyrics,
                )
        else:
            if dry_run:
                _preview_song(provider, url, resolved_format, resolved_dir)
            else:
                _process_song(
                    provider,
                    url,
                    resolved_format,
                    resolved_dir,
                    None,
                    resolved_overwrite,
                    resolved_lyrics,
                )

    except MusicShelfError as e:
        print(f"[red]Error:[/red] {e}")
        raise typer.Exit(1)
