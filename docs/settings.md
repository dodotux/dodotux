# Settings

How our own components keep their settings, and what configuration our packages may ship. One
contract, so that the panel, the dock, the compositor and whatever comes next do not each bring a
format of their own.

## The rules

1. **Three kinds of data, kept apart.** *Settings* are what a person chooses: GSettings schemas,
   every key with a type, a summary and a default. *State* is what a program remembers for itself
   (sizes, recent items, the log of a migration): files under `$XDG_STATE_HOME/dodo/<component>/`,
   in any form, promised to no one. *Build tokens* are the colours of Chamarel's palette
   (`brand/chamarel/palette.json`, a copy of its release), read while packages are built, never at run
   time. The layout of monitors belongs to the compositor.
2. **No configuration file of its own.** A component of ours reads its settings from GSettings and
   from no file of its own. One exception: the compositor's `rc.xml`, `menu.xml` and `environment`,
   whose formats Atoll has from labwc, a layer for those who know it. The user's `rc.xml` and
   `environment` win over ours; a menu of the user's own takes an id of its own and a key bound to it
   in their `rc.xml`, as the first menu with an id wins, and ours is read first.
3. **Foreign programs read files at their own paths.** A default that no setting changes ships as a
   file of the package at the path the program reads; for a program that reads `XDG_CONFIG_DIRS`,
   under `/usr/share/dodo/xdg/`, a layer below the user's own. What follows from a setting goes into
   `$XDG_RUNTIME_DIR/dodo/xdg/`, a layer above the package's, written by the bridge: one program,
   run by whoever changes a setting (the settings window, the command line) and at the start of a
   session; it does not stay running.
4. **Layers.** A key takes the schema's default (sensible on any system); over it the
   `.gschema.override` files packages ship, the desktop's own and then a distribution's (Dodotux
   Nest's go in `dodotux-nest`); over that the user's choice. An administrator may lock a key, and
   then the user cannot change it.
5. **A key never changes its meaning.** To rename a key or change its type, add a new key and migrate
   at the start of a session; each migration records what it did in the component's state and has a
   test of its own.
6. **What comes in several uses a relocatable schema** whose path holds the instance's id:
   panels, monitors (`/org/dodotux/panel/panels/<id>/`).
7. **CI keeps the list.** Every file of our own packages is named in `packages/file-kinds` with its
   kind; a configuration file names the program that reads it (or the standard that defines it),
   and that is never one of ours. A file the list does not name, or a configuration format of our
   own, fails the check.
8. **The command line is `gsettings`** from the first day; a `dodoctl` comes later as a thin wrapper,
   if one is needed.

Schemas are named `org.dodotux.<component>`, with the path `/org/dodotux/<component>/`.

## What counts as configuration

A file our package installs for a program to read while it runs, that decides how the program
behaves or which look it takes: `rc.xml`, an `.ini` or `.toml`, a systemd drop-in, a GSettings
override. Not configuration: the look itself (CSS, a theme, a skin, icons, images), code, tests,
packaging, and files read only while a package is built.

## The check

`tools/check-file-kinds.sh` runs in the pre-commit hook and in CI. It reads `packages/file-kinds`
and the file names from the tree the index would commit, so it judges what is being committed.
Each line is `<path> <kind> [<program>]`: the path from the repository's root, written out and never
a pattern, so that every new file shows in the list's diff. A file that a standard defines and many
programs read names the standard instead of one program: `os-release`.

| Kind | What | Example |
|---|---|---|
| `settings` | a GSettings schema or override | `etc/20_dodo-session.gschema.override` |
| `config <program>` | configuration a foreign program reads | `xdg/fuzzel/fuzzel.ini` (fuzzel) |
| `data` | the look and other content | `gtk/apps-light.css`, icons, `.desktop` entries |
| `code` | programs and scripts that are installed | `libexec/lock` |
| `test` | tests | `test.sh` |
| `build` | read only by our tools (the build, the theme generator), never installed | `test-with`, `upstream`, `xfce4-notifyd/xfce4-notifyd.xml.in` |
| `packaging` | files of `debian/` | `debian/control` |

It covers `packages/dodo-*`, `packages/chamarel-*`, `packages/dodotux*` and `packages/libdodo*`,
and refuses: a file no line names, a file two lines name, a line that names no file, and a `config`
line whose program is ours (the exceptions are under [Today](#today)). Whether a file has the right
kind is for review: the list is kept by people. The check does not see what a program's code reads; a
component that parses a file of its own breaks rule 2 all the same.

## Today

- `dodo-session` reads `/etc/dodo/session.conf` and the user's `~/.config/dodo/session.conf`,
  which wins (`primary=`, `lock-background=`): the one configuration format of our own the check
  lets through. It moves into a schema with the settings window and takes no new keys before then.
- There is no bridge yet: `dodo-session` writes `$XDG_RUNTIME_DIR/dodo/xdg/` itself at login, from
  `session.conf` and the monitors present.
- At the first login `dodo-session` sets mc's skin once in the user's own mc settings, and never
  again.
- Its state is not yet under `dodo/<component>/`: `~/.local/state/dodo-session.log` and
  `~/.local/state/dodo/mc-skin`. It moves when `dodo-session` takes the layout of
  [components.md](components.md).
- Atoll, our compositor, reads the formats it has from labwc: `rc.xml`, `menu.xml` and `environment`
  in `packages/dodo-session/xdg/atoll/`. The check lets these three through by their exact paths; a
  fourth file for it, or one of them in another package, is refused.
