#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# For .github/workflows/packages.yml: checks a package a job took from the base run's artifact
# (packages/ci-plan.sh) before the job uploads it as its own. The artifact is the directory
# packages/build.sh left: one .changes of that package, built for the job's architecture, and every
# file the .changes names, with its sha256, and no .deb or .dsc it does not name (apt/release.sh
# takes every .deb of an artifact, and the install test installs them). Anything else is refused, and
# the job builds the package instead. What build.sh leaves beside them (lintian.txt, test/) goes on
# with the bytes it was made for.
#
# Usage: packages/ci-check-taken.sh <package> <all|amd64|arm64> <dir>
# Exit:  0 the package is whole; 1 refused: not what packages/build.sh leaves for that package and
#        architecture; 2 could not: a bad call, no directory, sha256sum missing, a file not read.
set -eu
export LC_ALL=C
say() {
	[ "${GITHUB_ACTIONS:-}" != true ] || echo "::error::ci-check-taken: $*"
	echo "ci-check-taken: $*" >&2
}
die() { say "$*"; exit 2; }
refuse() { say "$*"; exit 1; }
[ "$#" = 3 ] || die "usage: packages/ci-check-taken.sh <package> <all|amd64|arm64> <dir>"
pkg=$1 arch=$2 dir=$3
case $pkg in '' | [!a-z0-9]* | *[!a-z0-9+.-]*) die "'$pkg' is not a package name" ;; esac
case $arch in all | amd64 | arm64) ;; *) die "usage: packages/ci-check-taken.sh <package> <all|amd64|arm64> <dir>" ;; esac
[ -d "$dir" ] || die "no $dir: nothing was taken"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is missing: install coreutils"

set -- "$dir"/*.changes
[ -e "$1" ] || refuse "no .changes in $dir: not what packages/build.sh leaves"
[ "$#" = 1 ] || refuse "$# .changes in $dir: packages/build.sh leaves one"
ch=$1 name=$(basename "$1")
src=$(awk '/^Source:/ { print $2; exit }' "$ch") || die "cannot read $ch"
[ "$src" = "$pkg" ] || refuse "$name is a .changes of $src, not of $pkg"
archs=$(awk '/^Architecture:/ { sub(/^Architecture: */, ""); print; exit }' "$ch") || die "cannot read $ch"
case " $archs " in *" $arch "*) ;; *) refuse "$name is built for $archs, not for $arch" ;; esac
# "<sha256> <file>" for each file of the Checksums-Sha256 field.
files=$(awk '/^Checksums-Sha256:/ { on = 1; next } on && /^ / { print $1, $3; next } on { exit }' "$ch") ||
	die "cannot read $ch"
n=0 debs=0 names=
while IFS=' ' read -r sum f; do
	[ -n "$sum$f" ] || continue
	case $f in '' | .* | *[!A-Za-z0-9+._~-]*) refuse "$name names '$f': not a file name of a package" ;; esac
	case $sum in *[!0-9a-f]*) refuse "$name gives '$sum' for $f: not a sha256" ;; esac
	[ "${#sum}" = 64 ] || refuse "$name gives '$sum' for $f: not a sha256"
	[ -f "$dir/$f" ] || refuse "$f, named in $name, is not in $dir"
	got=$(sha256sum <"$dir/$f") || die "cannot read $dir/$f"
	got=${got%% *}
	[ "$got" = "$sum" ] || refuse "$f: sha256 $got, $name says $sum"
	n=$((n + 1)) names="$names $f"
	case $f in *.deb) debs=$((debs + 1)) ;; esac
done <<EOF
$files
EOF
[ "$n" -gt 0 ] || refuse "no files in $name"
[ "$debs" -gt 0 ] || refuse "no .deb in $name"
for x in "$dir"/*.deb "$dir"/*.dsc; do
	[ -e "$x" ] || continue
	b=$(basename "$x")
	case "$names " in *" $b "*) ;; *) refuse "$b is in $dir, and $name does not name it" ;; esac
done
echo "ci-check-taken: took $pkg ($arch): the $n files $name names"
