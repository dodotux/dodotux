# Dodotux

A classic desktop for Linux that is at home on Wayland, on any screen: GNOME 2 in spirit, mouse
first, floating windows, with the calm polish of a modern desktop: rounded windows, soft shadows,
a little motion. Dodo for short; the mascot is the dodo, a bird that lived only on Mauritius.

Dodotux is built and supported on Debian (Forky now, Stable once Forky is released) and stays
portable for other distributions to package. Our compositor [Atoll](https://github.com/dodotux/atoll)
(a fork of labwc), xfce4-panel and xfdesktop with our patches, and our own packages on top.
**Dodotux Nest** is the whole system: Debian with the desktop, our package archive, a login screen
and its defaults.

> Dodotux is not affiliated with Debian. Debian is a registered trademark owned by
> Software in the Public Interest, Inc.

## Layout

| Path | What |
|---|---|
| `brand/` | logo, palette "Mauritius", wallpapers, generators |
| `labwc/` | our patches for Labwc (scenefx: rounded corners, shadows; later animations) |
| `packages/` | our Debian packages: the desktop (`dodotux`, `dodo-*`, `chamarel-*`) and the system (`dodotux-nest`, `dodotux-archive-keyring`) |
| `site/` | dodotux.org |
| `docs/` | how to build and install, design decisions |

Status: early prototype. Nothing here is ready to install.

Rules for changes: see `CONTRIBUTING.md`.

## License

Copyright (C) 2026 The Dodotux authors (see `AUTHORS`).

Dodotux is free software: you can redistribute it and/or modify it under the terms of the
GNU General Public License as published by the Free Software Foundation, either version 2
of the License, or (at your option) any later version. See `LICENSE`.
SPDX-License-Identifier: `GPL-2.0-or-later`

Patches to Labwc in `labwc/` follow Labwc's own licence, GPL-2.0-only.
The Baloo 2 font in `brand/fonts/` is third-party work under the SIL Open Font License 1.1
(`brand/fonts/OFL.txt`).

The name "Dodotux" and the dodo logo identify this project. The licence covers the files,
not the name: please do not present another product as Dodotux or as endorsed by it.
