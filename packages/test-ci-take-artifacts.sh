#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests what CI's meta job relies on, on trees of its own:
#   - packages/ci-take-artifacts.sh: artifacts <package>-<arch> holding a stand-in .deb (xx and ww for
#     amd64, yy and vv for all, zz for arm64, m1 a metapackage) go into build/<package>/;
#   - packages/build.sh with DODOTUX_BUILD_IN_PLACE: two metapackages, m1 and m2, where m2 needs m1
#     and yy, and m1 needs xx; a package missing from build/ that the variable does not name is refused
#     before anything is built (the build itself is not reached: there is no docker or brand/ here).
#
# Usage: packages/test-ci-take-artifacts.sh   exit 0 when every case behaves, 1 otherwise
set -eu
export LC_ALL=C
# The scripts read these: the cases set them, never the caller's environment.
unset META GITHUB_ACTIONS DODOTUX_BUILD_IN_PLACE meta
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/test-ci-take.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }

# A fresh tree in $work/t: the two scripts, packages m1 and m2 with their test-with, and artifacts.
fresh() {
	rm -rf "$work/t" && mkdir -p "$work/t/packages/m1/debian" "$work/t/packages/m2/debian" "$work/t/art"
	cp "$root/packages/ci-take-artifacts.sh" "$root/packages/build.sh" "$root/packages/brand-list.sh" "$work/t/packages/"
	printf '# what m1 installs alongside\n\nxx\n' >"$work/t/packages/m1/test-with"
	printf 'm1\nyy\n' >"$work/t/packages/m2/test-with"
	for a in xx-amd64 ww-amd64 yy-all vv-all zz-arm64 m1-all; do
		mkdir -p "$work/t/art/$a" && : >"$work/t/art/$a/${a%-*}_1_test.deb"
	done
}
# <label> <want exit> <grep -F pattern of the output, or empty> <command...>, run in $work/t.
run() {
	label=$1 want=$2 pat=$3; shift 3
	(cd "$work/t" && "$@") >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = "$want" ] && { [ -z "$pat" ] || grep -qF -- "$pat" "$work/out"; }; then ok "$label"
	else bad "$label: exit $rc, want $want; $(tail -n 1 "$work/out")"; fi
}
# <label> <pattern>: the last run's output does not hold the pattern.
lacks() { if grep -qF -- "$2" "$work/out"; then bad "$1: '$2' in the output"; else ok "$1"; fi; }
has() { [ -e "$work/t/build/$1/$1_1_test.deb" ]; }
take() { META=${meta-m1 m2} sh packages/ci-take-artifacts.sh "$@"; }

echo "== taking the artifacts"
fresh
run "amd64 and all artifacts are taken" 0 "took" take art
if has xx && has ww && has yy && has vv; then ok "... each into build/<package>/"; else bad "... each into build/<package>/"; fi
if has zz; then bad "an arm64 artifact is left out: build/zz is there"; else ok "an arm64 artifact is left out"; fi
if has m1; then bad "a metapackage is never taken from an artifact: build/m1 is there"; else ok "a metapackage is never taken from an artifact"; fi
fresh
rm "$work/t/art/yy-all/yy_1_test.deb"
run "an artifact with no package (its job failed) is left out" 0 "took" take art
if has yy; then bad "... and nothing of it is in build/: build/yy is there"; else ok "... and nothing of it is in build/"; fi
fresh
rm -r "$work/t/art"/* && mkdir "$work/t/art/xx-amd64"
run "no package in any artifact: refused" 1 "every build job left none" take art
fresh
run "no artifacts at all: could not" 2 "no artifacts in" take nowhere
fresh
meta='' run "META empty: could not" 2 "META is empty" take art
fresh
run "a wrong call: could not" 2 "usage:" take
fresh
mkdir "$work/t/elsewhere"
run "run from another directory: build/ of its own repository all the same" 0 "took" sh -c 'cd elsewhere && META="m1 m2" sh ../packages/ci-take-artifacts.sh ../art'
if has xx && [ ! -e "$work/t/elsewhere/build" ]; then ok "... and none in the directory it was run from"
else bad "... and none in the directory it was run from"; fi
fresh
: >"$work/t/build"
run "a copy that cannot be made: could not" 2 "cannot make build/" take art
fresh
mkdir "$work/t/art/-all"
run "an artifact with no package name: refused" 1 "has no package name" take art
fresh
mkdir "$work/t/art/+xx-all"
run "an artifact whose name begins with neither a letter nor a digit: refused" 1 "begins with a letter or a digit" take art
fresh
mkdir "$work/t/art/x_y-all"
run "an artifact whose name holds a character a package name cannot: refused" 1 "holds only a-z" take art
fresh
mkdir "$work/t/art/+xx-all"
run "in GitHub Actions a refusal is an annotation" 1 "::error::ci-take-artifacts:" env GITHUB_ACTIONS=true META='m1 m2' sh packages/ci-take-artifacts.sh art

echo "== build.sh with DODOTUX_BUILD_IN_PLACE"
# Past the check, build.sh goes on to its theme check, which this tree cannot pass: the check
# passed when its refusal is not in the output.
fresh
printf 'm1\n*\n' >"$work/t/packages/m2/test-with"
run "a test-with word with a pattern character: could not, before any split" 2 "package names only, not '*'" sh packages/build.sh m2
fresh
printf 'm1\n-y\n' >"$work/t/packages/m2/test-with"
run "a test-with word that does not begin like a package name: could not" 2 "'-y' is not a package name" sh packages/build.sh m2
fresh
printf 'm1\nyy\nq\n' >"$work/t/packages/m2/test-with"
run "a test-with word of one character: could not" 2 "'q' is not a package name" sh packages/build.sh m2
fresh
# CDPATH names a directory with an empty art/ of its own, where a plain cd would go.
mkdir -p "$work/decoy/art"
run "artifacts named relatively, with CDPATH elsewhere: taken all the same" 0 "took" env CDPATH="$work/decoy" META='m1 m2' sh packages/ci-take-artifacts.sh art
fresh
run "a package missing and not to be built here: refused, named" 1 "m2 needs yy, not in build/" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2
fresh
printf 'm1\nyy\nqq\n' >"$work/t/packages/m2/test-with"
run "several missing: all named at once" 1 "m2 needs yy qq, not in build/" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2
fresh
mkdir -p "$work/t/build/yy" && : >"$work/t/build/yy/yy-dbgsym_1_test.deb"
run "only debug symbols of a package: missing, refused" 1 "m2 needs yy, not in build/" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2
fresh
mkdir -p "$work/t/build/yy" && : >"$work/t/build/yy/yy_1_test.deb"
run "a missing metapackage it may build in place: not refused" 2 "" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2
lacks "... nothing said of m1" "may not be built here"
fresh
# The nested call (m2 building m1 in place) is past the theme check this tree cannot pass: that the
# variable reaches it is checked by a real build of dodotux in CI's way, not here.
run "a metapackage's own list: a package missing, refused, named" 1 "m1 needs xx" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m1
fresh
run "without DODOTUX_BUILD_IN_PLACE a missing package is not refused" 2 "" sh packages/build.sh m2
lacks "... nothing said of yy" "may not be built here"
fresh
printf 'm1\nyy' >"$work/t/packages/m2/test-with"
run "a last line with no newline is read too" 1 "m2 needs yy" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2
fresh
chmod 000 "$work/t/packages/m2/test-with"
if [ -r "$work/t/packages/m2/test-with" ]; then
	ok "a test-with that cannot be read: could not (not testable as root: skipped)"
else
	run "a test-with that cannot be read: could not" 2 "could not read" env DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2
fi
chmod 644 "$work/t/packages/m2/test-with"
fresh
run "in GitHub Actions the refusal is an annotation" 1 "::error::build.sh: m2 needs yy" env GITHUB_ACTIONS=true DODOTUX_BUILD_IN_PLACE='m1 m2' sh packages/build.sh m2

echo "== build.sh --test-only"
# Past its own checks, build.sh goes on to the theme check, which this tree cannot pass: what is
# looked at is what build/ holds by then.
fresh
run "--test-only with no package of it in build/: refused" 1 "no package of m2 in build/m2 to test" sh packages/build.sh --test-only m2
fresh
mkdir -p "$work/t/build/m2/test" && : >"$work/t/build/m2/m2_1_test.deb" && : >"$work/t/build/m2/test/old.png"
run "--test-only goes on with the packages in build/" 2 "" sh packages/build.sh --test-only m2
lacks "... not refused" "no package of m2"
if [ -e "$work/t/build/m2/m2_1_test.deb" ]; then ok "... and keeps them"; else bad "... and keeps them: build/m2 was emptied"; fi
if [ -e "$work/t/build/m2/test/old.png" ]; then bad "... but not what an earlier test left"; else ok "... but not what an earlier test left"; fi
fresh
mkdir -p "$work/t/build/m2" && : >"$work/t/build/m2/m2_1_test.deb"
run "a build without --test-only" 2 "" sh packages/build.sh m2
if [ -e "$work/t/build/m2/m2_1_test.deb" ]; then bad "... empties build/<package> first"; else ok "... empties build/<package> first"; fi

# With a theme check that passes and a docker that only writes down what it is asked (and leaves
# nothing), build.sh runs as far as docker: --test-only must ask for no build, only the install test.
fakedocker() {
	mkdir -p "$work/t/brand/tools" "$work/fake"
	printf 'raise SystemExit(0)\n' >"$work/t/brand/tools/theme.py"
	# It also writes down the list of brand files build.sh hands the build container in /out.
	cat >"$work/fake/docker" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >>"$work/docker.log"
for a in "\$@"; do case \$a in *:/out) cat "\${a%:/out}/.brand" >>"$work/docker.log" 2>/dev/null || : ;; esac; done
EOF
	chmod +x "$work/fake/docker"
	: >"$work/docker.log"
}
fresh
fakedocker
mkdir -p "$work/t/build/m1" "$work/t/build/yy" "$work/t/build/m2"
: >"$work/t/build/m1/m1_1_test.deb" && : >"$work/t/build/yy/yy_1_test.deb" && : >"$work/t/build/m2/m2_1_test.deb"
run "--test-only, docker standing in: the install test runs" 0 "" env PATH="$work/fake:$PATH" sh packages/build.sh --test-only m2
if grep -q dpkg-buildpackage "$work/docker.log"; then bad "... and no build is asked for"; else ok "... and no build is asked for"; fi
if grep -q "installed, removed and purged" "$work/docker.log"; then ok "... only the install test"; else bad "... only the install test: $(head -c 300 "$work/docker.log")"; fi
fresh
fakedocker
mkdir -p "$work/t/build/m1" "$work/t/build/yy"
: >"$work/t/build/m1/m1_1_test.deb" && : >"$work/t/build/yy/yy_1_test.deb"
run "a build, docker standing in: stops where the build left nothing" 1 "" env PATH="$work/fake:$PATH" sh packages/build.sh m2
if grep -q dpkg-buildpackage "$work/docker.log"; then ok "... after asking for the build"; else bad "... after asking for the build"; fi
fresh
fakedocker
mkdir -p "$work/t/build/m1" "$work/t/build/yy" "$work/t/brand/svg"
: >"$work/t/build/m1/m1_1_test.deb" && : >"$work/t/build/yy/yy_1_test.deb" && : >"$work/t/brand/svg/x.svg"
printf '# brand\nsvg/x.svg\n' >"$work/t/packages/m2/brand.list"
run "a package with a brand.list: built as far as docker" 1 "" env PATH="$work/fake:$PATH" sh packages/build.sh m2
if grep -qx brand/svg/x.svg "$work/docker.log"; then ok "... the build container is handed what brand-list.sh lists"; else bad "... the build container is handed what brand-list.sh lists"; fi
if [ -e "$work/t/build/m2/.brand" ]; then bad "... and the list is not left in build/"; else ok "... and the list is not left in build/"; fi
fresh
fakedocker
mkdir -p "$work/t/build/m1" "$work/t/build/yy" "$work/t/brand/svg"
: >"$work/t/build/m1/m1_1_test.deb" && : >"$work/t/build/yy/yy_1_test.deb" && : >"$work/t/brand/svg/x.svg"
printf 'svg/x.svg \n' >"$work/t/packages/m2/brand.list"
run "a brand.list brand-list.sh refuses: no build" 1 "is not a plain path" env PATH="$work/fake:$PATH" sh packages/build.sh m2
if grep -q dpkg-buildpackage "$work/docker.log"; then bad "... docker is not asked"; else ok "... docker is not asked"; fi

echo "== $failures failed"
[ "$failures" = 0 ]
