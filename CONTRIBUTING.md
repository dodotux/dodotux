# Contributing to Dodotux

Dodotux is a classic desktop for Linux, built on Debian: our compositor Atoll (a fork of labwc, with
rounded corners and soft shadows, later window animations), xfce4-panel and xfdesktop with our
patches, our own packages on top, and the brand. Dodotux Nest is the whole system: Debian with the
desktop, our archive and its defaults. [Atoll](https://github.com/dodotux/atoll),
[Chamarel](https://github.com/dodotux/chamarel), the visual style, and
[Banyan](https://github.com/dodotux/banyan), the file manager, have repositories of their own; this one
takes their releases and holds what is in the table below.

## Layout

| Path | What |
|---|---|
| `brand/` | logo, palette, wallpapers and the generators that produce them |
| `labwc/` | patches on top of upstream Labwc tags, one file per patch with a "why" header |
| `packages/` | sources of our Debian packages |
| `apt/` | the APT archive: creating its key and releasing packages to it |
| `site/` | the website |
| `docs/` | public documentation |
| `tools/` | checks of the repository itself: the check core ([docs/checks.md](docs/checks.md): shellcheck over every script, the text rules, setting up a clone, the pin of the core, the needle runner `needles.py` of [docs/shell.md](docs/shell.md) rule 33) and the kinds of the files of our packages ([docs/settings.md](docs/settings.md)) |
| `.githooks/` | the hooks: pre-commit, commit-msg, pre-merge-commit, pre-push, and the monorepo's own part of pre-commit |
| `.github/workflows/` | CI |

## Before the first commit

Set up every clone; git does not turn hooks on for you:

```sh
tools/setup-clone.sh                  # must end with "0 failed": proves the hooks run and refuse
tools/setup-clone.sh --no-word-list   # the same, for a clone without a forbidden-word list
```

It sets `core.hooksPath` to `.githooks`, links the clone's forbidden-word list to the machine's one
list, and runs `tools/test-hooks.sh`. The checks themselves are the check core, the same in every
Dodotux repository, and are described in [docs/checks.md](docs/checks.md).

The pre-commit hook judges what is staged, with the hooks and tools the commit holds: no Cyrillic outside
the paths `checks.conf` allows (`site/ru/`) and none of the clone's forbidden words, in files and in
their names; no secrets (it needs [gitleaks](https://github.com/gitleaks/gitleaks) and refuses without
it); shellcheck over every script (it needs shellcheck); and the check core as its list says. The
monorepo's own part (`.githooks/pre-commit-repo`) then checks that every file of our own packages is
named in `packages/file-kinds` with its kind (`tools/check-file-kinds.sh`,
[docs/settings.md](docs/settings.md)). Both run the tests that take seconds on a snapshot of what is
being committed: the theme check when `brand/` or `packages/` change (Chamarel's tool from
`brand/chamarel/` on this repository's targets, with the contrast of the palette's pairs), the check of
that copy against Chamarel's release when it or the release the `chamarel-*` packages build changes
(`tools/check-chamarel.sh`, which downloads the release: offline, such a commit is refused, since
nothing could be checked), the hook tests
when `.githooks/` or `tools/` change, the tests of each tool of the core and of the file-kind check when
they change; and the archive tests (`apt/test.sh`, docker, a few minutes) when the paths `apt.yml`
watches on pull requests change (`apt/`, `packages/build.sh` and `packages/brand-list.sh`, the keyring
package, `apt.yml`); those tests run on the working tree, so the hook refuses them while any file is
unstaged or untracked.

The commit-msg hook checks the Conventional Commits form below and the text rules on the message; the
pre-merge-commit hook runs pre-commit for a merge git makes on its own; the pre-push hook checks the
messages, authors, added lines and file names of every commit the remote does not have yet. CI runs the
same checks on the whole tree and on the commits of each push, with the forbidden words from a secret,
so an unwired hook is caught there.

## How a change reaches users

```
commit (hooks) --> push to dev --> CI builds and tests what changed --> release --> main
                                    (amd64 + arm64, clean containers)     (apt/release.sh, signed)
```

| Branch | Holds | APT suite | Moved by |
|---|---|---|---|
| `dev` | work, pushed as it is committed | `forky-testing` gets it at a release | a push |
| `main` | what users of the archive have now | `forky-testing` today; the `main` suite once it exists | a release, fast-forward, never by hand |

`main` is the default branch, so the repository shows what users have; open pull requests against
`dev`.

1. **Before a commit**, the hooks check it. Building and testing is CI's work (step 2); build
   locally when you want to see a package first: `packages/build.sh <package>` runs its lintian
   checks and its own `test.sh` in clean containers, and `packages/build.sh --test-only <package>`
   runs the install test again on what `build/<package>` already holds. Needles
   ([docs/shell.md](docs/shell.md) rule 33) run their tests locally.
2. **Push to `dev`.** CI (`.github/workflows/packages.yml`) builds and tests on amd64 and arm64 every
   package whose inputs changed since the last green run; the others it takes from that run, so every
   run holds every package, and tests again those that install a changed package in their test.
   `lint.yml` and `apt.yml` run too, and a release takes only a commit all three passed. A red run is
   fixed by a new commit on `dev`.
3. **The watch** (`.github/workflows/watch.yml`, every day) follows what moves outside the
   repository: a new Debian version of a package we rebuild starts `packages.yml` on `dev`, which
   rebuilds it with our patches, and on Mondays it starts a rebuild of every package; a new upstream
   release or a package of ours that Debian can no longer install becomes an issue labelled
   `watch-debian` or `watch-upstream` ([packages/README.md](packages/README.md)).
4. **Release** a green `dev` commit with `apt/release.sh` (`all` runs its steps in a row): it takes
   that run's packages (built once, in CI), signs the archive with the maintainer's subkey, checks it,
   uploads it, and moves `main` to that commit. Nothing reaches the archive or `main` any other way.
5. **Later, two suites:** releases from `dev` go to `testing` only, and a checked group is copied to
   `main` (the archive's) in one step, which then moves `main` (the branch). `git log main..dev` reads
   as "built and tested, not yet with users".

Each clone may also keep a list of words that must never be published, one per line, in
`.git/info/forbidden-words` (inside `.git`, so never committed): host names, home paths, the names of
private tools. The hooks refuse any staged line or commit message that contains one of them.

## Rules

- **This repository is public.** Do not commit research notes, session logs, machine details
  (disk serials, hostnames, IP addresses, home paths), server details, e-mail addresses or secrets.
  Working notes live outside the repository.
- **Licence.** New files are GPL-2.0-or-later, `Copyright (C) <year> The Dodotux authors`.
  Patches in `labwc/` modify Labwc and follow its licence, GPL-2.0-only.
- **Commits** follow [Conventional Commits](https://www.conventionalcommits.org/):
  `<type>[optional scope]: <description>`, in English, imperative mood, lowercase, no trailing period.
  Commit with an address you are happy to publish; a GitHub noreply address works.
- **Language.** Code, comments, file names and commit messages are in English. Translations of the
  website live in `site/<lang>/` (Russian in `site/ru/`); nothing else carries another language.
- **Names.** Dodotux is the project and the desktop (Dodo for short); Dodotux Nest is the whole
  system on Debian. The `dodotux` package installs the desktop and must mean the same on any
  distribution. Whatever could run on another distribution carries the short prefix: packages
  `dodo-*`, commands, `/usr/share/dodo`, `/etc/dodo`, `DODO_*` variables; identifiers (settings
  schemas, D-Bus names, application IDs) are `org.dodotux.*`. What belongs to Debian packaging
  and our archive is `dodotux-*`: the `dodotux-nest` metapackage (`dodotux` plus the system's
  defaults), the archive keyring, the installer. Rebuilds of Debian packages carry `+dodotux<N>`
  (`+dodobian<N>` until December 2026). The old names `dodobian-desktop`,
  `dodobian-archive-keyring` and `dodo-desktop` are no longer built.
  Chamarel is the visual style of the desktop (GTK and labwc themes, icons): made to be installed on
  any distribution on its own, it ships as `chamarel-*` packages that the `dodo-*` ones depend on.
- **Settings** of our own components live in GSettings; what our packages ship is listed by kind
  ([docs/settings.md](docs/settings.md)).
- **Generated files** are regenerated from their tools in `brand/tools/` and `brand/chamarel/tools/`,
  never edited by hand.
- **Shell scripts** follow [docs/shell.md](docs/shell.md); a new test is proven check by check: each
  check is made to fail once by a needle of its own (rule 33).
- **Configs ship as Debian packages**, so `apt upgrade` updates them. No `git clone` installers.
- **Our own components** build with meson on any distribution; `debian/` only packages them, and
  the defaults of Dodotux Nest live in `dodotux-nest` ([docs/components.md](docs/components.md)).
- **systemd stays in the session.** Our programs (the compositor, the portal, the desktop, the panel,
  the apps) run without systemd: nothing they cannot do without calls logind or sd-bus; D-Bus goes
  through GLib and the seat through libseat. systemd belongs to the session's glue (`dodo-session`:
  its units and scopes) and to Dodotux Nest, so the desktop can be carried to a system without it,
  FreeBSD included.
