#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Build one of our Debian packages in a clean debian:forky container, check it, and test that it
# installs and purges cleanly in a second clean container.
# Usage: packages/build.sh <package>        e.g. packages/build.sh dodo-theme
#        packages/build.sh --test-only <package>
#                               only the install test, of the packages already in build/<package>
#                               (CI: taken from an earlier run, when only a package of its test-with
#                               changed: the bytes are the same, what they are installed with is not)
# Output: build/<package>/ (.deb, .dsc and source tarballs, .changes, .buildinfo, lintian.txt,
#         test/ with what the package test leaves to look at).
# Needs docker; installs nothing on the host. Any failed check fails the build.
#
# Six kinds of package:
#   packages/<package>/debian/  our own package, built from the files git knows in this directory
#                               (stage a new one before a build) and the brand/ files its brand.list
#                               names, which git must know too
#   packages/<package>/debian/source/format "3.0 (quilt)"
#                               our own component (docs/components.md): its version is its own and
#                               the Debian revision ours. The orig tarball holds the files git knows
#                               in the package directory, without debian/, packed in the container
#                               with fixed owners, times and modes (the time of the first
#                               debian/changelog entry of the version). The revision is always -1:
#                               the archive refuses other bytes under an orig name it already has,
#                               and nothing here can tell that only debian/ changed.
#   packages/<package>/upstream a project that is not in Debian, packaged by us: the file names the
#                               release tarball (url) and its sha256; it is fetched and checked on
#                               the host before the build, and our debian/ goes on top. The upstream
#                               version is the debian/changelog version up to its last "-".
#   packages/<package>/components  our own source built together with releases of other projects
#                               (Debian 3.0 (quilt) component tarballs): the file lists each release,
#                               "<name> <version> <url> <sha256>", fetched and checked on the host and
#                               unpacked into <name>/ of the source; the main tarball holds the files
#                               git knows in the package directory, without debian/, packed in the
#                               container with fixed owners, times and modes. The latest
#                               debian/changelog entry names every release ("kora 2.0.6"), the url
#                               names its version, and the revision is always -1.
#   packages/<package>/binary   a project that is not in Debian, shipped as the program files its
#                               release publishes, one per architecture: "<arch> <url> <sha256>" a
#                               line, for exactly the architectures of the binary package in
#                               debian/control. Each is fetched and checked on the host; the orig
#                               tarball holds them alone, as <arch>/<package>, packed in the container
#                               with fixed owners, modes and times (the time of the first
#                               debian/changelog entry of the upstream version), so every build of
#                               every architecture gives the same bytes, and a new Debian revision
#                               (debian/ alone changed) keeps them. Each url names the upstream
#                               version as a directory of its path.
#   packages/<package>/series   a Debian package rebuilt with our patches: the source comes from
#                               the archive, the patches listed in series are added to its quilt
#                               stack, and the version gets "+dodotux<N>" (N from the file revision).
#                               What reaches users, and why every new Debian revision has to be
#                               rebuilt: apt/README.md.
#                               Extra Build-Depends our patches need go in build-depends.
#
# Checks:
#   - theme files are not stale against Chamarel's palette (its tool from the copy of its release,
#     brand/chamarel/tools/theme.py --consumer brand/theme-targets.json --check, from the top)
#   - own packages: every *.xml passes xmllint, every *.json passes jq (strict JSON: no comments)
#   - lintian finds no errors (warnings and info are reported, not fatal). One error is passed over in
#     the Debian packages we rebuild, whose debian/copyright is Debian's: see where lintian runs
#   - the binary packages install, remove and purge in a clean container, leaving no files behind
#   - packages/<package>/test.sh, if there is one, passes in that container after install; a package
#     built from a release (upstream, components) may instead name a test its release brings, in
#     packages/<package>/test-in-source: one path in the source as dpkg-source lays it out (a
#     component under its name), whose test.sh runs the same way, that directory at /pkg
#
# A package that depends on another of ours lists it in packages/<package>/test-with: that package's
# build/<other>/*.deb is installed alongside in the install test (and built first if missing).
# DODOTUX_BUILD_IN_PLACE, when set, names the only packages that may be built that way (CI's meta
# job, where the others come from the run's artifacts): any other one missing from build/ is refused,
# all of them named at once, before this package is built. A package built in place checks its own
# list when its build starts, which is after this package has been built: that refusal comes later.
set -eu
test_only=
if [ "${1:-}" = --test-only ]; then test_only=1; shift; fi
pkg=${1:?usage: packages/build.sh [--test-only] <package>}
root=$(cd "$(dirname "$0")/.." && pwd)
dir="$root/packages/$pkg"
if [ -f "$dir/components" ]; then kind=components
elif [ -f "$dir/upstream" ]; then kind=upstream
elif [ -f "$dir/binary" ]; then kind=binary
elif [ -d "$dir/debian" ]; then
  kind=own
  rc=0; format=$(cat "$dir/debian/source/format" 2>/dev/null) || rc=$?
  [ "$rc" = 0 ] || [ ! -e "$dir/debian/source/format" ] || { echo "build.sh: could not read $dir/debian/source/format" >&2; exit 2; }
  [ "$format" != "3.0 (quilt)" ] || kind=component
elif [ -f "$dir/series" ]; then kind=patched
else echo "no such package: $pkg" >&2; exit 1
fi
sibs=
if [ -f "$dir/test-with" ]; then
  rc=0; list=$(grep -v -e "^#" -e "^$" "$dir/test-with") || rc=$?
  [ "$rc" -le 1 ] || { echo "build.sh: could not read $dir/test-with" >&2; exit 2; }
  # Only what package names are made of, and whitespace, before the list is split into words: no
  # character a split would expand as a pattern of file names ever reaches a loop below.
  rest=$(printf '%s' "$list" | LC_ALL=C tr -d 'a-z0-9+.\t\n -')
  [ -z "$rest" ] || { echo "build.sh: $dir/test-with: package names only, not '$rest'" >&2; exit 2; }
  sibs=$(printf '%s\n' "$list" | tr '\n' ' ')
  # shellcheck disable=SC2086 # $sibs holds package names separated by spaces, split on purpose
  for s in $sibs; do
    case $s in [!a-z0-9]* | ?) echo "build.sh: $dir/test-with: '$s' is not a package name" >&2; exit 2 ;; esac
  done
fi
# A test the release brings: one path in its source (refused on any other kind, beside test.sh, or
# when it could lead out of the source).
in_source=
if [ -e "$dir/test-in-source" ]; then
  case $kind in upstream | components) ;; *) echo "$dir/test-in-source: only a package built from a release (upstream, components) runs a test of its source" >&2; exit 1 ;; esac
  [ ! -e "$dir/test.sh" ] || { echo "$dir: test.sh and test-in-source both: a package has one test" >&2; exit 1; }
  rc=0; in_source=$(grep -v -e "^#" -e "^$" "$dir/test-in-source") || rc=$?
  [ "$rc" -le 1 ] || { echo "build.sh: could not read $dir/test-in-source" >&2; exit 2; }
  rest=$(printf '%s' "$in_source" | LC_ALL=C tr -d 'a-z0-9._/-')
  # One line: $(...) drops the newline at the end of what tr leaves, so a second line is refused here.
  case $in_source in '' | /* | *..* | *'
'*) rest=bad ;; esac
  [ -z "$rest" ] || { echo "$dir/test-in-source: one relative path in the source, not '$in_source'" >&2; exit 1; }
fi
# The downloads of one build share half an hour, each getting what is left: the CI job has an hour, and a
# build takes up to some twenty minutes. A slow server is waited for, a stalled one is not: under 1 KiB/s
# for a minute ends a download, and so does a connection not made within a minute.
fetch_until=
# <url> <file>: a download over https. A failed one names its url, leaves no file and exits 2 (could not).
fetch() {
  f_now=$(date +%s)
  [ -n "$fetch_until" ] || fetch_until=$((f_now + 1800))
  f_left=$((fetch_until - f_now))
  [ "$f_left" -gt 0 ] || { echo "build.sh: the downloads of this build took half an hour: could not fetch $1" >&2; exit 2; }
  f_rc=0
  curl -fsSL --proto '=https' --connect-timeout 60 --speed-limit 1024 --speed-time 60 --max-time "$f_left" -o "$2" "$1" || f_rc=$?
  [ "$f_rc" = 0 ] || { echo "build.sh: could not fetch $1 (curl exit $f_rc)" >&2; rm -f "$2"; exit 2; }
}
# Is <package> built in build/? As the install test counts it: a .deb that is not debug symbols.
built() {
  for f in "$root/build/$1/"*.deb; do
    case $f in *-dbgsym_*) ;; *) [ ! -e "$f" ] || return 0 ;; esac
  done
  return 1
}
if [ -n "${DODOTUX_BUILD_IN_PLACE+set}" ]; then
  missing=
  # shellcheck disable=SC2086 # $sibs holds package names separated by spaces, split on purpose
  for s in $sibs; do
    built "$s" && continue
    case " $DODOTUX_BUILD_IN_PLACE " in *" $s "*) continue ;; esac
    missing="$missing $s"
  done
  if [ -n "$missing" ]; then
    why="$pkg needs$missing, not in build/ and not to be built here (DODOTUX_BUILD_IN_PLACE: $DODOTUX_BUILD_IN_PLACE): their build jobs left no package, or they are missing from the workflow's build matrix"
    [ "${GITHUB_ACTIONS:-}" != true ] || echo "::error::build.sh: $why"
    echo "build.sh: $why" >&2
    exit 1
  fi
fi
out="$root/build/$pkg"
if [ -n "$test_only" ]; then
  built "$pkg" || { echo "build.sh: --test-only: no package of $pkg in build/$pkg to test: build it, or take it from a run" >&2; exit 1; }
  # What an earlier test left to look at is not this test's.
  rm -rf "$out/test"
else
  rm -rf "$out" && mkdir -p "$out"
fi
# Pinned to a multi-arch index digest (amd64 and arm64), so every build starts from the same image.
# Refresh: docker buildx imagetools inspect debian:forky
image=${DODOTUX_BUILD_IMAGE:-debian:forky@sha256:f3671d5a279b1ae356c7318ce6cdb84c600c2063d708ee97d3cce607bebfb85a}

# Theme files are generated from Chamarel's palette (brand/chamarel/): refuse to build from stale or hand-edited ones.
(cd "$root" && python3 brand/chamarel/tools/theme.py --consumer brand/theme-targets.json --check)
# With --test-only nothing is fetched or built: the packages in build/<package> are tested as they are.
if [ -z "$test_only" ]; then
  if [ "$kind" = upstream ]; then
    echo "--- fetch"
    for t in curl sha256sum; do
      command -v "$t" >/dev/null || { echo "build.sh: $t is missing: could not fetch and check the upstream release" >&2; exit 2; }
    done
    # Exactly one url and one sha256 line: a second url left behind on a release bump must not pass.
    for k in url sha256; do
      rc=0; n=$(grep -c "^$k " "$dir/upstream") || rc=$?
      [ "$rc" -le 1 ] || { echo "build.sh: could not read $dir/upstream" >&2; exit 2; }
      [ "$n" = 1 ] || { echo "$dir/upstream: needs exactly one '$k' line, has $n" >&2; exit 1; }
    done
    url=$(sed -n 's/^url //p' "$dir/upstream")
    sum=$(sed -n 's/^sha256 //p' "$dir/upstream")
    case $url in https://*) ;; *) echo "$dir/upstream: url must start with https://, is: $url" >&2; exit 1 ;; esac
    case $sum in *[!0-9a-f]* | '') echo "$dir/upstream: sha256 must be 64 hex digits" >&2; exit 1 ;; esac
    [ ${#sum} = 64 ] || { echo "$dir/upstream: sha256 must be 64 hex digits" >&2; exit 1; }
    ver=$(sed -n '1s/^[^ ]* (\([^)]*\)).*/\1/p' "$dir/debian/changelog")
    uver=${ver%-*}
    case $uver in '' | *[!0-9A-Za-z.+~]*) echo "$dir/debian/changelog: no upstream version in '$ver'" >&2; exit 1 ;; esac
    # The url names the release the changelog names: a url bumped without a changelog entry would
    # build new content under the old version, the same file name in the archive with other bytes.
    case $url in *"$uver"*) ;; *) echo "$dir/upstream: url does not name version $uver of debian/changelog" >&2; exit 1 ;; esac
    case $url in *.tar.gz) ext=gz ;; *.tar.xz) ext=xz ;; *) echo "$dir/upstream: url is not a .tar.gz or .tar.xz" >&2; exit 1 ;; esac
    orig="$out/${pkg}_${uver}.orig.tar.$ext"
    fetch "$url" "$orig"
    echo "$sum  $orig" | sha256sum -c --quiet - || { echo "$url: sha256 differs from $dir/upstream" >&2; rm -f "$orig"; exit 1; }
  fi
  if [ "$kind" = binary ]; then
    echo "--- fetch"
    for t in curl sha256sum; do
      command -v "$t" >/dev/null || { echo "build.sh: $t is missing: could not fetch and check the release files" >&2; exit 2; }
    done
    ver=$(sed -n '1s/^[^ ]* (\([^)]*\)).*/\1/p' "$dir/debian/changelog")
    uver=${ver%-*}
    case $uver in '' | *[!0-9A-Za-z.+~]*) echo "$dir/debian/changelog: no upstream version in '$ver'" >&2; exit 1 ;; esac
    # The architectures of the one binary package: a file for each, and none for any other.
    rc=0; archs=$(sed -n 's/^Architecture: *//p' "$dir/debian/control") || rc=$?
    [ "$rc" = 0 ] || { echo "build.sh: could not read $dir/debian/control" >&2; exit 2; }
    case $archs in
    # No wildcard (any, all, linux-any, any-amd64): each word is an architecture a file is for.
    '' | *[!a-z0-9\ -]* | *any* | *all*)
      echo "$dir/debian/control: needs one binary package whose Architecture names architectures, has '$archs'" >&2; exit 1 ;;
    esac
    rm -rf "$out/.bin" && mkdir "$out/.bin"
    seen=
    sums=
    # A last line without its newline is still a line.
    while read -r arch url sum extra || [ -n "$arch" ]; do
      case $arch in '' | '#'*) continue ;; esac
      [ -z "$extra" ] && [ -n "$sum" ] || { echo "$dir/binary: '$arch' needs exactly: arch url sha256" >&2; exit 1; }
      case " $archs " in *" $arch "*) ;; *) echo "$dir/binary: $arch is not an architecture of debian/control ($archs)" >&2; exit 1 ;; esac
      case " $seen " in *" $arch "*) echo "$dir/binary: $arch is listed twice" >&2; exit 1 ;; esac
      seen="$seen $arch"
      case $url in https://*) ;; *) echo "$dir/binary: $arch: url must start with https://, is: $url" >&2; exit 1 ;; esac
      case $sum in *[!0-9a-f]*) echo "$dir/binary: $arch: sha256 must be 64 hex digits" >&2; exit 1 ;; esac
      [ ${#sum} = 64 ] || { echo "$dir/binary: $arch: sha256 must be 64 hex digits" >&2; exit 1; }
      # One file for one architecture: a line copied from another architecture would ship its program.
      case " $sums " in *" $sum "*) echo "$dir/binary: $arch has the sha256 of another line: each architecture has a file of its own" >&2; exit 1 ;; esac
      sums="$sums $sum"
      # The url names the release the changelog names, as a whole directory ("0.9.5" is not found in
      # "0.9.50"): a url bumped without a changelog entry would put other bytes under the old orig name.
      case $url in */"$uver"/* | */v"$uver"/*) ;; *) echo "$dir/binary: $arch: url does not name version $uver of debian/changelog as a directory" >&2; exit 1 ;; esac
      f="$out/.bin/$arch"
      fetch "$url" "$f"
      echo "$sum  $f" | sha256sum -c --quiet - || { echo "$url: sha256 differs from $dir/binary" >&2; rm -f "$f"; exit 1; }
    done < "$dir/binary"
    # shellcheck disable=SC2086 # $archs holds architecture names separated by spaces, split on purpose
    for a in $archs; do
      case " $seen " in *" $a "*) ;; *) echo "$dir/binary: no line for $a, an architecture of debian/control" >&2; exit 1 ;; esac
    done
  fi
  # Our files in the source: those git knows in this package directory. Nothing untracked or ignored
  # (notes, a build directory, a release unpacked to try assemble.sh) goes into the published source.
  # NUL-separated and relative to the package directory, as tar reads it (--null --no-recursion); in
  # .modes the same files as git keeps them ("<mode> <object> <stage>\t<path>"), for their modes.
  # Arguments: pathspecs of what is left out (':!debian' for the main tarball of a component).
  main_files() {
    command -v git >/dev/null || { echo "build.sh: git is missing: could not list the files of $pkg" >&2; exit 2; }
    rc=0; git -C "$dir" ls-files -z -- . "$@" > "$out/.main" || rc=$?
    [ "$rc" = 0 ] || { echo "build.sh: git ls-files failed in $dir: could not list the files of $pkg" >&2; exit 2; }
    rc=0; git -C "$dir" ls-files -z -s -- . "$@" > "$out/.modes" || rc=$?
    [ "$rc" = 0 ] || { echo "build.sh: git ls-files failed in $dir: could not list the modes of the files of $pkg" >&2; exit 2; }
    [ -s "$out/.main" ] || { echo "build.sh: git knows no files of packages/$pkg to pack${1:+ (besides debian/)}: git add them" >&2; exit 1; }
    # A file git knows that is gone from the tree (removed or moved without git) could not be packed.
    rc=0; gone=$(git -C "$dir" ls-files --deleted -- . "$@") || rc=$?
    [ "$rc" = 0 ] || { echo "build.sh: git ls-files failed in $dir: could not list the files of $pkg gone from the tree" >&2; exit 2; }
    [ -z "$gone" ] || { printf 'build.sh: git knows files of packages/%s that are not in the tree: git rm them or restore them:\n%s\n' "$pkg" "$gone" >&2; exit 1; }
  }
  if [ "$kind" = component ]; then
    ver=$(sed -n '1s/^[^ ]* (\([^)]*\)).*/\1/p' "$dir/debian/changelog")
    case $ver in *-1) ;; *) echo "$dir/debian/changelog: '$ver': an own component is always revision -1 (its orig holds every file but debian/); change the component's version" >&2; exit 1 ;; esac
    main_files ':!debian'
  fi
  if [ "$kind" = components ]; then
    echo "--- fetch"
    for t in curl sha256sum git; do
      command -v "$t" >/dev/null || { echo "build.sh: $t is missing: could not fetch and check the component releases" >&2; exit 2; }
    done
    ver=$(sed -n '1s/^[^ ]* (\([^)]*\)).*/\1/p' "$dir/debian/changelog")
    uver=${ver%-*}
    case $uver in '' | *[!0-9A-Za-z.+~]*) echo "$dir/debian/changelog: no upstream version in '$ver'" >&2; exit 1 ;; esac
    # The orig tarballs are named by the upstream version alone, and the main one holds our own files:
    # any change, ours or a component's, needs a new upstream version, never a new Debian revision,
    # or the archive would get other bytes under a file name it already has.
    case $ver in *-1) ;; *) echo "$dir/debian/changelog: '$ver': a package of components is always revision -1; change the upstream version" >&2; exit 1 ;; esac
    # The latest changelog entry, up to the next one: it names every component release it builds.
    # Words only, so that "kora 2.0.6" is not found inside "kora 2.0.60".
    entry=$(awk 'NR > 1 && /^[^ ]/ { exit } { print }' "$dir/debian/changelog" | tr -c '0-9A-Za-z.+~-' ' ' | tr -s ' ')
    entry=" $(printf '%s' "$entry" | sed 's/\. / /g; s/\.$//') "
    main_files ':!debian'
    tr '\0' '\n' < "$out/.main" > "$out/.main-lines"
    # Each component: "<name> <version> <url> <sha256>", unpacked into <name>/ of the source.
    names=
    while read -r name cver url sum extra; do
      case $name in '' | '#'*) continue ;; esac
      [ -z "$extra" ] && [ -n "$sum" ] || { echo "$dir/components: '$name' needs exactly: name version url sha256" >&2; exit 1; }
      case $name in *[!a-z0-9]*) echo "$dir/components: component name '$name' is not [a-z0-9]+" >&2; exit 1 ;; esac
      case " $names " in *" $name "*) echo "$dir/components: $name is listed twice" >&2; exit 1 ;; esac
      names="$names $name"
      case $url in https://*) ;; *) echo "$dir/components: $name: url must start with https://, is: $url" >&2; exit 1 ;; esac
      case $sum in *[!0-9a-f]*) echo "$dir/components: $name: sha256 must be 64 hex digits" >&2; exit 1 ;; esac
      [ ${#sum} = 64 ] || { echo "$dir/components: $name: sha256 must be 64 hex digits" >&2; exit 1; }
      case $cver in *[!0-9A-Za-z.+~-]*) echo "$dir/components: $name: bad version '$cver'" >&2; exit 1 ;; esac
      # The url names the version, and the latest changelog entry names the release: a bumped line
      # without an entry would build other bytes under a file name the archive already has.
      case $url in */"$cver".tar.* | */v"$cver".tar.* | *-"$cver".tar.*) ;; *) echo "$dir/components: $name: url does not name version $cver" >&2; exit 1 ;; esac
      case $entry in *" $name $cver "*) ;; *) echo "$dir/debian/changelog: the latest entry does not name $name $cver" >&2; exit 1 ;; esac
      if grep -q "^$name/" "$out/.main-lines"; then echo "packages/$pkg/$name/ is in git: it would clash with the $name component" >&2; exit 1; fi
      case $url in *.tar.gz) ext=gz ;; *.tar.xz) ext=xz ;; *) echo "$dir/components: $name: url is not a .tar.gz or .tar.xz" >&2; exit 1 ;; esac
      f="$out/${pkg}_${uver}.orig-$name.tar.$ext"
      fetch "$url" "$f"
      echo "$sum  $f" | sha256sum -c --quiet - || { echo "$url: sha256 differs from $dir/components" >&2; rm -f "$f"; exit 1; }
    done < "$dir/components"
    [ -n "$names" ] || { echo "$dir/components: no component listed" >&2; exit 1; }
    rm "$out/.main-lines"
  fi
  # An own package: its files git knows, debian/ with them (a native source holds it), and the files
  # of brand/ it takes, read by packages/brand-list.sh (the one reading of brand.list, which
  # packages/ci-plan.sh shares), for the container to copy; those git keeps executable in .brand-x.
  if [ "$kind" = own ]; then
    main_files
    rc=0; sh "$root/packages/brand-list.sh" "$pkg" > "$out/.brand" || rc=$?
    [ "$rc" = 0 ] || exit "$rc"
    : > "$out/.brand-x"
    # They go into the source too, so git must know them as well: an untracked one would be in this
    # build alone. The paths are plain (brand-list.sh), so git reads no pathspec magic in them.
    while IFS= read -r f; do
      rc=0; known=$(git -C "$root" ls-files -s -- "$f") || rc=$?
      [ "$rc" = 0 ] || { echo "build.sh: git ls-files failed in $root: could not check $f" >&2; exit 2; }
      [ -n "$known" ] || { echo "packages/$pkg/brand.list: git does not know $f: git add it" >&2; exit 1; }
      case $known in 100755\ *) printf '%s\n' "$f" >> "$out/.brand-x" ;; esac
    done < "$out/.brand"
  fi
  echo "--- build"
  docker run --rm -v "$root:/src:ro" -v "$out:/out" -e PKG="$pkg" -e KIND="$kind" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$image" sh -euc '
      export DEBIAN_FRONTEND=noninteractive
      if [ "$KIND" = patched ]; then
        sed -i "s/^Types: deb$/Types: deb deb-src/" /etc/apt/sources.list.d/debian.sources
      fi
      apt-get update -qq
      apt-get install -y -qq --no-install-recommends build-essential debhelper lintian \
        libxml2-utils jq >/dev/null
      mkdir -p /work && cd /work
      # <dir>: the files listed on the host (git), not the directory as it lies, as the tree has them,
      # with the modes git keeps: 0755 for those it keeps executable, 0644 for the others, whatever the
      # umask of the checkout, a chmod or the file system gave the tree (664, 600, 4755, every file
      # 755), so a source built anywhere has the modes CI gives it. Through files, not pipes, so that a
      # failed tar fails the build.
      take() {
        tar --null --no-recursion --mode=0644 -C "/src/packages/$PKG" -cf /work/take.tar -T /out/.main
        mkdir "$1"
        tar xf /work/take.tar -C "$1"
        rm /work/take.tar
        sed -z -n "s/^100755 [0-9a-f]* [0-9]*\t//p" /out/.modes > /work/exec.list
        (cd "$1" && xargs -0 -r chmod 0755 -- < /work/exec.list)
        rm /work/exec.list /out/.modes
      }
      if [ "$KIND" = own ]; then
        take "/work/$PKG"
        rm /out/.main
        cd "/work/$PKG"
        if [ -s /out/.brand ]; then
          mkdir -p brand
          # With the modes git keeps for them too.
          while IFS= read -r f; do cp "/src/$f" brand/; chmod 0644 "brand/${f##*/}"; done < /out/.brand
          while IFS= read -r f; do chmod 0755 "brand/${f##*/}"; done < /out/.brand-x
        fi
        # A broken config starts silently at login, so it must not build.
        bad=0
        for f in $(find . -name "*.xml" -not -path "./debian/*" | sort); do
          xmllint --noout "$f" || { echo "invalid XML: $f" >&2; bad=1; }
        done
        for f in $(find . -name "*.json" -not -path "./debian/*" | sort); do
          jq empty "$f" || { echo "invalid JSON: $f" >&2; bad=1; }
        done
        [ "$bad" = 0 ]
        # Most of our packages need only debhelper, but one may build something (dodo-theme: Pillow).
        apt-get build-dep -y -qq ./ >/dev/null
      elif [ "$KIND" = upstream ]; then
        apt-get install -y -qq --no-install-recommends dpkg-dev >/dev/null
        cp /out/*.orig.tar.* /work/
        mkdir "/work/$PKG" && tar xf /work/*.orig.tar.* -C "/work/$PKG" --strip-components=1
        # Our packaging only: an upstream that ships its own debian/ would quietly win over ours.
        [ ! -e "/work/$PKG/debian" ] || { echo "the upstream release has its own debian/: refusing to mix it with ours" >&2; exit 1; }
        cp -a "/src/packages/$PKG/debian" "/work/$PKG/debian"
        cd "/work/$PKG"
        apt-get build-dep -y -qq ./ >/dev/null
      elif [ "$KIND" = components ] || [ "$KIND" = component ] || [ "$KIND" = binary ]; then
        apt-get install -y -qq --no-install-recommends dpkg-dev xz-utils >/dev/null
        log="/src/packages/$PKG/debian/changelog"
        ver=$(dpkg-parsechangelog -l "$log" -S Version)
        uver=${ver%-*}
        # The time of the first changelog entry of this upstream version (components are always
        # revision -1, so it is the time of that entry; a binary package keeps it across revisions).
        when=$(dpkg-parsechangelog -l "$log" --all --format rfc822 | awk -v v="$uver" "
          /^Version: / { ours = index(\$2, v \"-\") == 1 }
          /^Timestamp: / && ours { t = \$2 }
          END { print t }")
        [ -n "$when" ] || { echo "$log: no entry of version $uver" >&2; exit 1; }
      fi
      if [ "$KIND" = binary ]; then
        # The release files alone, <arch>/<package>, mode 0755, in a sorted list, packed so that the same
        # files give the same bytes on every architecture: the archive takes the source of one build and
        # refuses other bytes under an orig name it already has.
        top="/work/bin/$PKG-$uver"
        mkdir -p "$top"
        for f in /out/.bin/*; do
          a=${f##*/}
          mkdir -m 0755 "$top/$a" && cp "$f" "$top/$a/$PKG" && chmod 0755 "$top/$a/$PKG"
        done
        chmod 0755 "$top"
        rm -r /out/.bin
        (cd /work/bin && find "$PKG-$uver" -print0 | LC_ALL=C sort -z) > /work/bin.list
        tar --mtime="@$when" --owner=0 --group=0 --numeric-owner --null --no-recursion \
          -C /work/bin -cf /work/main.tar -T /work/bin.list
        xz -9 -T1 -c /work/main.tar > "/work/${PKG}_${uver}.orig.tar.xz"
        rm -r /work/main.tar /work/bin /work/bin.list
        mkdir "/work/$PKG" && tar xf "/work/${PKG}_${uver}.orig.tar.xz" -C "/work/$PKG" --strip-components=1
        cp -a "/src/packages/$PKG/debian" "/work/$PKG/debian"
        cd "/work/$PKG"
        apt-get build-dep -y -qq ./ >/dev/null
      elif [ "$KIND" = components ] || [ "$KIND" = component ]; then
        # The main tarball is ours: the files listed on the host (git, without debian/), in that sorted
        # order, packed here so that the same files always give the same bytes (one GNU tar; owners
        # fixed, modes as git keeps them, every time that of the first entry of the version).
        take /work/stage
        tar --mtime="@$when" --owner=0 --group=0 --numeric-owner --null --no-recursion \
          --transform "s,^,$PKG-$uver/," -C /work/stage -cf "/work/main.tar" -T /out/.main
        rm -r /out/.main /work/stage
        xz -9 -T1 -c /work/main.tar > "/work/${PKG}_${uver}.orig.tar.xz"
        rm /work/main.tar
        mkdir "/work/$PKG" && tar xf "/work/${PKG}_${uver}.orig.tar.xz" -C "/work/$PKG" --strip-components=1
        if [ "$KIND" = components ]; then
          cp /out/*.orig-*.tar.* /work/
          # Each component release unpacks into the directory of its name, as dpkg-source expects.
          for t in /work/*.orig-*.tar.*; do
            c=${t##*.orig-}; c=${c%%.tar.*}
            mkdir "/work/$PKG/$c" && tar xf "$t" -C "/work/$PKG/$c" --strip-components=1
          done
        fi
        cp -a "/src/packages/$PKG/debian" "/work/$PKG/debian"
        cd "/work/$PKG"
        apt-get build-dep -y -qq ./ >/dev/null
      elif [ "$KIND" = patched ]; then
        apt-get install -y -qq --no-install-recommends dpkg-dev >/dev/null
        apt-get source -qq "$PKG" >/dev/null
        cd "$(find /work -mindepth 1 -maxdepth 1 -type d | head -n1)"
        # Our patches may need more than the Debian package builds with.
        if [ -f "/src/packages/$PKG/build-depends" ]; then
          extra=$(grep -v -e "^#" -e "^$" "/src/packages/$PKG/build-depends" | paste -sd, -)
          sed -i "0,/^Build-Depends:/s//Build-Depends: $extra,/" debian/control
        fi
        # From the local source, so the added Build-Depends count too.
        apt-get build-dep -y -qq ./ >/dev/null
        mkdir -p debian/patches && touch debian/patches/series
        grep -v -e "^#" -e "^$" "/src/packages/$PKG/series" | while read -r p; do
          cp "/src/packages/$PKG/patches/$p" debian/patches/
          echo "$p" >> debian/patches/series
        done
        rev=$(cat "/src/packages/$PKG/revision" 2>/dev/null || echo 1)
        src=$(dpkg-parsechangelog -S Source); ver=$(dpkg-parsechangelog -S Version)
        { printf "%s (%s+dodotux%s) unstable; urgency=medium\n\n" "$src" "$ver" "$rev"
          grep -v -e "^#" -e "^$" "/src/packages/$PKG/series" | sed "s/^/  * Dodotux patch: /"
          printf "\n -- dmitrax <4255553+dmitrax@users.noreply.github.com>  %s\n\n" "$(date -R)"
          cat debian/changelog; } > debian/changelog.new
        mv debian/changelog.new debian/changelog
      fi
      # Source and binaries: a rebuilt GPL package has to ship the source of what we changed.
      # -sa lists the upstream tarball in .changes even though the revision is not the first one.
      dpkg-buildpackage -us -uc -sa
      # Only what this build produced: the files listed in .changes (not the archive source it started from).
      ch=$(ls /work/*.changes)
      cp "$ch" /out/
      sed -n "/^Files:/,/^[^ ]/{/^ /p}" "$ch" | awk "{print \$5}" | while read -r f; do cp "/work/$f" /out/; done
      chmod -R a+rX /out
      # Lintian calls the whole text of CC-BY-SA-4.0 in a copyright file an error. The one of xfdesktop4
      # has it (29.12.2026) and comes from Debian, as all of debian/ of a package we rebuild. This tag
      # alone, and in those packages alone; to be dropped when Debian mends that file.
      theirs=
      if [ "$KIND" = patched ]; then theirs="--suppress-tags copyright-file-contains-full-cc-by-sa-4.0-license"; fi
      rc=0
      setpriv --reuid=nobody --regid=nogroup --clear-groups \
        lintian --info --display-info --pedantic --fail-on error $theirs /out/*.changes > /out/lintian.txt 2>&1 \
        || rc=$?
      chown -R "$HOST_UID:$HOST_GID" /out
      exit "$rc"
    ' || { rc=$?; [ -f "$out/lintian.txt" ] && { echo "--- lintian"; cat "$out/lintian.txt"; }; exit "$rc"; }
  rm -f "$out/.brand" "$out/.brand-x"
  ls -l "$out"
  echo "--- lintian"; cat "$out/lintian.txt"
fi

# Install, remove and purge in a clean container. Debug symbols are left out.
# A package may bring its own test, packages/<package>/test.sh, run after install and before purge.
# /dev/udmabuf, when the docker host has it, lets a test render with software GLES2 (llvmpipe).
# A test may leave files for a human to look at (screenshots) in /test-out = build/<package>/test/.
# CI is passed in (GitHub sets CI=true): a test that cannot check what it should says so in CI.
echo "--- install test"
mkdir -p "$out/test"
pkgdir=$dir
# A test the release brings must run: the container is told, and refuses when /pkg holds none (a docker
# that does not see the host's temporary directory would otherwise mount an empty one, and skip it).
pkg_test=
if [ -n "$in_source" ]; then
  # The orig tarballs of this build, unpacked as dpkg-source does: the main one at the top, each component
  # into the directory of its name. Outside build/: CI's artifacts carry no hidden files, and a test of a
  # taken package (--test-only) has only them.
  src=$(mktemp -d "${TMPDIR:-/tmp}/build-test-source.XXXXXX") || { echo "build.sh: cannot make a directory for the source of the test" >&2; exit 2; }
  trap 'rm -rf "$src"' EXIT
  trap 'exit 130' INT TERM HUP
  main=
  for f in "$out/${pkg}_"*.orig.tar.*; do
    [ -e "$f" ] || continue
    [ -z "$main" ] || { echo "build.sh: build/$pkg holds two orig tarballs: cannot tell the source of its test" >&2; exit 1; }
    main=$f
  done
  [ -n "$main" ] || { echo "build.sh: build/$pkg holds no orig tarball: cannot unpack the source of its test" >&2; exit 1; }
  tar xf "$main" -C "$src" --strip-components=1 || { echo "build.sh: could not unpack $main" >&2; exit 2; }
  for f in "$out/${pkg}_"*.orig-*.tar.*; do
    [ -e "$f" ] || continue
    c=${f##*.orig-} c=${c%%.tar.*}
    { mkdir "$src/$c" && tar xf "$f" -C "$src/$c" --strip-components=1; } || { echo "build.sh: could not unpack $f" >&2; exit 2; }
  done
  pkgdir="$src/$in_source"
  pkg_test=required
  [ -f "$pkgdir/test.sh" ] || { echo "$dir/test-in-source: $in_source holds no test.sh in the source" >&2; exit 1; }
fi
# shellcheck disable=SC2086 # $sibs holds package names separated by spaces, split on purpose
for s in $sibs; do
  built "$s" || sh "$root/packages/build.sh" "$s"
done
dev=
if docker run --rm --device /dev/udmabuf "$image" true >/dev/null 2>&1; then dev="--device /dev/udmabuf"; fi
# shellcheck disable=SC2086 # $dev is empty or one option and its argument
docker run --rm $dev -v "$out:/out:ro" -v "$pkgdir:/pkg:ro" -v "$out/test:/test-out" \
  -v "$root/build:/sibs:ro" -e SIBS="$sibs" -e CI="${CI:-}" -e PKG_TEST="$pkg_test" \
  -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$image" sh -euc '
  export DEBIAN_FRONTEND=noninteractive
  debs=$(ls /out/*.deb | grep -v -- "-dbgsym_")
  names=$(for d in $debs; do dpkg-deb -f "$d" Package; done)
  # Our other packages this one depends on: installed alongside, not tested here.
  sibdebs=$(for s in $SIBS; do ls "/sibs/$s/"*.deb | grep -v -- "-dbgsym_"; done)
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends $sibdebs $debs >/dev/null
  if [ -f /pkg/test.sh ]; then
    echo "--- package test"
    rc=0; sh -eu /pkg/test.sh || rc=$?
    chown -R "$HOST_UID:$HOST_GID" /test-out
    [ "$rc" = 0 ]
  elif [ "$PKG_TEST" = required ]; then
    echo "the test of the source is not at /pkg/test.sh in the container: docker did not see the directory it was given"
    exit 1
  fi
  # The file a package diverts others to counts too: it has to go with the package.
  for n in $names; do dpkg-query -L "$n"; done | sed "s/^package diverts others to: //" | sort -u > /tmp/files
  apt-get remove -y -qq $names >/dev/null
  # dpkg, not apt: a package without conffiles is forgotten on remove and apt can no longer find it.
  dpkg --purge $names >/dev/null
  left=$(for n in $names; do dpkg-query -W -f="\${Package} \${Status}\n" "$n" 2>/dev/null; done | grep -v "not-installed" || true)
  [ -z "$left" ] || { echo "still known to dpkg after purge:"; echo "$left"; exit 1; }
  # No diversion of ours may outlive the package.
  divs=$(dpkg-divert --list)
  for n in $names; do
    if printf "%s\n" "$divs" | grep " by $n\$"; then echo "diversion left by $n"; exit 1; fi
  done
  # A path another package still owns is not left behind when it is that package file again, as
  # dpkg --verify of its owner says (a file we divert, such as the os-release of base-files, comes
  # back when the diversion goes); our content left at such a path is still a leftover.
  stray=0
  while read -r f; do
    [ -e "$f" ] && [ ! -d "$f" ] || continue
    owners=$(dpkg-query -S "$f" 2>/dev/null | grep -v "^diversion by " | sed "s/: .*//" | tr -d ",")
    if [ -z "$owners" ]; then echo "left behind: $f"; stray=1; continue; fi
    # $owners: one or more package names, split on purpose
    if dpkg --verify $owners | grep -q " $f\$"; then echo "left behind, not as its owner has it: $f"; stray=1; fi
  done < /tmp/files
  [ "$stray" = 0 ]
  echo "installed, removed and purged:" $names
'
