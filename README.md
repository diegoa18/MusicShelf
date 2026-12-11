# MusicShelf

Build and organize your local music library from supported streaming music providers.

## Requirements

- Python >= 3.13
- [uv](https://docs.astral.sh/uv/)
- [FFmpeg](https://ffmpeg.org/) (in PATH)

## Install

```bash
git clone <repo-url>
cd MusicShelf
uv sync
```

## Usage

```bash
uv run musicshelf <URL> [OPTIONS]
```

### Options

| Flag | Description |
|------|-------------|
| `-f`, `--format` | Output format: `flac`, `mp3`, `opus`, `wav`, `m4a`, `ogg` (default: `m4a`) |
| `-d`, `--directory` | Output directory for organized library (default: current directory) |
| `--dry-run` | Preview changes without downloading or modifying files |
| `--overwrite` | Force overwrite of existing files (existing files are skipped by default) |
| `--lyrics` / `--no-lyrics` | Fetch lyrics from LRCLIB, embed them in metadata, and save `.lrc` files (enabled by default) |
| `--audit` | Audit the current library for misplaced, corrupted, or tagless files |

Tracks whose final file already exists are skipped before downloading or
processing. Use `--overwrite` to re-download them. Every non-dry-run download
command ends with a summary of downloaded, processed and skipped tracks.

### Examples

```bash
uv run musicshelf "https://music.youtube.com/watch?v=..." -f flac
uv run musicshelf "https://open.spotify.com/playlist/..." -f flac
uv run musicshelf "https://open.spotify.com/track/..." --no-lyrics
uv run musicshelf --audit -d ~/Music
```

## Supported Providers & URLs

- **YouTube Music**: 
  - Songs: `[music.youtube.com/watch?v=](https://music.youtube.com/watch?v=)...`
  - Albums: `[music.youtube.com/playlist?list=OLAK5uy](https://music.youtube.com/playlist?list=OLAK5uy)_...`
  *(User playlists and channels are not supported)*.

- **SoundCloud**:
  - Tracks: `[soundcloud.com/artist/track](https://soundcloud.com/artist/track)`
  - Sets/Albums: `[soundcloud.com/artist/sets/](https://soundcloud.com/artist/sets/)...`

- **Bandcamp**:
  - Tracks: `[artist.bandcamp.com/track/](https://artist.bandcamp.com/track/)...`
  - Albums: `[artist.bandcamp.com/album/](https://artist.bandcamp.com/album/)...`

- **Spotify (Hybrid)**:
  - Tracks: `[open.spotify.com/track/](https://open.spotify.com/track/)...`
  - Albums: `[open.spotify.com/album/](https://open.spotify.com/album/)...`
  - Playlists: `[open.spotify.com/playlist/](https://open.spotify.com/playlist/)...`

Playlist tracks are always organized by their own `artist/album` metadata, never
inside a folder named after the playlist. Spotify's public embed and Web Player
backend expose up to the first 100 tracks of a playlist, including the album,
release date and track number for each one. If that metadata is unavailable,
the track is stored under `Unknown Album` instead of the playlist name.

Spotify tracks are resolved through a five-result YouTube search. When the
track duration is known, MusicShelf downloads the first candidate within
±5 seconds of it; if no candidate matches, it falls back to the first result.

Album and playlist batches are downloaded concurrently with a small pool of up
to four workers orchestrated by the provider base class. Each worker owns its
own yt-dlp instance; a track that fails to resolve or download is skipped
without stopping the rest of the batch. The CLI shows live progress as each
worker completes.

Lyrics are fetched on a best-effort basis from LRCLIB for all providers. When
available, they are embedded into the audio metadata (`LYRICS`, `USLT`, or
`©lyr`), and synchronized lyrics are also written as a sidecar `.lrc` file next
to the organized track.
