# Our own components

How a component of ours is laid out, so that any distribution can build it while we ship it on
Debian. The component and its packaging stay apart: we develop it and package it for Debian, and
another distribution can package it on its own from a release tag, without our `debian/` directory.

This is for what we write: the `dodo-*` components and the compositor; Chamarel follows it in its own
repository ([dodotux/chamarel](https://github.com/dodotux/chamarel)), and its packages here are built
from its releases. Rebuilds
of other projects' Debian packages (labwc, xfce4-panel and the rest) are packaging, not ours to lay
out, and stay as they are (a `series` of patches, see [packages/README.md](../packages/README.md)).

## The layout

```
<component>/                 the component's root: here, packages/<component>; later its own repository
  meson.build                the build; installs into DESTDIR, nothing else
  meson_options.txt          every choice a distribution may make, with a neutral default
  src/ data/ po/ ...         the component itself
  tests/                     its own tests, run by `meson test`
  NEWS                       what changed for users, per release
  debian/                    our Debian packaging of it, and nothing else
    control  changelog  copyright  source/format
    rules                    dh $@, and the meson options Debian needs
```

## The rules

1. **The build is the component's, not Debian's.** `meson setup`, `meson compile`, `meson test`
   and `DESTDIR=... meson install` build, test and install it on any distribution. What goes where
   is said in `meson.build`, never only in `debian/install`.
2. **A release is a version and a tarball.** The component carries its own version; `meson dist`
   makes the tarball, which builds without git and without the network. The Debian revision is
   ours. For now it is always `-1` (`0.1.0-1`): our archive takes the orig tarball from this
   directory and refuses other bytes under a file name it already has, and the build cannot tell
   a change to `debian/` alone, so any change, even to `debian/` alone, comes as a new version of
   the component.
3. **`debian/` stays thin.** `debian/rules` is `dh $@` plus the meson options Debian needs. If a
   line in `debian/` decides where a file goes or what a file says, it belongs in the build.
4. **A choice a distribution makes is a build option with a neutral default.** A path such as
   `/etc/default/keyboard`, the name of a browser's desktop file, a PAM file: an option in
   `meson_options.txt`, set by `debian/rules`. The component never asks `dpkg` what is installed.
5. **The defaults of Dodotux Nest live in `dodotux-nest`.** Our favourite apps, our wallpaper, a
   setting we prefer: a `.gschema.override` or a drop-in in the `dodotux-nest` package. The
   component's own defaults are those that make sense on any system.
6. **No dependency on our rebuilds.** A component never requires a `+dodotux` version of another
   package; if Dodotux Nest needs a patched build of one, `dodotux-nest` says so.
7. **Licences are machine-readable.** Every file carries an SPDX identifier; `debian/copyright`
   follows the Debian copyright format (DEP-5) with the real authors and borrowings.

## In what order

The first one laid out this way from the start is `dodo-keyboard` (`packages/dodo-keyboard`).
Components move to this layout one at a time, as each one is next worked on: Chamarel (done, December 2026: its own repository), then the
compositor, then `dodo-session`. Until then a component may still install from `debian/install`;
this page says where it is going.
