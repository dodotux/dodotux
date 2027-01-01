# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2027 The Dodotux authors
# shellcheck shell=sh
#
# Test of the dodotux-archive-keyring package: run by packages/build.sh in the install-test container
# after it is installed. By the source the package installs, apt does not ask our archive for i386, also where
# that was added, as Steam wants it.
# The archive here is a small one of the test's own, unsigned. The real one must not be asked: a new key could not be
# released while the archive is signed by the old one, nor a mend of the archive while it is broken. That the
# key and the source of the package open what is released is seen by apt/release.sh check, before every upload.
# Exit 0 when every check passes, 1 when one does not, 2 when it could not test.
export LC_ALL=C
die() { echo "test: $*" >&2; exit 2; }
result=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; result=1; fi; }
tmp=$(mktemp -d) || die "cannot make a temporary directory"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP
chmod 755 "$tmp" # apt reads it as a user of its own

arch=$(dpkg --print-architecture)
dist=$tmp/archive/dists/forky-testing index=main/binary-$arch/Packages
mkdir -p "$dist/${index%/*}" "$tmp/lists" || die "cannot make the archive of the test"
printf 'Package: isle\nVersion: 1\nArchitecture: all\nFilename: isle.deb\nSize: 1\n' >"$dist/$index"
{
	printf 'Suite: forky-testing\nCodename: forky-testing\nComponents: main\nArchitectures: %s\nDate: %s\nSHA256:\n' "$arch" "$(date -Ru)"
	printf ' %s %s %s\n' "$(sha256sum <"$dist/$index" | cut -d ' ' -f 1)" "$(wc -c <"$dist/$index")" "$index"
} >"$dist/Release"
sed "s|^URIs: .*|URIs: file:$tmp/archive|; s|^Signed-By: .*|Trusted: yes|" /etc/apt/sources.list.d/dodotux.sources >"$tmp/test.sources" ||
	die "cannot read the source the package installs"
dpkg --add-architecture i386 || die "could not add i386"
# quiet=0: into a pipe or a file apt-get leaves its notices out.
apt-get -o Dir::Etc::sourcelist="$tmp/test.sources" -o Dir::Etc::sourceparts=/dev/null -o Dir::State::lists="$tmp/lists" \
	-o quiet=0 update >"$tmp/update" 2>&1 && rc=0 || rc=$?
dpkg --remove-architecture i386 || die "could not take i386 away again"
[ -n "$(find "$tmp/lists" -name "*_binary-${arch}_Packages*")" ] && read=yes || read=no
check "apt reads an archive by the source of the package" "0 yes" "$rc $read"
check "and does not ask it for i386" "" "$(tr '\r' '\n' <"$tmp/update" | grep i386 || true)"
exit "$result"
