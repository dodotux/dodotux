#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Usage: debian/third-party.sh <cache>/p <build.zig.zon.json> <notices dir> <destination>
# The notices of every dependency the build fetched (debian/zig-cache-dirs.sh unpacked them in
# <cache>/p/<hash>/), to ship with the package: the MIT, BSD, Apache-2.0 and OFL-1.1 code and fonts
# built or embedded into Ghostty ask for their notices to go with every copy. Each dependency gets
# <destination>/<name>/ (its name from Ghostty's build.zig.zon.json, "-2" for a name met again) with
# the licence files at its top or in its LICENSES/; a dependency that has none takes the notice of
# <notices dir>/<name>, written from its upstream repository. <destination>/README lists each one with
# its URL. A dependency with neither, or one build.zig.zon.json does not name, stops the build: a new
# release that brings one must not ship it without a notice. Not every dependency is linked (some are
# build tools, some serve other platforms): all are listed, which is never less than needed.
set -eu
export LC_ALL=C
[ "$#" = 4 ] || { echo "usage: third-party.sh <cache>/p <build.zig.zon.json> <notices dir> <destination>" >&2; exit 2; }
p=$1 zon=$2 notes=$3 dest=$4
command -v jq >/dev/null || { echo "third-party: jq is missing: cannot read $zon" >&2; exit 2; }
[ -d "$p" ] || { echo "third-party: no $p: nothing was fetched" >&2; exit 2; }
[ -f "$zon" ] || { echo "third-party: no $zon" >&2; exit 2; }
jq -e 'type == "object"' "$zon" >/dev/null 2>&1 || { echo "third-party: cannot read $zon as a JSON object: notices not collected" >&2; exit 2; }
mkdir -p "$dest"
index=$dest/README
printf '%s\n%s\n\n' "Notices of the dependencies Ghostty's build fetched (build.zig.zon), one directory each." \
	"<directory> <source>" >"$index"
n=0
for d in "$p"/*; do
	[ -d "$d" ] || continue
	h=${d##*/}
	name=$(jq -er --arg h "$h" '.[$h].name | strings' "$zon") ||
		{ echo "third-party: $h is in the cache but not in $zon" >&2; exit 1; }
	url=$(jq -er --arg h "$h" '.[$h].url | strings' "$zon") ||
		{ echo "third-party: $zon gives $name no url" >&2; exit 1; }
	case $name in '' | *[!A-Za-z0-9_-]*) echo "third-party: $h: name '$name' is not [A-Za-z0-9_-]+" >&2; exit 1 ;; esac
	out=$name k=1
	while [ -e "$dest/$out" ]; do k=$((k + 1)); out=$name-$k; done
	mkdir "$dest/$out"
	for f in "$d"/* "$d"/LICENSES/*; do
		[ -f "$f" ] && [ ! -L "$f" ] || continue
		case ${f##*/} in
		[Ll][Ii][Cc][Ee][Nn][CcSs][Ee]* | [Cc][Oo][Pp][Yy][Ii][Nn][Gg]* | [Cc][Oo][Pp][Yy][Rr][Ii][Gg][Hh][Tt]* | \
			[Oo][Ff][Ll]* | [Nn][Oo][Tt][Ii][Cc][Ee]*) ;;
		*) [ "${f%/*}" = "$d/LICENSES" ] || continue ;;
		esac
		cp "$f" "$dest/$out/${f##*/}"
	done
	if [ -z "$(ls -A "$dest/$out")" ]; then
		[ -f "$notes/$name" ] ||
			{ echo "third-party: $name ($url) has no licence file and $notes/$name gives none: write its notice there" >&2; exit 1; }
		cp "$notes/$name" "$dest/$out/NOTICE"
	fi
	printf '%s %s\n' "$out" "$url" >>"$index"
	n=$((n + 1))
done
[ "$n" -gt 0 ] || { echo "third-party: $p holds no dependency" >&2; exit 2; }
echo "third-party: notices of $n dependencies"
