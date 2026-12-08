#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests packages/ci-take-artifacts.sh on a tree of its own: two metapackages, m1 and m2, where m2
# needs m1 (built in place) and y, and only m1 needs w and x; z is built for arm64 only, v is not
# needed. Artifacts are directories <package>-<arch> holding a stand-in .deb.
#
# Usage: packages/test-ci-take-artifacts.sh   exit 0 when every case behaves, 1 otherwise
set -eu
export LC_ALL=C
# The script reads META and GITHUB_ACTIONS: the cases set them, never the caller's environment.
unset META GITHUB_ACTIONS
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/test-ci-take.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }

# A fresh tree in $work/t: the script, the test-with lists, and the artifacts in $work/t/art.
fresh() {
	rm -rf "$work/t" && mkdir -p "$work/t/packages/m1" "$work/t/packages/m2" "$work/t/art"
	cp "$root/packages/ci-take-artifacts.sh" "$work/t/packages/"
	# x on a last line with no newline, after a trailing space and an empty line.
	printf '# what m1 installs alongside\n\nw \nx' >"$work/t/packages/m1/test-with"
	printf 'm1\ny\n' >"$work/t/packages/m2/test-with"
	for a in x-amd64 y-all z-arm64 w-amd64 v-amd64 m1-all; do
		mkdir -p "$work/t/art/$a" && : >"$work/t/art/$a/${a%-*}_1_test.deb"
	done
}
# <label> <want exit> <grep -F pattern of stderr and stdout, or empty> <args...>; META is $meta, if set.
run() {
	label=$1 want=$2 pat=$3; shift 3
	(cd "$work/t" && META=${meta-m1 m2} sh packages/ci-take-artifacts.sh "$@") >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = "$want" ] && { [ -z "$pat" ] || grep -qF -- "$pat" "$work/out"; }; then ok "$label"
	else bad "$label: exit $rc, want $want; $(tail -n 1 "$work/out")"; fi
}
has() { [ -e "$work/t/build/$1/$1_1_test.deb" ]; }

fresh
run "a metapackage takes what its test-with names" 0 "m1 takes w x" m1 art
if has x; then ok "... into build/<package>/"; else bad "... into build/<package>/: no build/x"; fi
fresh
run "a metapackage built in place brings what it needs" 0 "m2 takes y w x" m2 art
if has x && has y; then ok "... both are in build/"; else bad "... both are in build/: x $(has x && echo yes || echo no), y $(has y && echo yes || echo no)"; fi
if has z; then bad "an arm64 artifact is left out: build/z is there"; else ok "an arm64 artifact is left out"; fi
if has m1; then bad "a metapackage is never taken from an artifact: build/m1 is there"; else ok "a metapackage is never taken from an artifact"; fi
if has v; then ok "an artifact nobody needs is taken all the same"; else bad "an artifact nobody needs is taken all the same: no build/v"; fi

fresh
rm -r "$work/t/art/x-amd64"
run "a need of a metapackage built in place, missing: refused, named" 1 "not in this run's artifacts: x" m2 art
fresh
rm "$work/t/art/y-all/y_1_test.deb"
run "an artifact with no package (its job failed): refused, named" 1 "not in this run's artifacts: y" m2 art
fresh
run "no artifacts at all: refused" 2 "no artifacts in" m2 nowhere
fresh
rm -r "$work/t/art"/* && mkdir "$work/t/art/x-amd64"
run "artifacts with no packages in them: refused" 2 "no packages in the artifacts" m2 art
fresh
run "a package not in META: refused" 2 "x is not in META" x art
fresh
meta='' run "META empty: refused" 2 "META is empty" m1 art
fresh
: >"$work/t/build" 2>/dev/null || true
run "a copy that cannot be made: refused" 2 "cannot make build/" m1 art
fresh
run "a wrong call: refused" 2 "usage:" m1
fresh
meta='m1 m2 m3' run "a metapackage with no test-with: refused" 2 "no packages/m3/test-with" m3 art
fresh
printf 'm1\ny\nx\n' >"$work/t/packages/m2/test-with"
run "a package named twice is needed once" 0 "m2 takes y x w from" m2 art
fresh
printf '# nothing yet\n' >"$work/t/packages/m1/test-with"
run "a test-with with no package: takes nothing" 0 "m1 takes nothing from" m1 art
fresh
mkdir "$work/t/art/Bad_name-all" && : >"$work/t/art/Bad_name-all/b_1_test.deb"
run "an artifact not named like a package: refused" 2 "is not named <package>-<arch>" m1 art
fresh
rm -r "$work/t/art/x-amd64"
(cd "$work/t" && GITHUB_ACTIONS=true META='m1 m2' sh packages/ci-take-artifacts.sh m1 art) >"$work/out" 2>/dev/null || true
if grep -q '^::error::ci-take-artifacts: not in this run' "$work/out"; then ok "in GitHub Actions a refusal is an annotation too"
else bad "in GitHub Actions a refusal is an annotation too: $(tail -n 1 "$work/out")"; fi

echo "== $failures failed"
[ "$failures" = 0 ]
