#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Checks that this repository takes one release of Chamarel (github.com/dodotux/chamarel), whole:
#   - packages/chamarel-theme/upstream names it (url .../v<V>/chamarel-<V>.tar.gz and sha256),
#     packages/chamarel-terminal-theme/upstream names the same url and sum, and the "chamarel" line of
#     packages/chamarel-icon-theme/components the same url, sum and version;
#   - the latest debian/changelog entry of the three packages is version <V>-1;
#   - brand/chamarel/ holds exactly palette.json and tools/theme.py, and they are, byte for byte, the
#     files of that release: it is downloaded, its sha256 checked, and the two files read from it.
# brand/chamarel/ is never edited by hand: tools/chamarel-bump.sh brings a release. Run by the
# pre-commit hook when the copy or the pin changes, and by CI (lint.yml) on every push.
#
# Usage: tools/check-chamarel.sh   (the repository is the one the script lies in)
# Exit:  0 one release, whole; 1 refused (said why); 2 could not check (a tool missing, no download)
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
for t in curl sha256sum tar cmp; do
	command -v "$t" >/dev/null || { echo "check-chamarel: $t is missing: checked nothing" >&2; exit 2; }
done
bad=0
no() { echo "check-chamarel: $*" >&2; bad=1; }

up="$root/packages/chamarel-theme/upstream"
tup="$root/packages/chamarel-terminal-theme/upstream"
comp="$root/packages/chamarel-icon-theme/components"
for f in "$up" "$tup" "$comp"; do
	[ -f "$f" ] || { echo "check-chamarel: ${f#"$root/"} is missing: checked nothing" >&2; exit 1; }
done
rc=0; url=$(sed -n 's/^url //p' "$up") || rc=$?
[ "$rc" = 0 ] || { echo "check-chamarel: could not read ${up#"$root/"}" >&2; exit 2; }
rc=0; sum=$(sed -n 's/^sha256 //p' "$up") || rc=$?
[ "$rc" = 0 ] || { echo "check-chamarel: could not read ${up#"$root/"}" >&2; exit 2; }
# The version from the file name of the url; the url must be a release file of Chamarel.
ver=${url##*/chamarel-} ver=${ver%.tar.gz}
case $url in
https://github.com/dodotux/chamarel/releases/download/v"$ver"/chamarel-"$ver".tar.gz) ;;
*) echo "check-chamarel: ${up#"$root/"}: url is not a release file of Chamarel (…/releases/download/v<V>/chamarel-<V>.tar.gz): '$url'" >&2; exit 1 ;;
esac
case $ver in '' | *[!0-9a-z.~+]*) echo "check-chamarel: ${up#"$root/"}: no version in '$url'" >&2; exit 1 ;; esac
case $sum in *[!0-9a-f]* | '') echo "check-chamarel: ${up#"$root/"}: sha256 is not 64 hex digits" >&2; exit 1 ;; esac
[ ${#sum} = 64 ] || { echo "check-chamarel: ${up#"$root/"}: sha256 is not 64 hex digits" >&2; exit 1; }

# The terminal themes are built from the same file: its url and sha256 lines are the theme's.
rc=0; turl=$(sed -n 's/^url //p' "$tup") || rc=$?
[ "$rc" = 0 ] || { echo "check-chamarel: could not read ${tup#"$root/"}" >&2; exit 2; }
rc=0; tsum=$(sed -n 's/^sha256 //p' "$tup") || rc=$?
[ "$rc" = 0 ] || { echo "check-chamarel: could not read ${tup#"$root/"}" >&2; exit 2; }
[ "$turl" = "$url" ] && [ "$tsum" = "$sum" ] ||
	no "${tup#"$root/"}: url and sha256 are not those of ${up#"$root/"} (one release for every chamarel package): '$turl' '$tsum'"

n=0 line=
while IFS= read -r l; do
	case $l in "chamarel "*) n=$((n + 1)) line=$l ;; esac
done <"$comp"
if [ "$n" != 1 ]; then
	no "${comp#"$root/"}: needs exactly one 'chamarel' line, has $n"
elif [ "$line" != "chamarel $ver $url $sum" ]; then
	no "${comp#"$root/"}: the chamarel line is not 'chamarel $ver' with the url and sha256 of ${up#"$root/"}: '$line'"
fi
for p in chamarel-theme chamarel-terminal-theme chamarel-icon-theme; do
	log="$root/packages/$p/debian/changelog"
	rc=0; v=$(sed -n '1s/^[^ ]* (\([^)]*\)).*/\1/p' "$log") || rc=$?
	[ "$rc" = 0 ] || { echo "check-chamarel: could not read packages/$p/debian/changelog" >&2; exit 2; }
	[ "$v" = "$ver-1" ] || no "packages/$p/debian/changelog: the latest entry is '$v', not $ver-1 of the release taken"
done

# The copy: exactly two files, nothing beside them.
copy="$root/brand/chamarel"
if [ ! -d "$copy" ]; then
	no "brand/chamarel/ is missing"
else
	rc=0; held=$(cd "$copy" && find . ! -type d | sort) || rc=$?
	[ "$rc" = 0 ] || { echo "check-chamarel: could not list brand/chamarel/" >&2; exit 2; }
	want=$(printf '%s\n' ./palette.json ./tools/theme.py)
	[ "$held" = "$want" ] || no "brand/chamarel/ must hold palette.json and tools/theme.py alone, holds: $(printf '%s' "$held" | tr '\n' ' ')"
fi
[ "$bad" = 0 ] || exit 1

work=$(mktemp -d "${TMPDIR:-/tmp}/check-chamarel.XXXXXX") || { echo "check-chamarel: cannot make a temporary directory" >&2; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
rc=0
curl -fsSL --proto '=https' --connect-timeout 60 --speed-limit 1024 --speed-time 60 --max-time 600 \
	-o "$work/release.tar.gz" "$url" || rc=$?
[ "$rc" = 0 ] || { echo "check-chamarel: could not download $url (curl $rc): the copy was NOT checked against the release" >&2; exit 2; }
echo "$sum  $work/release.tar.gz" | sha256sum -c --quiet - >/dev/null 2>&1 ||
	{ echo "check-chamarel: $url: sha256 differs from ${up#"$root/"}" >&2; exit 1; }
for f in palette.json tools/theme.py; do
	rc=0; tar -xzf "$work/release.tar.gz" -O "chamarel-$ver/$f" >"$work/theirs" 2>"$work/err" || rc=$?
	if [ "$rc" != 0 ]; then
		no "the release $ver holds no chamarel-$ver/$f: $(head -n 1 "$work/err")"
	elif ! cmp -s "$work/theirs" "$copy/$f"; then
		no "brand/chamarel/$f is not the file of release $ver: bring the release with tools/chamarel-bump.sh, never edit the copy"
	fi
done
[ "$bad" = 0 ] || exit 1
echo "check-chamarel: brand/chamarel/ and the packages take Chamarel $ver, whole"
