#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# assemble.sh <out>: put the Chamarel icon theme together in <out> (meson install gives it
# <destdir>/usr/share/icons/Chamarel), from the source tree it lives in:
#   kora/   the Kora release (component tarball): the base, its "kora" variant whole; KORA in the
#           environment (meson option kora) names another directory;
#   tela/   the Tela release (component tarball): only its folders and file types, recoloured; TELA
#           in the environment (meson option tela) names another directory;
#   icons/  our own icons, generated from icons-src/ by brand/tools/theme.py, drawn last;
#   colours the palette roles "folder" and "folder-paper" the Tela folders are recoloured to
#           (also generated);
#   index.theme, links our directory list and the links our icons need.
# Nothing is fetched here: packages/build.sh fetched and checked both releases.
set -eu
LC_ALL=C
export LC_ALL
die() { echo "assemble.sh: $*" >&2; exit 1; }

out=${1:?usage: assemble.sh <out>}
# The target without slashes at its end; its last part names the directory to make.
while :; do case $out in ?*/) out=${out%/} ;; *) break ;; esac; done
case ${out##*/} in '' | . | ..) die "<out> must name a new directory, not '$1'" ;; esac
src=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# A relative KORA or TELA is taken from where it is run.
# CDPATH would send a relative cd elsewhere, and make it print where it went.
kora=$(CDPATH='' cd -- "${KORA:-$src/kora}" 2>/dev/null && pwd)/kora || die "no Kora release in ${KORA:-$src/kora}"
tela=$(CDPATH='' cd -- "${TELA:-$src/tela}" 2>/dev/null && pwd) || die "no Tela release in ${TELA:-$src/tela}"
[ -d "$kora/places/scalable" ] || die "no Kora release in ${KORA:-$src/kora}"
[ -d "$tela/src/scalable/places" ] && [ -d "$tela/links/scalable/places" ] || die "no Tela release in ${TELA:-$src/tela}"

# The folder colours, from brand/palette.json through theme.py: lines folder=#RRGGBB (the folder)
# and paper=#RRGGBB (its sheet and symbol).
hex() {
	case $2 in
	'#'[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]) ;;
	*) die "colours: $1 is not #RRGGBB: '$2'" ;;
	esac
}
folder=$(sed -n 's/^folder=//p' "$src/colours") || die "colours: cannot read $src/colours"
paper=$(sed -n 's/^paper=//p' "$src/colours") || die "colours: cannot read $src/colours"
hex folder "$folder"
hex paper "$paper"

[ ! -e "$out" ] || die "$out exists: assemble into a fresh directory"
# Put together in a directory of its own beside <out> (mktemp: a new name, never another's) and moved
# into place whole once done: a run that fails leaves no half theme there for programs to find, and
# does not make the next run refused. mktemp makes it 0700; an icon theme is for every user.
parent=$(dirname -- "$out")
mkdir -p -- "$parent" || die "cannot make $parent"
work=$(mktemp -d "$parent/.${out##*/}.XXXXXX") || die "cannot make a directory beside $out"
final=$out out=$work
trap 'rm -rf "$out"' EXIT
trap 'exit 130' INT TERM HUP
chmod 0755 "$out" || die "cannot set the mode of $out"

# Kora whole, its symlinks kept; its cache and cache script are not ours to ship, its index.theme
# is replaced by ours.
cp -a "$kora/." "$out/"
rm -f "$out/icon-theme.cache" "$out/create-new-icon-theme.cache.sh" "$out/index.theme"

# put <file> <dir>: copy a file in, replacing whatever has its name. cp onto a symlink would write
# through it into the icon it points at, so the name is removed first.
put() {
	rm -f "$2/${1##*/}"
	cp "$1" "$2/"
}

# take_links <tela links dir> <theme dir>: Tela's other names for the icons we took (folder,
# user-home, desktop -> user-desktop -> default-user-desktop...). Links chain, so they are made
# first in a scratch directory next to stand-ins of what we took, and only the ones that end at
# one of those come over: a Tela name never replaces a Kora icon with a dangling link.
take_links() {
	rm -rf "$scratch" && mkdir "$scratch"
	while IFS= read -r n; do : > "$scratch/$n"; done < "$taken"
	for l in "$1"/*.svg; do
		[ -L "$l" ] || continue
		n=${l##*/}
		case $n in *trash* | *network* | *start-here* | *user-identity*) continue ;; esac
		[ -e "$scratch/$n" ] || [ -L "$scratch/$n" ] || ln -s "$(readlink -- "$l")" "$scratch/$n"
	done
	for l in "$scratch"/*.svg; do
		[ -L "$l" ] && [ -e "$l" ] || continue
		rm -f "$2/${l##*/}"
		ln -s "$(readlink -- "$l")" "$2/${l##*/}"
	done
}

# Tela's folders: the default-* folders (its colour scheme) and the themed folder-* ones, never its
# trash, other network icons, start-here or user-identity (Kora's stay) and never its 16-pixel
# folders, whose half-transparent grey layer turns muddy on the desktop.
places=$out/places/scalable
taken=$(mktemp "${TMPDIR:-/tmp}/chamarel-taken.XXXXXX")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/chamarel-links.XXXXXX")
list=$(mktemp "${TMPDIR:-/tmp}/chamarel-list.XXXXXX")
trap 'rm -rf "$taken" "$scratch" "$list" "$out"' EXIT
for f in "$tela"/src/scalable/places/default-*.svg "$tela"/src/scalable/places/folder-*.svg; do
	n=${f##*/}
	case $n in
	default-network.svg) ;; # the network folder (links: network-workgroup)
	*trash* | *network* | *start-here* | *user-identity* | default-bookmark-missing.svg | default-cut.svg) continue ;;
	esac
	put "$f" "$places"
	# The colours, as Tela's install.sh recolours a variant: its blue and the highlight class to the
	# folder; its white (the sheet, and the symbol's class colour) and a symbol drawn in currentColor
	# on the class line to the paper, the one warm white of the system.
	sed -i -e "s/#5294e2/$folder/g" -e "s/#ffffff/$paper/gI" \
		-e "/ColorScheme-Highlight/s/currentColor/$folder/" \
		-e "/ColorScheme-Background/s/currentColor/$paper/" "$places/$n"
	echo "$n" >> "$taken"
done
take_links "$tela/links/scalable/places" "$places"

# Tela's file types, all of them, as they are (each type has its own colour), with their links.
mime=$out/mimetypes/scalable
: > "$taken"
for f in "$tela"/src/scalable/mimetypes/*.svg; do
	put "$f" "$mime"
	echo "${f##*/}" >> "$taken"
done
take_links "$tela/links/scalable/mimetypes" "$mime"

# Our icons over everything: icons/<context>/<directory>/<name>.svg.
[ -d "$src/icons" ] || die "no icons/ in $src"
(cd "$src/icons" && find . -name '*.svg' -type f) > "$list" || die "could not list $src/icons"
while IFS= read -r f; do
	d=$out/${f%/*}
	mkdir -p "$d"
	put "$src/icons/$f" "$d"
done < "$list"
# Links of ours, "<directory>/<name> <target>" a line: other names for our icons (Thunar's names
# lead to our file manager, the small drives cover their variants).
[ -r "$src/links" ] || die "no links file in $src"
grep -v -e '^#' -e '^$' "$src/links" > "$list" || die "links: no link listed"
while read -r name target; do
	[ -e "$out/${name%/*}/$target" ] || die "links: $name points at a missing $target"
	rm -f "$out/$name"
	ln -s "$target" "$out/$name"
done < "$list"

# The small drives must win from 16 to 24 pixels. GTK 3 takes a Fixed directory of the exact size
# over any scalable one, and of the scalable ones the last listed: so devices/16 is listed last in
# index.theme, and Kora's other copies of those names (panel/16, panel/24, places/symbolic...) become
# links: in the directories of a fixed size to our small drive, elsewhere to Kora's large one, so
# that 32 pixels and up still get it. Links, not removals: other Kora names lead through them. Only
# device, panel and place directories: an application named like a drive (Kora's media-cdrom for
# Brasero, which Xfburn follows) keeps its own icon.
(cd "$out/devices/16" && find . -maxdepth 1 -name '*.svg') > "$list" || die "could not list $out/devices/16"
sed 's#^\./##' "$list" > "$taken"
for d in "$out"/*/*; do
	[ -d "$d" ] && [ ! -L "$d" ] || continue
	rel=${d#"$out"/}
	case $rel in devices/16 | devices/scalable) continue ;; devices/* | panel/* | places/*) ;; *) continue ;; esac
	while IFS= read -r n; do
		[ -e "$d/$n" ] || [ -L "$d/$n" ] || continue
		target=../../devices/16/$n
		case $rel in
		*/16 | */22 | */24) ;;
		*) [ ! -e "$out/devices/scalable/$n" ] || target=../../devices/scalable/$n ;;
		esac
		rm -f "$d/$n"
		ln -s "$target" "$d/$n"
	done < "$taken"
done

# Our directory list, and the Scale=2 twin of every directory as a link to it.
cp "$src/index.theme" "$out/index.theme"
sed -n 's/^Directories=//p' "$out/index.theme" | tr ',' '\n' > "$list"
[ -s "$list" ] || die "index.theme lists no directories"
while IFS= read -r d; do
	case $d in
	*@2)
		base=${d%@2}
		[ -d "$out/$base" ] || die "index.theme: $base is not a directory"
		[ -e "$out/$d" ] || ln -s "${base##*/}" "$out/$d"
		;;
	*) mkdir -p "$out/$d" ;;
	esac
done < "$list"
# Kora ships its icons executable; they are data.
find "$out" -type f -exec chmod 0644 {} +
# Made meanwhile by another run: never moved into it, which would put this one inside.
[ ! -e "$final" ] || die "$final exists now: another install ran meanwhile"
mv "$out" "$final" || die "could not move the theme into $final"
echo "assemble.sh: Chamarel in $final, folders in $folder"
