#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# For the meta job of .github/workflows/packages.yml: puts the packages of this CI run (built in their
# own jobs, or taken by them from an earlier run) into build/<package>/, where packages/build.sh looks
# for a package it installs alongside, so a metapackage's install test takes those bytes instead of
# building them again.
# A package is taken even when its own job failed its checks: that run is red, and is never released.
# Each artifact is a directory <package>-<arch> under <artifacts>; only amd64 and all ones are taken
# (the metapackages test on amd64), and never a metapackage: they run side by side, so one may or may
# not be uploaded yet, and packages/build.sh builds it in place. Whether every package needed came is
# for packages/build.sh to say, run with DODOTUX_BUILD_IN_PLACE: it alone reads the test-with lists.
#
# Usage: packages/ci-take-artifacts.sh <artifacts>
#        META (environment): the metapackages, separated by spaces. Works in the repository the
#        script lies in, wherever it is run from.
# Exit:  0 the packages are in build/; 1 refused: an artifact not named like a package, or no
#        package in any artifact; 2 could not: a bad call, no artifacts, a copy that failed.
set -eu
export LC_ALL=C
# In GitHub Actions a refusal is an annotation of the run, not only a line of the step's log.
say() {
	[ "${GITHUB_ACTIONS:-}" != true ] || echo "::error::ci-take-artifacts: $*"
	echo "ci-take-artifacts: $*" >&2
}
die() { say "$*"; exit 2; }
refuse() { say "$*"; exit 1; }
[ "$#" = 1 ] || die "usage: packages/ci-take-artifacts.sh <artifacts>"
meta=${META:-}
[ -n "$meta" ] || die "META is empty: it names the metapackages"
[ -d "$1" ] || die "no artifacts in $1: the download step put none there"
# CDPATH would send a relative cd elsewhere, and make it print where it went.
built=$(CDPATH='' cd -- "$1" && pwd) || die "cannot read $1"
# build/ of this repository, the one its packages/build.sh reads.
CDPATH='' cd -- "$(dirname "$0")/.." || die "cannot go to the repository of $0"

took=
for d in "$built"/*/; do
	[ -d "$d" ] || continue
	a=$(basename "$d")
	case $a in *-all | *-amd64) ;; *) continue ;; esac
	p=${a%-*}
	# A name that comes from outside the script: a Debian package name, or nothing is copied.
	case $p in
	'') refuse "artifact $a has no package name: names are <package>-<arch>" ;;
	[!a-z0-9]*) refuse "artifact $a: a package name begins with a letter or a digit" ;;
	*[!a-z0-9+.-]*) refuse "artifact $a: a package name holds only a-z, 0-9, +, . and -" ;;
	esac
	case " $meta " in *" $p "*) continue ;; esac
	# A job that failed before it built leaves an artifact with no package: build.sh names it.
	set -- "$d"*.deb
	[ -e "$1" ] || continue
	mkdir -p "build/$p" || die "cannot make build/$p"
	cp "$@" "build/$p/" || die "cannot copy the packages of $a"
	took="$took $p"
done
[ -n "$took" ] || refuse "no packages in the artifacts in $built: every build job left none; look at those jobs"
echo "ci-take-artifacts: took$took"
