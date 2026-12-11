from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

import mutagen

from musicshelf.exceptions import ValidationError

_SUPPORTED_EXT = {".flac", ".mp3", ".ogg", ".opus", ".m4a"}


@dataclass(slots=True, frozen=True)
class AuditIssue:
    path: Path
    reason: str


@dataclass(slots=True)
class AuditReport:
    directory: Path
    total_files: int = 0
    issues: list[AuditIssue] = field(default_factory=list)


def audit_library(directory: Path) -> AuditReport:
    """Scan the library directory for misplaced, corrupted, or tagless audio files."""
    if not directory.exists() or not directory.is_dir():
        raise ValidationError(f"Directory '{directory}' does not exist.")

    report = AuditReport(directory=directory.resolve())

    for root, _, files in os.walk(directory):
        root_path = Path(root)
        for file in files:
            path = root_path / file
            if path.suffix.lower() not in _SUPPORTED_EXT:
                continue

            report.total_files += 1
            rel_path = path.relative_to(directory)

            if len(rel_path.parts) < 3:
                report.issues.append(
                    AuditIssue(
                        rel_path,
                        "Incorrect structure (Expected: Artist/Album/Track)",
                    )
                )
                continue

            try:
                audio = mutagen.File(path)
                if audio is None:
                    report.issues.append(
                        AuditIssue(
                            rel_path,
                            "File corrupted or format not recognized by Mutagen",
                        )
                    )
                    continue
                if not audio.tags:
                    report.issues.append(
                        AuditIssue(rel_path, "Missing metadata (empty tags)")
                    )
            except (mutagen.MutagenError, OSError):
                report.issues.append(AuditIssue(rel_path, "Error reading file"))

    return report
