# packages

Sources of our Debian packages. Configs ship as `.deb`, so `apt upgrade` updates them.

| Package | Arch | What |
|---|---|---|
| `adw-gtk3` | all | Not in Debian, packaged by us from its upstream release: the libadwaita look for GTK 3, the base of the Chamarel GTK theme |
| `chamarel-theme` | all | Chamarel, the visual style of the Dodotux desktop, in variants Chamarel, Chamarel-Night and Chamarel-Day, built from a release of its own repository ([dodotux/chamarel](https://github.com/dodotux/chamarel), `upstream`): builds `chamarel-gtk-theme` (GTK 3 and GTK 4) and `chamarel-labwc-theme` (window frames, menus, OSDs), installable on their own |
| `chamarel-icon-theme` | all | Chamarel's icon theme, built from the same release of Chamarel with the Kora and Tela releases it is made for (`components`) |
| `chamarel-terminal-theme` | all | Chamarel Night for the terminal (Ghostty, xfce4-terminal, starship, Midnight Commander, Herdr, zsh), built from the same release (`upstream`); its test takes Ghostty and Herdr from the archive |
| `dodo-theme` | all | The Dodo look: depends on the Chamarel packages and the Bibata cursors; ships the wallpaper, the marks for the panel, and xfce4-terminal's font and size (the terminal themes are `chamarel-terminal-theme`'s) |
| `libxfce4windowing` | any | Debian's package rebuilt with our patches: the session can name the primary monitor (`XFW_PRIMARY_MONITOR`) |
| `libxfce4ui` | any | Debian's package rebuilt with our patches: with `XFCE_SPAWN_SCOPE=1`, a program started through `xfce_spawn` (panel launchers, the applications menu, Whisker) goes into a systemd scope of its own, so restarting the panel does not close it |
| `xfce4-whiskermenu-plugin` | any | Debian's package rebuilt with our patch: with a menu on every monitor, each menu shows only the session buttons its settings name |
| `xfce4-panel` | any | Debian's package rebuilt with our patch: the Places menu and the panel's own menu are attached to the panel, so the theme gives them the panel's colours |
| `xfdesktop4` | any | Debian's package rebuilt with our patch: a new wallpaper reaches every monitor at once (since 4.20.3 the wallpaper settings name monitors by connector upstream, as the desktop does, so they work under labwc) |
| `labwc` | any | Debian's package rebuilt with our Labwc patches from `labwc/patches/`: renders with SceneFX (needs GLES2). The compositor of the session before Atoll (`dodo-atoll`), still built for a way back |
| `dodo-atoll` | any | Atoll, our compositor, a fork of labwc, built from a release of its own repository ([dodotux/atoll](https://github.com/dodotux/atoll), `upstream`). It installs beside Debian's labwc, sharing no file or name with it, and is the compositor `dodo-session` runs. Its test runs the release's own tests on the installed package |
| `dodo-banyan` | any | Banyan, our file manager, built from a release of its own repository ([dodotux/banyan](https://github.com/dodotux/banyan), `upstream`). Optional: no package of ours names it. It installs beside Thunar and changes no default; its test compares what every type of file opens in with it and without it |
| `dodotux-archive-keyring` | all | The key that signs the Dodotux archive, the APT source for `forky-testing` and a pin that keeps our packages ahead of Debian's (see `apt/`) |
| `dodo-session` | all | The Dodotux login session: Atoll, xfce4-panel and xfdesktop defaults in `/usr/share/dodo/xdg` (found through `XDG_CONFIG_DIRS`, so `~/.config` wins), per-machine monitors in `/etc/dodo/session.conf`, systemd user units, among them `dodo-polkit.service`, which starts the polkit authentication agent (lxpolkit) |
| `ghostty` | amd64, arm64 | Not in Debian, packaged by us from its signed release, unchanged: Ghostty, the GPU terminal, built with the official Zig release it asks for (`components`: Ghostty and Zig for each architecture). `xterm-ghostty` terminfo is ours, `ghostty` is `ncurses-term`'s; the user unit is shipped but not enabled, so nothing starts Ghostty at login, and started from its desktop file it quits with its last window |
| `herdr` | amd64, arm64 | Not in Debian, shipped from its release unchanged: Herdr, the terminal workspace manager for coding agents, as the statically linked program the release publishes for each architecture (`binary`), with completions for zsh, bash and fish. Updated through apt; the Dodo session turns off Herdr's own update check once (`README.Debian`) |
| `dodo-keyboard` | any | Our own component (meson, `docs/components.md`): the keyboard layout indicator for xfce4-panel and the `dodo-keyboard` command, clients of the `dodo_keyboard_layout_v1` protocol of Atoll |
| `dodotux` | all | Metapackage, the Dodotux desktop itself: the session (which brings the authentication agent) and what a desktop needs around it (sound, network, mounting, portals, Xwayland), the everyday programs as recommendations; no login screen, nothing tied to Debian |
| `dodotux-nest` | all | Metapackage, Dodotux Nest: `dodotux`, the archive keyring, the login screen (greetd with tuigreet, `/etc/greetd/dodotux.toml`; its look and sessions in `/etc/greetd/dodotux-tuigreet.toml`), zram swap, and Dodotux as dpkg's vendor and in `/etc/os-release` (`NAME="Dodotux Nest"`, `ID=dodotux`, `ID_LIKE=debian`; base-files' file is diverted and comes back on remove); GRUB keeps Debian's name, so its EFI directory stays `debian`. Never touches disks or swap partitions; it takes the place of `dodobian-desktop`, the package of the old name (they conflict) |

## Build

```sh
packages/build.sh dodo-theme
```

CI builds every package a push changes (below); build here when you want to see a package or its
test before that.

A directory with `debian/` is our own package; its source holds the files git knows in the directory
(stage a new one before a build), nothing untracked or ignored. When its `debian/source/format` is `3.0 (quilt)`, it is
a component of ours laid out by [docs/components.md](../docs/components.md): its version is its own
and the Debian revision ours, and the orig tarball holds the files git knows in the directory,
without `debian/` (stage them before a build), packed with the time of the first changelog entry of
the version. The revision is always `-1`: any change is a new version of the component, because the
archive refuses other bytes under an orig name it already has. A directory with `upstream` and `debian/` packages a
project that is not in Debian: `upstream` names the release tarball and its sha256, `build.sh` fetches
it on the host, refuses it if the sum differs, and builds it with our `debian/` on top. A directory with `binary` and
`debian/` ships the program files a release publishes, one per architecture: `binary` lists
`<arch> <url> <sha256>` for exactly the architectures of `debian/control`, each url naming the
version as a directory; `build.sh` fetches and checks them on the host and packs them alone into the
orig tarball as `<arch>/<package>`, with the time of the first changelog entry of the version, so
every architecture builds the same source and a new Debian revision keeps it. A directory with `series` is a Debian package rebuilt
with our patches: `build.sh` fetches the source from the archive, adds the patches listed in `series`
(from `patches/`, each with a header saying why) to its quilt stack, and appends `+dodotux<N>` to the
version, N from `revision`. What reaches users, and why every new Debian revision has to be rebuilt,
is in [apt/README.md](../apt/README.md). A patch that no longer applies fails the build. Extra Build-Depends the
patches need are listed in `build-depends`. A `watch` file names the upstream repository followed
ahead of Debian (see the watch, below).

Builds in a clean `debian:forky` container (Docker, pinned by digest), source and binaries, and leaves
the result in `build/<package>/`. Nothing is installed on the host. Files a package takes from the
top-level `brand/` directory are listed in its `brand.list`, one plain path a line, read by
`brand-list.sh` for both `build.sh` and the plan of CI; git must know each of them, or `build.sh`
refuses.

Any failed check fails the build:

- every `*.xml` in our own packages (not components, whose XML their build reads) passes `xmllint`, every `*.json` passes `jq` (strict JSON, so no
  comments: a broken config would otherwise start silently at login);
- `lintian` finds no errors (warnings and info are printed, not fatal); one error, about a copyright
  file that is Debian's, is passed over in the packages we rebuild (`build.sh` says which and why);
- the binary packages install, remove and purge in a second clean container, leaving no files behind;
- `packages/<package>/test.sh`, if there is one, passes in that container after install. Our other packages
  it depends on are listed in `packages/<package>/test-with` and installed alongside from `build/`
  (built first if missing). When the
  docker host has `/dev/udmabuf`, it is passed in, so a test can render with software GLES2.
  A package built from a release (`upstream` or `components`) whose release brings its own test names
  it in `test-in-source` instead: one path in the source as dpkg-source lays it out (a component under
  its name, so `chamarel/icons`). The install test unpacks the orig tarballs of `build/<package>/`
  into a temporary directory and runs the `test.sh` of that path, which it sees at `/pkg`. Refused: a
  path that is empty, absolute or holds `..`; a path with no `test.sh`; `test-in-source` beside
  `test.sh`, or in a package of another kind.

The files listed under `targets` in `brand/theme-targets.json` (the login screen's greeter of
`dodotux-nest`, the notification card's opacity of `dodo-theme`) are generated from Chamarel's palette by
Chamarel's own tool, from the copy of its release in `brand/chamarel/` ([brand/README.md](../brand/README.md)):
edit their `.in` templates, not the files themselves. `build.sh` refuses to build when they are stale.
Chamarel's own themes and icons come from its release, built.

Install paths follow one rule: distribution defaults in `/usr/share`, never `/etc/skel`, and
maintainer scripts never touch `$HOME`. A user's own `~/.config` always wins.

## CI

`.github/workflows/packages.yml` runs `build.sh` on each push to `dev` and each pull request:
architecture `all` packages on amd64, the others on amd64 and arm64. The results (`.deb`, `.dsc`,
`lintian.txt`) are kept as run artifacts for 14 days. CI signs and publishes nothing. A new package is
one more line in the `build` job's matrix.

A push builds only what changed. Its first job, `plan` (`ci-plan.sh`), finds the base: the newest
green push or manual run of the last 7 days whose commit is in the history of the one pushed. A
package builds when its directory changed since then, or a file a link in it leads to, or a file of
`brand/` its `brand.list` names; every other package's job takes its artifact from the base run,
checks it against its `.changes` (`ci-check-taken.sh`) and uploads it as its own, so `apt/release.sh`
finds every package in one run. A taken package whose `test-with` names a package that builds, or is
tested again, is tested again with it (`build.sh --test-only`: the install test alone, of the
packages already in `build/<package>`): a change of the theme builds the theme and tests Ghostty,
it does not build Ghostty. A change of the copy of Chamarel in `brand/chamarel/` or of
`brand/theme-targets.json` builds the packages the theme writes into, the outputs
`brand/theme-targets.json` names. Every package builds when
`build.sh`, a `ci-*.sh` script, the workflow or another brand tool changed, when a changed
path is one `ci-plan.sh` does not know (a new top-level directory goes into its lists), when no base
is found or GitHub cannot be asked, while a manual run started after the base is not green (a rebuild
of the watch that failed, was cancelled or is still going: what it rebuilds may be old in the base
run), and on any event but a push: the watch's rebuilds (every day for a new Debian version, every
Monday for all) and a manual start. A push never cancels a manual run: they have concurrency groups
of their own. A package whose artifact cannot be
taken is built. The metapackages (`dodo-session`, `dodotux`,
`dodotux-nest`) run in a second job, `meta`, after the others, and install the packages of their
`test-with` from the run's artifacts; a new metapackage goes into that job's matrix and its `META`.

## The watch

What we carry moves outside this repository: Debian publishes new versions of the packages we rebuild,
projects we package release new versions, and Debian's libraries move on under our binaries.
`.github/workflows/watch.yml` runs `packages/watch.sh` every day, for each of two sides in a job of its
own: `debian` (the first three findings below) and `upstream` (the last two). It compares, and changes
nothing:

| Finding | Compared | What follows |
|---|---|---|
| `rebuild` | a package with `series`: Debian forky's version against the one the newest build in our archive is made on | an issue, and `packages.yml` is started on `dev` every day until the rebuild is released: it builds the package on the new version, and a patch that no longer applies turns it red. A green run is released with `apt/release.sh`. |
| `debian` | the same, when Debian's version is older or gone from forky, or ours was never released | an issue, nothing built |
| `uninstallable` | the newest version of each binary package of this tree in our archive, installed on Debian forky as it is now (`dose-debcheck`, amd64 and arm64) | an issue: build the package again as a new version |
| `upstream` | `upstream`, `components` and `binary` (every line of one release): the tag in the URL against the project's latest GitHub release, compared as versions (an older branch's release marked latest is not reported); a package with `series` and a `watch` file (`github <owner>/<repo>`): the upstream part of its version against that repository's latest release; a component of a project that marks no release latest, named in the package's `watch` file as `tags <component> <owner>/<repo> <prefix>`: its version against the highest tag `<prefix><digits and dots>` (`with <component> <other>`: raised with the other one, not looked up — Ghostty's Zig) | an issue. For `upstream`, `components` and `binary`, raise the version by hand; a rebuild follows Debian, so carry our patches to the release meanwhile (a new Debian version then opens a `rebuild` issue too) |
| `unreadable` | the same, when GitHub answers about a project but gives no release to use: none marked latest (or no version tag), the repository gone, empty or blocked (404, 409, 410, 451, a 403 with a message and no sign of a rate limit, in its headers or its message), or a tag that cannot be compared | an issue; the other projects are asked as usual. When every project asked (two at least) answers as gone, empty, refused or blocked, the side fails instead: that is GitHub or our token |

Each job has only the rights it needs, and none waits for a job it does not need, so a failure of one
never hides another's work. `look-debian` and `look-upstream` run `watch.sh` and can write nothing.
`issues-debian` and `issues-upstream` run `packages/watch-issues.sh`: one issue per finding, labelled
`watch-debian` or `watch-upstream`, closed when the finding is gone; a side never touches the other's
issues. `build` runs `packages/watch-build.sh`: it starts `packages.yml` on `dev` every day while the
debian side has a `rebuild` finding, and on Mondays whatever was found, even when the debian side
failed, so the whole tree is rebuilt against Debian as it is that week. A side that could not look
fails its own job and leaves its issues as they are; the other side goes on. For the debian side that
is an index of Debian or of our archive, or dose-debcheck. For the upstream side it is GitHub's rate
limit, told as GitHub documents it (429, or a 403 with `x-ratelimit-remaining: 0`, `retry-after`, or a
message about a rate limit or abuse detection), which stops the asking at once; or GitHub failing for
a project (no answer, a server error, a 403 or 200 whose body is not a JSON answer), which fails the
side once all projects were asked, naming them. A 403 is about the project only when GitHub says why
in a message and nothing in it is a rate limit. When every project asked (two at least) answers as
gone, empty, refused or blocked, that is GitHub or our token, not them: the side fails, no issue is opened.
Both sides read our archive's Sources (the upstream side for the rebuilds it follows), so our archive
being down stops both. Until a rebuild is released, the archive's pin keeps users on our
older build (see [apt/README.md](../apt/README.md)): the watch is what keeps that short. Its tests,
`packages/test-watch.sh`, run in `lint.yml`. GitHub pauses scheduled runs after 60 days without
activity in the repository; re-enable the workflow if that happens.

Chamarel, the visual style, is followed as any upstream: the `upstream` files of `chamarel-theme` and
`chamarel-terminal-theme` and the `chamarel` line of `chamarel-icon-theme` name its release file, so a new
release of it is one finding for each. `tools/chamarel-bump.sh <version>` brings it into all three, with
the copy of its palette and tool in `brand/chamarel/` (`brand/README.md`). A release that stops giving
what only one of this repository's targets drew is brought with `--drop <output>` for that target: the
target, its output and its template (when no other target uses it) go in the same change, and the bump
names the files that still name them.
