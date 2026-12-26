# apt

The Dodotux APT archive, https://apt.dodotux.org: how its key is made and how packages get into it.

CI builds and tests the packages (`.github/workflows/packages.yml`). Signing and uploading are done by
hand on a machine that holds the archive signing subkey, so neither CI nor the server can sign.

## Channels

| Suite | Base | What |
|---|---|---|
| `forky-testing` | Debian forky | our packages while they are being tested |

One component, `main`; architectures `amd64` and `arm64`, plus sources. Suites carry the name of the
Debian release they are built against, because our binaries link against that release's libraries.

## Using it

The package `dodotux-archive-keyring` installs the key in `/usr/share/keyrings`, the source and a
pin. The source and the pin are symlinks from `/etc/apt` to `/usr/share/dodotux-archive-keyring`,
not conffiles: they change with the package and leave with it on remove, together with the key.
Configuration ships as packages here, so a local edit of either file does not survive the next
upgrade of `dodotux-archive-keyring`.

Until December 2026 the archive was Dodobian's, at `apt.dodobian.org`, and its package was
`dodobian-archive-keyring`. The packages of the old names stay in the archive as they were, frozen:
a release adds no new version of them, and removes nothing. A machine set up from the old address
installs `dodotux-archive-keyring`, `dodotux` and `dodotux-nest` and purges the old packages by hand. The key is
the same. The `Origin` and `Label` of the `Release` file changed with the name, so such a machine
has to accept that once: `apt-get update --allow-releaseinfo-change`.

The pin (`Pin: origin apt.dodotux.org`, priority 995) keeps our packages ahead of Debian's: some of
them are Debian packages rebuilt with our patches (`+dodotux<N>`), and a new Debian revision would
otherwise replace them on upgrade. 995 is above the 990 that `APT::Default-Release` gives, and below
1000, so nothing installed is ever downgraded. The prices: a Debian security update to a package we
rebuild waits until we rebuild it on top of that update (the watch in
[packages/README.md](../packages/README.md) finds it within a day and rebuilds it on `dev`; it reaches
users with the next release); and `apt install -t <release>` no longer
picks Debian's build of a package we also ship, so name it explicitly (`apt install xfce4-panel/unstable`
or `xfce4-panel=<version>`). The pin names the host, so a mirror or a proxy that rewrites the URL is not
covered: a mirror will need its own pin line when there is one.

## The key

`keygen.sh`, run once by hand: an ed25519 primary key that can only certify, and an ed25519 signing
subkey that expires after two years. The primary secret and the revocation certificate go to a password
manager and leave the machine; only the subkey stays in the keyring. The public key is committed as
`packages/dodotux-archive-keyring/keyrings/dodotux-archive-keyring.asc`.

Renewing the subkey or replacing it needs the primary key back from the password manager, and a new
`dodotux-archive-keyring` release before the old subkey expires.

## A release

```sh
apt/release.sh fetch      # packages of the green CI run of the commit dev points at
apt/release.sh build      # aptly: add what is new, snapshot, publish unsigned
apt/release.sh sign       # InRelease and Release.gpg, with the subkey
apt/release.sh check      # a clean container installs from the signed tree with our key only
apt/release.sh upload     # rsync to the server: files, indexes, Release, deletions; then move main
```

or all five in a row, stopping at the first that refuses; only `upload` reads what is typed:

```sh
echo yes | apt/release.sh all
```

`all` gives `sign` no terminal, so the subkey's passphrase comes from a graphical pinentry or the
agent's cache; on a console without either, run the steps one by one.

`fetch` warns, and goes on, when the watch (`watch.yml`) last ran 48 hours ago or more, has never
run, or GitHub cannot say: a stopped watch is noticed at the next release.

- `fetch` takes only a push or manual run of `dev` in this repository: by default the green run of
  the commit `dev` points at; a run named by hand may build an older commit of `dev`, never one outside
  its history. No scheduled run: `packages.yml` has none (the watch starts rebuilds on `dev` as manual
  runs, see [packages/README.md](../packages/README.md)). The commit's own `lint.yml` and `apt.yml` runs
  must be green too: every push or manual run of each on that commit, and at least one (not the newest:
  GitHub does not document the order, and a rerun changes a run in place). None, one still running, a
  red or cancelled one, or GitHub not answering all refuse, and the refusal says what to do (a rerun,
  with its command; a newer commit). `upload` asks again before it sends anything. `main` must be in the commit's history: a release
  moves `main` forward only. A pull request from a fork never qualifies, whatever its branch is called. A new fetch
  voids the last check.
- `build` adds only what the archive does not have yet: a version already published is never
  replaced, a change ships as a new version. Packages are told apart by their `Package` field: none
  of the old names is added, and the keyring package must carry the archive key, as a file. What its
  source and pin do is left to `check`. A suite published under another
  `Origin` and `Label` than the script's is published anew from the same snapshot.
- `check` serves the tree as `apt.dodotux.org` (the old name leads nowhere, so a source that still
  names it fails) over local http in a clean `debian:forky`, so the real
  source and pin are tested: `apt update` of the amd64, arm64 and source indexes with our key only,
  install, every installed package of ours comes from the archive, the pin beats a higher Debian
  version with and without `APT::Default-Release`, and removing the keyring leaves apt clean.
- `upload` refuses a tree that is not the one `check` passed, or one that lacks anything the target
  publishes now (it asks the target first and refuses when it cannot), a commit that is no longer on
  `dev` or that `main` has moved past or aside since, and asks before it sends. After the upload it
  moves `main` to the commit the tree was built from, with a plain push (fast-forward or nothing); a
  cut-off upload or a refused push says so and how to finish.

aptly runs in the same pinned `debian:forky` image as `packages/build.sh`. Its database and snapshots
are the archive's state and live outside the repository, in `~/.local/share/dodotux/aptly`, on the
machine that publishes. `build` starts from an empty state only when the upload target holds no
Release: an empty state would drop every package published before. Both guards ask the target over
the same rsync and ssh the upload uses, not the web server in front of it, and no answer is never
read as "no release". The upload target is read from `~/.config/dodotux/release.conf`
(`upload_to=`, `upload_ssh=`), which is not part of this repository.
