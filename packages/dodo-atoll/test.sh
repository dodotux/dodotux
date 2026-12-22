# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the dodo-atoll package: run by packages/build.sh in the install-test container after it is
# installed.
#   1. With nothing installed but the package and its dependencies, atoll and atoll-nag start and name
#      their version: the package's, and the commit the release was made of. The package stands in no
#      relation that would put another one aside or in its place: our own rebuild of labwc, which users
#      have, is not installed here.
#   2. Debian's own labwc installs beside it: apt removes neither, both keep the files their packages
#      gave them, both start. labwc stays installed, so the rest runs, and dodo-atoll is purged, beside
#      it. A labwc that cannot be had (the mirror, or Debian's own trouble) is no fault of this package.
#   3. The tests of the release itself (tests/test.sh in its source): rendering, workspaces, outputs, the
#      keyboard, pipe menus, and the names the program and its files go by. Without /dev/udmabuf all but
#      the linking is skipped, and says so; in CI that fails the run.
# Why not test-in-source: those tests read files above their own directory, need packages that Atoll's
# tools/ci-build.sh installs for them, and the tree the package installs (ATOLL_ROOT). All of it is given
# here, from the source package of this build in /out.
# Screenshots go to /test-out. Exit 0 when every check passes, 1 when one does not, 2 when it could not
# test.
export DEBIAN_FRONTEND=noninteractive
die() { echo "test: $*" >&2; exit 2; }
result=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; result=1; fi; }
tmp=$(mktemp -d) || die "cannot make a temporary directory"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

# The one file of build/dodo-atoll that a pattern names.
one() { [ "$#" = 1 ] && [ -f "$1" ] || die "not one file in /out, but: $*"; printf '%s\n' "$1"; }
orig=$(one /out/dodo-atoll_*.orig.tar.gz) || exit 2
dsc=$(one /out/dodo-atoll_*.dsc) || exit 2
deb=$(one /out/dodo-atoll_*.deb) || exit 2
mkdir "$tmp/src" || die "cannot make $tmp/src"
tar -xzf "$orig" -C "$tmp/src" --strip-components=1 || die "could not unpack $orig"
commit=$(cat "$tmp/src/data/commit") || die "no data/commit in $orig"
case $commit in *[!0-9a-f]* | '') die "data/commit in $orig is no commit: '$commit'" ;; esac
[ "${#commit}" = 40 ] || die "data/commit in $orig is no commit: '$commit'"

echo "--- the package alone"
version=$(dpkg-query -W -f '${Version}' dodo-atoll) || die "no version of dodo-atoll"
# <program>: the first line of its --version, or how it failed.
first() {
	out=$("$1" --version 2>&1) && rc=0 || rc=$?
	[ "$rc" = 0 ] || printf 'exit %s: ' "$rc"
	printf '%s\n' "$out" | sed -n 1p
}
says=$(first atoll)
check "atoll starts and names the package's version and the release's commit" \
	"atoll ${version%-*} $(printf '%.12s' "$commit")" "$(printf '%s\n' "$says" | sed 's/ (labwc [^ ,]*, \([0-9a-f]*\))$/ \1/')"
# By its answer alone: like labnag, it exits with 255 after it.
check "atoll-nag starts and names the package's version" "atoll-nag ${version%-*}" \
	"$(first atoll-nag | sed 's/^exit 255: //')"
relations=$(dpkg-query -W -f '${Conflicts}${Breaks}${Replaces}${Provides}' dodo-atoll) || die "cannot read the fields of dodo-atoll"
check "the package conflicts with, breaks, replaces and provides nothing" "" "$relations"

echo "--- beside Debian's labwc"
apt-get install -y -qq --no-install-recommends --download-only labwc >"$tmp/apt" 2>&1 ||
	{ tail -n 15 "$tmp/apt" >&2; die "Debian's labwc could not be fetched: nothing was tested beside it"; }
apt-get install -y -qq --no-install-recommends labwc >"$tmp/apt" 2>&1 && rc=0 || rc=$?
[ "$rc" = 0 ] || tail -n 15 "$tmp/apt"
state() { dpkg-query -W -f '${db:Status-Abbrev}' "$1" 2>/dev/null | tr -d ' ' || true; }
check "labwc installs and dodo-atoll stays" "0 ii ii" "$rc $(state labwc) $(state dodo-atoll)"
# Without both there is nothing to go on with.
[ "$(state labwc) $(state dodo-atoll)" = "ii ii" ] || exit 1
theirs=$(dpkg-query -W -f '${Version}' labwc) || die "no version of labwc"
case $theirs in *dodo*) die "labwc $theirs is a rebuild of ours, not Debian's" ;; esac
check "each has its files as its package holds them" "" "$(dpkg --verify labwc dodo-atoll 2>&1)"
check "both start" "labwc atoll" "$(for p in labwc atoll; do first "$p" | sed 's/ .*//'; done | tr '\n' ' ' | sed 's/ $//')"

echo "--- the tests of the release"
# What Atoll's tools/ci-build.sh installs for them: the packages Atoll is built with (names.sh sets builds up
# to read the commit they are given) and those the tests run.
apt-get build-dep -y -qq --no-install-recommends "$dsc" >/dev/null || die "could not install what dodo-atoll is built with"
apt-get install -y -qq --no-install-recommends binutils file libgl1-mesa-dri libegl-mesa0 grim foot swaybg \
	python3-pywayland fonts-dejavu-core wtype wlr-randr wlrctl fuzzel libwayland-dev xz-utils git \
	adwaita-icon-theme locales >/dev/null || die "could not install what the tests need"
# The tree the package installs, its compressed texts unpacked so that names.sh reads them, without the
# package's own documents: its copyright names the authors of labwc, as it must.
dpkg-deb -x "$deb" "$tmp/root" || die "could not unpack $deb"
rm -r "$tmp/root/usr/share/doc/dodo-atoll" || die "$deb has no documents of its own"
find "$tmp/root/usr/share" -name '*.gz' -exec gzip -d {} + || die "could not unpack the compressed files of $deb"
# Until the next release of Atoll: names.sh allows the name of a source file in the strings of atoll-nag, as
# a build outside the source directory writes it; debhelper builds inside, which writes it one shorter.
! grep -q -e '[^.]\.\./clients/labnag\.c' "$tmp/src/tests/names.sh" ||
	die "tests/names.sh of the release allows debhelper's name by itself: drop the change made here"
sed -i 's|-e \.\./\.\./src/clients/labnag\.c |&-e ../clients/labnag.c |' "$tmp/src/tests/names.sh" ||
	die "could not change tests/names.sh"
[ "$(grep -c -e ' -e \.\./clients/labnag\.c ' "$tmp/src/tests/names.sh")" = 1 ] ||
	die "tests/names.sh of the release did not take the change it needs: look at it again"
ATOLL_ROOT="$tmp/root" ATOLL_COMMIT="$commit" sh "$tmp/src/tests/test.sh" && rc=0 || rc=$?
case $rc in 0) ;; 1) result=1 ;; *) exit "$rc" ;; esac
exit "$result"
