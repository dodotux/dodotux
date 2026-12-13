#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# The one reading of packages/<package>/brand.list: the files of the top-level brand/ directory a
# package of ours takes into its source. packages/build.sh copies what this prints, and
# packages/ci-plan.sh builds the package again when one of them changes, so the two can never read
# the list apart.
# brand.list: one path a line, under brand/; a line beginning with # and an empty line are skipped. A
# path is plain: parts of letters, digits, ".", "_", "+" and "-", joined by single "/", none of them
# "." or ".."; no space or tab anywhere, nothing before or after it.
#
# Usage: packages/brand-list.sh <package>   from anywhere: the repository is the script's
# Output: each path from the repository's root (brand/svg/emblem.svg), one a line; nothing when the
#         package has no brand.list.
# Exit:  0 listed; 1 refused: a line that is not a plain path, or names no file in brand/; 2 could
#        not: a bad call, a brand.list that cannot be read.
set -eu
export LC_ALL=C
die() { echo "brand-list: $*" >&2; exit 2; }
refuse() { echo "brand-list: $*" >&2; exit 1; }
[ "$#" = 1 ] || die "usage: packages/brand-list.sh <package>"
case $1 in '' | [!a-z0-9]* | *[!a-z0-9+.-]*) die "'$1' is not a package name" ;; esac
# CDPATH would send a relative cd elsewhere, and make it print where it went.
CDPATH='' cd -- "$(dirname "$0")/.." || die "cannot go to the repository of $0"
list=packages/$1/brand.list
[ -e "$list" ] || exit 0
[ -f "$list" ] && [ -r "$list" ] || die "cannot read $list"
paths=
while IFS= read -r l || [ -n "$l" ]; do
	case $l in '' | '#'*) continue ;; esac
	case $l in /* | */ | *//* | *[!A-Za-z0-9._+/-]*) refuse "$list: '$l' is not a plain path under brand/" ;; esac
	case /$l/ in */./* | */../*) refuse "$list: '$l' is not a plain path under brand/" ;; esac
	[ -f "brand/$l" ] || refuse "$list: '$l' names no file in brand/"
	paths="${paths}brand/$l
"
done <"$list"
printf '%s' "$paths"
