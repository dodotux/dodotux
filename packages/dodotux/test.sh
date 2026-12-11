# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container):
#   - the fonts dodotux recommends draw the symbols that shell prompts and file listings use as
#     icons in monospace text, as a terminal shows it: for a symbol of each set Debian ships
#     (Powerline, Octicons, Devicons, Font Awesome, Material Design, Codicons), the first font
#     fontconfig sorts for monospace that has the symbol is one of those fonts, so no symbol is
#     drawn as a box.
# build.sh installs without recommends; this test installs the fonts dodotux recommends itself,
# with their own recommends, as apt does by default. The distribution logos of Nerd Fonts
# (U+F300 on) are in no font of Debian's: a prompt that uses them shows a box, and this test does
# not ask for them.
LC_ALL=C
export LC_ALL

die() { echo "could not check: $*" >&2; exit 2; }
for t in dpkg-query apt-get awk; do command -v "$t" >/dev/null || die "$t is missing"; done

tmp=$(mktemp -d "${TMPDIR:-/tmp}/dodotux-test.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

# The fonts among dodotux's recommends: the first name of every entry that starts with "fonts-".
recs=$(dpkg-query -W -f='${Recommends}' dodotux) || die "dpkg-query cannot read dodotux's recommends"
printf '%s\n' "$recs" | tr ',' '\n' > "$tmp/recs"
set --
while IFS= read -r entry; do
	name=$(printf '%s\n' "$entry" | awk '{ print $1 }')
	case $name in
	fonts-*) ;;
	*) continue ;;
	esac
	case $name in
	*[!a-z0-9.+-]*) die "dodotux recommends a font package whose name is not a package name: $name" ;;
	esac
	set -- "$@" "$name"
done < "$tmp/recs"
echo "fonts dodotux recommends: $*"

rc=0
apt-get install -y -qq fontconfig "$@" > "$tmp/apt.log" 2>&1 || rc=$?
if [ "$rc" -ne 0 ]; then
	tail -n 20 "$tmp/apt.log" >&2
	die "apt-get could not install fontconfig and the fonts dodotux recommends (exit $rc)"
fi

# The file of the first font fontconfig sorts for monospace that has the code point $1 (hex), as
# pango picks one for a terminal; empty when no font has it.
first_with() {
	fc-list -f '%{file}\n' ":charset=$1" > "$tmp/has" || die "fc-list cannot list the fonts with U+$1"
	fc-match -s -f '%{file}\n' monospace > "$tmp/sorted" || die "fc-match cannot sort the fonts for monospace"
	[ -s "$tmp/sorted" ] || die "fc-match sorts no font for monospace"
	awk 'NR == FNR { has[$0] = 1; next } ($0 in has) { print; exit }' "$tmp/has" "$tmp/sorted"
}

label="monospace text draws the symbols of every set from the fonts dodotux recommends"
bad=""
# One symbol of each set, as Nerd Fonts numbers them: Powerline branch, Octicons, Devicons,
# Font Awesome folder, Material Design file, Codicons.
for cp in e0a0 f418 e702 f07b f0214 ea60; do
	f=$(first_with "$cp") || exit $?
	case $f in
	/usr/share/fonts/truetype/nerd-fonts-symbols/* | \
	/usr/share/fonts/opentype/font-awesome/* | /usr/share/fonts/truetype/font-awesome/* | \
	/usr/share/fonts/truetype/materialdesignicons-webfont/* | \
	/usr/share/fonts/truetype/codicons/*)
		echo "U+$cp: $f" ;;
	*)
		echo "U+$cp: ${f:-no font has it}"
		bad="$bad U+$cp" ;;
	esac
done
if [ -n "$bad" ]; then
	echo "FAIL $label: drawn by no symbol font:$bad"
	exit 1
fi
echo "ok   $label"
