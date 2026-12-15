"""Finder layout for the Multi Lock-on System installer."""

import inspect
from pathlib import Path

# dmgbuild exec()s this file without `__file__`; the code object still carries the path it was compiled from.
frame = inspect.currentframe()
settings_dir = Path(frame.f_code.co_filename if frame else "tools/dmgbuild_settings.py").resolve().parent

app =Path(defines.get("app", "~/Applications/Multi Lock-on System.app")).expanduser()
files = [str(app.absolute())]
symlinks = {"Applications": "/Applications"}

format = "UDZO"
compression_level = 9

window_rect = ((200, 120), (660, 400))
background = str(settings_dir / "dmg-background.png")
default_view = "icon-view"
icon_size = 112
text_size = 13
icon_locations = {
    app.name: (170, 195),
    "Applications": (490, 195),
}
