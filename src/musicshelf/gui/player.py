from __future__ import annotations

from pathlib import Path
from typing import Any

from PySide6.QtCore import QObject, QTimer, QUrl, Signal
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer

from musicshelf.gui.equalizer import (
    EqualizerState,
    build_mpv_af_string,
    effective_gains,
    effective_preamp,
)


class AudioPlayer(QObject):
    """Unified audio engine: prefers libmpv (real-time DSP/EQ), falls back to QMediaPlayer."""

    playbackStateChanged = Signal()
    positionChanged = Signal(int)
    durationChanged = Signal(int)
    mediaLoaded = Signal()
    endOfMedia = Signal()
    gaplessAdvanced = Signal(str)

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._mpv: Any = None
        self._qt_player: QMediaPlayer | None = None
        self._qt_output: QAudioOutput | None = None

        self._volume = 0.85
        self._is_playing = False
        self._position_ms = 0
        self._duration_ms = 0
        self._has_source = False
        self._loaded_emitted = False
        self._eq_graph_ready = False
        self._applied_gains: list[float] = []
        self._applied_preamp: float = 0.0
        self._current_path: str = ""
        self._preloaded_next_path: str = ""
        self._gapless_enabled: bool = True

        if self._init_mpv():
            self._poll_timer = QTimer(self)
            self._poll_timer.setInterval(80)
            self._poll_timer.timeout.connect(self._poll_mpv)
            self._poll_timer.start()
        else:
            self._init_qt_fallback()

    def _init_mpv(self) -> bool:
        try:
            import mpv  # type: ignore[import-untyped]

            self._mpv = mpv.MPV(
                video=False,
                ytdl=False,
                audio_display="no",
                idle="yes",
                keep_open="no",
                gapless_audio="yes",
            )
            self._mpv.volume = int(round(self._volume * 100))
            return True
        except Exception:  # noqa: BLE001
            self._mpv = None
            return False

    def _init_qt_fallback(self) -> None:
        self._qt_output = QAudioOutput(self)
        self._qt_output.setVolume(self._volume)
        self._qt_player = QMediaPlayer(self)
        self._qt_player.setAudioOutput(self._qt_output)

        self._qt_player.playbackStateChanged.connect(
            lambda _: self.playbackStateChanged.emit()
        )
        self._qt_player.positionChanged.connect(
            lambda pos: self.positionChanged.emit(int(pos))
        )
        self._qt_player.durationChanged.connect(
            lambda dur: self.durationChanged.emit(int(dur))
        )
        self._qt_player.mediaStatusChanged.connect(self._on_qt_status)

    def _on_qt_status(self, status: QMediaPlayer.MediaStatus) -> None:
        if status in (
            QMediaPlayer.MediaStatus.LoadedMedia,
            QMediaPlayer.MediaStatus.BufferedMedia,
        ):
            self.mediaLoaded.emit()
        elif status == QMediaPlayer.MediaStatus.EndOfMedia:
            self.endOfMedia.emit()

    @property
    def eq_supported(self) -> bool:
        return self._mpv is not None

    @property
    def is_playing(self) -> bool:
        if self._mpv is not None:
            return self._is_playing
        if self._qt_player is not None:
            return (
                self._qt_player.playbackState()
                == QMediaPlayer.PlaybackState.PlayingState
            )
        return False

    @property
    def position_ms(self) -> int:
        if self._mpv is not None:
            return self._position_ms
        return int(self._qt_player.position()) if self._qt_player else 0

    @property
    def duration_ms(self) -> int:
        if self._mpv is not None:
            return self._duration_ms
        return max(int(self._qt_player.duration()), 0) if self._qt_player else 0

    @property
    def volume(self) -> float:
        return self._volume

    def set_volume(self, value: float) -> None:
        self._volume = max(0.0, min(1.0, float(value)))
        if self._mpv is not None:
            try:
                self._mpv.volume = int(round(self._volume * 100))
            except Exception:  # noqa: BLE001
                pass
        elif self._qt_output is not None:
            self._qt_output.setVolume(self._volume)

    def set_source(self, path: Path, *, autoplay: bool = False) -> None:
        self._has_source = True
        self._loaded_emitted = False
        self._current_path = str(path)
        self._preloaded_next_path = ""
        self._position_ms = 0
        self._duration_ms = 0

        if self._mpv is not None:
            try:
                self._mpv.pause = not autoplay
                self._mpv.loadfile(str(path), "replace")
                self._is_playing = autoplay
                self.playbackStateChanged.emit()
            except Exception:  # noqa: BLE001
                self._has_source = False
        elif self._qt_player is not None:
            self._qt_player.setSource(QUrl.fromLocalFile(str(path)))
            if autoplay:
                self._qt_player.play()

    def play(self) -> None:
        if self._mpv is not None:
            try:
                self._mpv.pause = False
                self._is_playing = True
                self.playbackStateChanged.emit()
            except Exception:  # noqa: BLE001
                pass
        elif self._qt_player is not None:
            self._qt_player.play()

    def pause(self) -> None:
        if self._mpv is not None:
            try:
                self._mpv.pause = True
                self._is_playing = False
                self.playbackStateChanged.emit()
            except Exception:  # noqa: BLE001
                pass
        elif self._qt_player is not None:
            self._qt_player.pause()

    def seek(self, position_ms: int) -> None:
        clamped = max(0, int(position_ms))
        if self._mpv is not None:
            try:
                self._mpv.seek(clamped / 1000.0, reference="absolute")
                self._position_ms = clamped
                self.positionChanged.emit(clamped)
            except Exception:  # noqa: BLE001
                pass
        elif self._qt_player is not None:
            self._qt_player.setPosition(clamped)

    def apply_equalizer(self, state: EqualizerState) -> None:
        if self._mpv is None:
            return
        target_gains = effective_gains(state)

        if not self._eq_graph_ready:
            try:
                self._mpv.af = build_mpv_af_string(state)
                self._eq_graph_ready = True
                self._applied_gains = list(target_gains)
                self._applied_preamp = effective_preamp(state)
            except Exception:  # noqa: BLE001
                pass
            return

        target_preamp = effective_preamp(state)
        if target_gains == self._applied_gains and abs(target_preamp - self._applied_preamp) < 0.05:
            return

        try:
            if abs(target_preamp - self._applied_preamp) >= 0.05:
                self._mpv.command("af-command", "eq_pre", "volume", f"{target_preamp:.1f}dB")
            for idx, (old_g, new_g) in enumerate(
                zip(self._applied_gains, target_gains, strict=True)
            ):
                if abs(new_g - old_g) >= 0.05:
                    self._mpv.command("af-command", f"eq{idx}", "g", f"{new_g:.1f}")
            self._applied_gains = list(target_gains)
            self._applied_preamp = target_preamp
        except Exception:  # noqa: BLE001
            # Fallback if a libavfilter build rejects live af-command
            try:
                self._mpv.af = build_mpv_af_string(state)
                self._applied_gains = list(target_gains)
            except Exception:  # noqa: BLE001
                pass


    def set_replaygain(self, mode: str) -> None:
        if self._mpv is None:
            return
        mpv_mode = mode if mode in {"track", "album"} else "no"
        try:
            self._mpv.replaygain = mpv_mode
        except Exception:  # noqa: BLE001
            pass

    def set_gapless(self, enabled: bool) -> None:
        self._gapless_enabled = bool(enabled)
        if self._mpv is not None:
            try:
                self._mpv.gapless_audio = "yes" if self._gapless_enabled else "no"
                if not self._gapless_enabled:
                    self._mpv.playlist_clear()
                    self._preloaded_next_path = ""
            except Exception:  # noqa: BLE001
                pass

    def preload_next(self, next_path: Path | None) -> None:
        if self._mpv is None or not self._gapless_enabled:
            return
        target = str(next_path) if next_path is not None else ""
        if target == self._preloaded_next_path:
            return
        try:
            self._mpv.playlist_clear()
            if target:
                self._mpv.loadfile(target, "append")
            self._preloaded_next_path = target
        except Exception:  # noqa: BLE001
            pass

    def _poll_mpv(self) -> None:
        if self._mpv is None or not self._has_source:
            return
        try:
            idle = bool(self._mpv.idle_active)
            active_path = self._mpv.path or ""
            if (
                not idle
                and active_path
                and self._preloaded_next_path
                and active_path == self._preloaded_next_path
                and active_path != self._current_path
            ):
                self._current_path = active_path
                self._preloaded_next_path = ""
                self._position_ms = 0
                self._duration_ms = 0
                self.gaplessAdvanced.emit(active_path)
            if idle and self._loaded_emitted:
                self._has_source = False
                self._is_playing = False
                self.playbackStateChanged.emit()
                self.endOfMedia.emit()
                return

            dur = self._mpv.duration
            if dur is not None and dur > 0:
                dur_ms = int(round(float(dur) * 1000))
                if dur_ms != self._duration_ms:
                    self._duration_ms = dur_ms
                    self.durationChanged.emit(dur_ms)
                if not self._loaded_emitted:
                    self._loaded_emitted = True
                    self.mediaLoaded.emit()

            pos = self._mpv.time_pos
            if pos is not None:
                pos_ms = max(0, int(round(float(pos) * 1000)))
                if abs(pos_ms - self._position_ms) >= 50:
                    self._position_ms = pos_ms
                    self.positionChanged.emit(pos_ms)

            playing = not bool(self._mpv.pause) and not idle
            if playing != self._is_playing:
                self._is_playing = playing
                self.playbackStateChanged.emit()
        except Exception:  # noqa: BLE001
            pass

    def shutdown(self) -> None:
        if self._mpv is not None:
            try:
                self._poll_timer.stop()
                self._mpv.terminate()
            except Exception:  # noqa: BLE001
                pass
            self._mpv = None
