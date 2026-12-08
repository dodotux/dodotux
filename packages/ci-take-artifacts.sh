#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# For the meta job of .github/workflows/packages.yml: puts the packages this CI run built into
# build/<package>/, where packages/build.sh looks for a package it installs alongside, so a
# metapackage's install test takes the bytes built in their own jobs instead of building them again.
# A package is taken even when its own job failed its checks: that run is red, and is never released.
# Each artifact is a directory <package>-<arch> under <artifacts>; only amd64 and all ones are taken
# (the metapackages test on amd64), and never a metapackage: they run side by side, so one may or may
# not be uploaded yet, and packages/build.sh builds it in place.
# Every package the metapackage's install test needs must have come: those in its test-with, and
# those in the test-with of each metapackage it builds in place, and so on. Otherwise build.sh would
# build it here again, quietly and slowly, from bytes no build job tested. A test-with list is read as
# packages/build.sh reads it: comment and empty lines left out, the rest split on whitespace.
#
# Usage: packages/ci-take-artifacts.sh <metapackage> <artifacts>
#        META (environment): the metapackages, separated by spaces; <metapackage> must be one.
#        Run from the repository's root.
# Exit:  0 every package needed is in build/; 1 refused: a package needed did not come;
#        2 could not: a bad call, no artifacts, an artifact named unlike a package, a failed copy.
set -eu
export LC_ALL=C
# In GitHub Actions a refusal is also an annotation of the run, not only a line of the step's log.
say() {
	if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::error::ci-take-artifacts: $*"; fi
	echo "ci-take-artifacts: $*" >&2
}
die() { say "$*"; exit 2; }
[ "$#" = 2 ] || die "usage: packages/ci-take-artifacts.sh <metapackage> <artifacts>"
pkg=$1 built=$2
meta=${META:-}
[ -n "$meta" ] || die "META is empty: it names the metapackages"
is_meta() { case " $meta " in *" $1 "*) return 0 ;; esac; return 1; }
is_meta "$pkg" || die "$pkg is not in META ($meta)"
[ -f "packages/$pkg/test-with" ] || die "no packages/$pkg/test-with: run from the repository's root"
[ -d "$built" ] || die "no artifacts in $built"

took=0
for d in "$built"/*/; do
	[ -d "$d" ] || continue
	a=$(basename "$d")
	case $a in *-all | *-amd64) ;; *) continue ;; esac
	p=${a%-*}
	# A name that comes from outside the script: a Debian package name, or nothing is copied.
	case $p in '' | [!a-z0-9]* | *[!a-z0-9+.-]*) die "artifact $a is not named <package>-<arch>" ;; esac
	if is_meta "$p"; then continue; fi
	# A job that failed before it built leaves an artifact with no package: the check below names it.
	set -- "$d"*.deb
	[ -e "$1" ] || continue
	mkdir -p "build/$p" || die "cannot make build/$p"
	cp "$@" "build/$p/" || die "cannot copy the packages of $a"
	took=$((took + 1))
done
[ "$took" -gt 0 ] || die "no packages in the artifacts in $built"

# The packages needed, metapackages followed into their own test-with, each once. The lists hold
# Debian package names (no whitespace in them), so they are split on whitespace, as build.sh splits them.
need=
seen=" $pkg "
todo=$pkg
while [ -n "$todo" ]; do
	cur=${todo%% *}
	if [ "$cur" = "$todo" ]; then todo=; else todo=${todo#* }; fi
	f=packages/$cur/test-with
	[ -f "$f" ] || continue
	# shellcheck disable=SC2013 # words, not lines: as packages/build.sh reads the same file
	for s in $(grep -v -e '^#' -e '^$' "$f"); do
		case $seen in *" $s "*) continue ;; esac
		seen="$seen$s "
		if is_meta "$s"; then todo="${todo:+$todo }$s"; else need="$need $s"; fi
	done
done
missing=
# shellcheck disable=SC2086 # $need holds package names separated by spaces, split on purpose
for s in $need; do
	set -- "build/$s/"*.deb
	[ -e "$1" ] || missing="$missing $s"
done
if [ -n "$missing" ]; then
	say "not in this run's artifacts:$missing"
	exit 1
fi
echo "ci-take-artifacts: $pkg takes${need:- nothing} from this run"
