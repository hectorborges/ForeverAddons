"""ForeverAddons - a tiny CurseForge-style addon manager for the Forever server.

The package is split into:

* ``core`` modules (toc, addons, manifest, installer, ...) - pure logic, no UI
* ``publisher`` - the app the maintainer runs to edit + publish addons
* ``client``    - the app friends run to install + keep addons up to date

Both apps are local web apps: a small ``http.server`` based backend serving a
static UI, shown in a chromeless Edge/Chrome window (``--app`` mode).
"""

__version__ = "1.0.0"
