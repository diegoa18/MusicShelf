from __future__ import annotations

import os
import sys
from pathlib import Path


def main() -> None:
    try:
        from PySide6.QtGui import QGuiApplication
        from PySide6.QtQml import QQmlApplicationEngine
    except ImportError as exc:
        raise SystemExit(
            "PySide6 is not installed. Install GUI dependencies with: uv sync --extra gui"
        ) from exc

    from musicshelf.gui.bridge import MusicShelfBridge
    from musicshelf.gui.mpris import MprisController
    from musicshelf.gui.covers import CoverImageProvider

    os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "Basic")

    app = QGuiApplication(sys.argv)
    app.setApplicationName("MusicShelf")
    app.setDesktopFileName("musicshelf")

    engine = QQmlApplicationEngine()
    cover_provider = CoverImageProvider()
    engine.addImageProvider("covers", cover_provider)

    bridge = MusicShelfBridge(cover_provider=cover_provider)
    app.aboutToQuit.connect(bridge.saveSession)
    _mpris = MprisController(bridge, parent=app)
    engine.rootContext().setContextProperty("bridge", bridge)

    qml_path = Path(__file__).parent / "qml" / "Main.qml"
    engine.load(qml_path.as_uri())

    if not engine.rootObjects():
        raise SystemExit("Failed to load Main.qml")

    raise SystemExit(app.exec())


if __name__ == "__main__":
    main()
