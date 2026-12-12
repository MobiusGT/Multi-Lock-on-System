"""Finder layout for the Multi Lock-on System installer."""

from pathlib import Path

app = Path(defines.get("app", "~/Applications/Multi Lock-on System.app")).expanduser()
files = [str(app.absolute())]
symlinks = {"Applications": "/Applications"}

format = "UDZO"
compression_level = 9

window_rect = ((200, 120), (660, 400))
background = str(Path(__file__).resolve().with_name("dmg-background.png"))
default_view = "icon-view"
icon_size = 112
text_size = 13
icon_locations = {
    app.name: (170, 195),
    "Applications": (490, 195),
}
