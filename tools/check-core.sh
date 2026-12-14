#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Checks the copy of the check core in this tree (docs/checks.md, "How the core reaches another
# repository"). The core is the list in tools/core-files.
#   - In the source of the core (checks.conf: core-source yes): every file of the list is there, and
#     there is no .core/source.
#   - In any other repository: .core/source pins the copy, "source <commit>" and then "<sha256>  <path>"
#     for every file of the list, no more and no fewer, and every file has those bytes.
# The pre-commit hook runs it on its snapshot of the index, so an edited copy of a core file cannot be
# committed; a change to the core is made in the source and brought by tools/sync-core.sh.
#
# Usage: tools/check-core.sh                 this tree
#        tools/check-core.sh --against DIR   also: DIR, the source at the pinned commit (CI fetches it),
#                                            holds the same list and the same bytes of every file
# Exit: 0 the copy is the core, 1 it is not (said where), 2 could not check.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
die() { echo "check-core: $*: checked nothing" >&2; exit 2; }
found=0
bad() { echo "check-core: $*" >&2; found=1; }
case ${1:-} in
'') against= ;;
--against) against=${2:?usage: tools/check-core.sh [--against DIR]}; [ -d "$against" ] || die "no directory $against" ;;
*) die "usage: tools/check-core.sh [--against DIR]" ;;
esac
if command -v sha256sum >/dev/null; then sum() { sha256sum <"$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null; then sum() { shasum -a 256 <"$1" | cut -d' ' -f1; }
else die "neither sha256sum nor shasum is installed"; fi
work=$(mktemp -d "${TMPDIR:-/tmp}/check-core.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT

[ -f tools/core-files ] || die "no tools/core-files: this tree holds no check core"
# The list without comments and blank lines; a path is plain, from the top, without spaces.
grep -v -e '^#' -e '^[[:space:]]*$' tools/core-files >"$work/list" || die "tools/core-files lists nothing"
if grep -n -v -E '^[A-Za-z0-9._][A-Za-z0-9._/-]*$' "$work/list" >"$work/odd"; then
	die "tools/core-files holds a line that is not a plain path: $(head -n 1 "$work/odd")"
fi
sort -u "$work/list" >"$work/want"
source=$("$root/tools/checks-conf.sh" core-source) || die "could not read checks.conf (above)"

while IFS= read -r f; do
	[ -f "$f" ] || bad "$f is in tools/core-files and not in this tree"
done <"$work/want"
if [ "$source" = yes ]; then
	[ ! -e .core/source ] || bad ".core/source is in the source of the core: the source pins nothing"
else
	[ -f .core/source ] || { bad "no .core/source: this repository's copy of the core is not pinned (tools/sync-core.sh)"; exit 1; }
	head -n 1 .core/source >"$work/head"
	pin=$(sed -n 's/^source \([0-9a-f]\{40\}\([0-9a-f]\{24\}\)\{0,1\}\)$/\1/p' "$work/head")
	[ -n "$pin" ] || bad ".core/source does not start with 'source <commit>'"
	sed 1d .core/source >"$work/pinned"
	if grep -n -v -E '^[0-9a-f]{64}  [A-Za-z0-9._][A-Za-z0-9._/-]*$' "$work/pinned" >"$work/odd"; then
		bad ".core/source holds a line that is not '<sha256>  <path>': line $(($(cut -d: -f1 "$work/odd" | head -n 1) + 1))"
	fi
	cut -c67- "$work/pinned" | sort >"$work/have"
	comm -23 "$work/want" "$work/have" | while IFS= read -r f; do echo "check-core: $f is in tools/core-files and not pinned in .core/source" >&2; done
	comm -13 "$work/want" "$work/have" | while IFS= read -r f; do echo "check-core: $f is pinned in .core/source and not in tools/core-files" >&2; done
	cmp -s "$work/want" "$work/have" || found=1
	while IFS= read -r line; do
		want=${line%%  *} f=${line#*  }
		[ -f "$f" ] || continue
		[ "$(sum "$f")" = "$want" ] || bad "$f is not the core's: its bytes differ from .core/source (change the core in its source, then tools/sync-core.sh)"
	done <"$work/pinned"
fi

if [ -n "$against" ]; then
	if [ "$source" != yes ] && [ -n "${pin:-}" ]; then
		at=$(git -C "$against" rev-parse HEAD 2>/dev/null) || die "$against is not a clone of the source"
		[ "$at" = "$pin" ] || bad "$against is at $at, not at the pinned $pin"
	fi
	[ -f "$against/tools/core-files" ] || die "$against holds no tools/core-files"
	grep -v -e '^#' -e '^[[:space:]]*$' "$against/tools/core-files" | sort -u >"$work/theirs" || true
	cmp -s "$work/want" "$work/theirs" || bad "tools/core-files differs from the source's"
	while IFS= read -r f; do
		[ -f "$f" ] && [ -f "$against/$f" ] || continue
		cmp -s "$f" "$against/$f" || bad "$f differs from the source's"
	done <"$work/want"
fi

[ "$found" = 0 ] || { echo "check-core: this copy of the check core is not its source's (above)" >&2; exit 1; }
echo "check-core: the check core matches $( [ "$source" = yes ] && echo "its list (this is the source)" || echo "its source $pin")"
