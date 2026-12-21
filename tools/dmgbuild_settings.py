"""Finder layout for the Multi Lock-on System installer."""

import inspect
from pathlib import Path

# dmgbuild exec()s this file without `__file__`; the code object still carries the path it was compiled from.
frame = inspect.currentframe()
settings_dir = Path(frame.f_code.co_filename if frame else "tools/dmgbuild_settings.py").resolve().parent

app =Path(defines.get("app", "~/Applications/Multi Lock-on System.app")).expanduser()
# The license texts come from the app, so make_dmg.sh and the release workflow ship the same files.
licenses = app.absolute() / "Contents/Resources/Licenses"
notices = licenses / "THIRD_PARTY_NOTICES.md"
for required in (licenses / "LICENSE", notices):
    if not required.is_file() or not required.stat().st_size:
        raise SystemExit(f"error: missing or empty {required}")
files = [str(app.absolute()), str(licenses), str(notices)]
symlinks = {"Applications": "/Applications"}

format = "UDZO"

window_rect = ((200, 120), (660, 400))
background = str(settings_dir / "dmg-background.png")
default_view = "icon-view"
icon_size = 112
text_size = 13
icon_locations = {
    app.name: (170, 195),
    "Applications": (490, 195),
    # Below the 400 pt window, so the drag-to-Applications view stays uncluttered. Scroll to reach them.
    licenses.name: (170, 500),
    notices.name: (490, 500),
}
