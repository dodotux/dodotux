#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Usage: debian/zig-cache-dirs.sh <cache>/p
# Zig 0.17 keeps what it fetched as p/<hash>.tar.gz, while "zig build --system" looks for p/<hash>/
# directories. Each tarball holds <hash>/ and, in it, the package's own top directory: unpacked, that
# top directory becomes p/<hash>/ (the hash covers what is inside it). The hash is what Zig computed
# from the contents when it fetched them, and the build asks for each package by the hash
# build.zig.zon gives it: a download that changed has another name and is never found.
set -eu
p=$1
[ -d "$p" ] || { echo "zig-cache-dirs: no $p: nothing was fetched" >&2; exit 2; }
# <dir>: its one entry, on stdout; fails when it holds other than one.
one() {
	n=0
	for e in "$1"/* "$1"/.[!.]* "$1"/..?*; do
		[ -e "$e" ] || [ -L "$e" ] || continue
		n=$((n + 1)); only=$e
	done
	[ "$n" = 1 ] && printf '%s\n' "$only"
}
n=0
for f in "$p"/*.tar.gz; do
	[ -e "$f" ] || continue
	h=${f%.tar.gz}
	name=${h##*/}
	[ ! -e "$h" ] || { echo "zig-cache-dirs: both $f and $h exist" >&2; exit 2; }
	t=$h.tmp
	mkdir "$t"
	tar -xzf "$f" -C "$t"
	top=$(one "$t") && [ "$top" = "$t/$name" ] ||
		{ echo "zig-cache-dirs: $f does not hold $name/ alone" >&2; exit 2; }
	inner=$(one "$top") || inner=
	if [ -n "$inner" ] && [ -d "$inner" ] && [ ! -L "$inner" ]; then mv "$inner" "$h"
	else mv "$top" "$h"
	fi
	rm -rf "$t" "$f"
	n=$((n + 1))
done
echo "zig-cache-dirs: $n packages unpacked"
