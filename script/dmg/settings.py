# Window layout of the DMG, read by dmgbuild (see RELEASE.md).
# The DMG must be built with dmgbuild: Finder ignores the background in an image whose .DS_Store was copied from another one.
app = defines["app"]  # noqa: F821, provided by dmgbuild
files = [app]
symlinks = {"Applications": "/Applications"}
filesystem = "HFS+"
format = "UDZO"
background = "script/dmg/background.tiff"
default_view = "icon-view"
window_rect = ((240, 200), (600, 500))
icon_size = 112
text_size = 13
icon_locations = {"Keeb Shelf.app": (160, 185), "Applications": (440, 185)}
