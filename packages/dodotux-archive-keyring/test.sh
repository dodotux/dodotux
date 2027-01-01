# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2027 The Dodotux authors
# shellcheck shell=sh
#
# Test of the dodotux-archive-keyring package: run by packages/build.sh in the install-test container
# after it is installed. apt reads our archive by the source and the key the package installs, and has
# nothing to say about it, also where i386 was added, as Steam wants it.
# Exit 0 when every check passes, 1 when one does not, 2 when it could not test (our archive out of reach).
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
die() { echo "test: $*" >&2; exit 2; }
result=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; result=1; fi; }
tmp=$(mktemp -d) || die "cannot make a temporary directory"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

apt-get install -y -qq --no-install-recommends ca-certificates >"$tmp/apt" 2>&1 || { tail -n 15 "$tmp/apt" >&2; die "could not install ca-certificates"; }
/usr/lib/apt/apt-helper download-file https://apt.dodotux.org/dists/forky-testing/InRelease "$tmp/InRelease" >"$tmp/apt" 2>&1 ||
	{ tail -n 5 "$tmp/apt" >&2; die "our archive is out of reach"; }
dpkg --add-architecture i386 || die "could not add i386"
# Our source alone. quiet=0: into a pipe or a file apt-get leaves its notices out.
apt-get -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/dodotux.sources -o Dir::Etc::sourceparts=/dev/null \
	-o APT::Get::List-Cleanup=0 -o quiet=0 update >"$tmp/update" 2>&1 && rc=0 || rc=$?
dpkg --remove-architecture i386 || die "could not take i386 away again"
check "apt reads the archive by the source and the key of the package" "0 yes" \
	"$rc $([ -n "$(find /var/lib/apt/lists -name "apt.dodotux.org_*_binary-$(dpkg --print-architecture)_Packages*")" ] && echo yes || echo no)"
check "and has nothing to say about it where i386 was added" "" "$(tr '\r' '\n' <"$tmp/update" | grep -E '^(N|W|E|Notice|Warning|Error): ' || true)"
exit "$result"
