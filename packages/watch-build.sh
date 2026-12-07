#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Starts packages.yml on dev for the watch (.github/workflows/watch.yml): when the debian side's
# report of packages/watch.sh has a "rebuild" finding (Debian has a newer version of a package we
# rebuild), every day until that finding is gone, which is when the rebuild is released; and with
# --weekly, whatever the report says or whether there is one, so the whole tree is rebuilt against
# Debian once a week.
# It touches no issue: packages/watch-issues.sh does, in a job of its own, so neither can stop the
# other. Nothing is released: a green run is released with apt/release.sh.
#
# Usage: packages/watch-build.sh [--weekly] [--report <file>]
# Exit: 0 started, or nothing to start; 2 the report is not one packages/watch.sh writes (a weekly
# start is still made), or gh failed.
# Needs gh, authenticated (CI: GH_TOKEN with actions: write, GH_REPO).
set -eu
export LC_ALL=C
die() { echo "watch-build: $*" >&2; exit 2; }
weekly=
report=
while [ "$#" -gt 0 ]; do
	case $1 in
	--weekly) weekly=1; shift ;;
	--report) [ "$#" -ge 2 ] || die "--report needs a file"; report=$2; shift 2 ;;
	*) die "usage: packages/watch-build.sh [--weekly] [--report <file>]" ;;
	esac
done
command -v gh >/dev/null || die "gh is missing: started nothing"

safe() { case $1 in '' | *[!A-Za-z0-9.+~:_-]*) return 1 ;; esac; }
# <text from outside>: fit to quote in a message (no control characters: a line of the Actions log
# that begins with "::" is a command to the runner; at most 200 bytes).
shown() { printf '%s' "$1" | tr -d '\000-\037\177' | head -c 200; }
# Read the report before anything is started: a bad one starts no rebuild, but does not cancel the week.
rebuild=
bad=
if [ -n "$report" ]; then
	if [ ! -f "$report" ]; then
		bad="no report $report"
	else
		end=
		set -f
		while IFS= read -r line; do
			[ -n "$line" ] || continue
			if [ -n "$end" ]; then bad="a line after the end of the report: '$(shown "$line")'"; break; fi
			if [ "$line" = "# end of report" ]; then end=1; continue; fi
			# shellcheck disable=SC2086 # four words, split on purpose (no globbing: set -f)
			set -- $line
			if [ "$#" != 4 ] || ! safe "$2" || ! safe "$3" || ! safe "$4"; then bad="not a report line: '$(shown "$line")'"; break; fi
			case $1 in rebuild | debian | uninstallable) ;; *) bad="not a finding of the debian side: '$(shown "$line")'"; break ;; esac
			[ "$1" != rebuild ] || rebuild="$rebuild $2"
		done <"$report"
		set +f
		[ -n "$bad" ] || [ -n "$end" ] || bad="the report does not end with '# end of report': it was cut short"
		[ -z "$bad" ] || rebuild=
	fi
fi

if [ -n "$rebuild$weekly" ]; then
	gh workflow run packages.yml --ref dev || die "could not start packages.yml on dev"
	echo "started packages.yml on dev:${rebuild:+ rebuild$rebuild}${weekly:+ (weekly)}"
fi
[ -z "$bad" ] || die "$bad; started no rebuild for it"
