from __future__ import annotations

from musicshelf.gui.lrc import active_line_index, parse_lrc


def test_parse_lrc_handles_multiple_timestamps_and_sorting() -> None:
    raw = "[00:20.50] Second\n[00:10.00][00:30.00] Repeated\nNot a lyric\n"
    lines = parse_lrc(raw)

    assert [(line.time_ms, line.text) for line in lines] == [
        (10000, "Repeated"),
        (20500, "Second"),
        (30000, "Repeated"),
    ]


def test_active_line_index_tracks_position() -> None:
    lines = parse_lrc("[00:10.00] First\n[00:20.00] Second\n")

    assert active_line_index(lines, 5000) == -1
    assert active_line_index(lines, 10000) == 0
    assert active_line_index(lines, 19999) == 0
    assert active_line_index(lines, 20000) == 1
