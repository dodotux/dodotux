#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# CI's text rules with the forbidden words (docs/checks.md, "The forbidden words"): the list comes from
# the organisation's secret DODOTUX_FORBIDDEN_WORDS, the words in base64 on one line, in the environment,
# never on a command line. Checks the whole tree (tools/check-text.sh) and the commits the event brings
# (tools/check-text.sh --commits): their messages, authors and committers, and added lines. Prints
# file:line and commit ids and the number of words loaded, never a word.
#
# A push or a manual run without the secret fails: the words were not checked. A pull request from a fork,
# which GitHub gives no secrets, checks the rest and says that it skipped the words; a push to dev checks
# them again.
#
# Environment (.github/workflows/checks.yml sets it from the event):
#   DODOTUX_FORBIDDEN_WORDS   the secret, may be empty
#   DODOTUX_EVENT             the event's name: push, pull_request, workflow_dispatch, ...
#   DODOTUX_FORK              true for a pull request from a fork
#   DODOTUX_FROM, DODOTUX_TO  the commits before and after: a push's before and after, a pull request's
#                             base and head; empty or zeros: from where origin/main is
# Exit: 0 clean, 1 found something or no secret where one is needed, 2 could not check.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
die() { echo "ci-forbidden-words: $*" >&2; exit 2; }
secret=${DODOTUX_FORBIDDEN_WORDS:-}
unset DODOTUX_FORBIDDEN_WORDS
event=${DODOTUX_EVENT:?ci-forbidden-words: DODOTUX_EVENT is not set}
to=${DODOTUX_TO:-HEAD}
from=${DODOTUX_FROM:-}
command -v git >/dev/null || die "git is missing: checked nothing"
command -v base64 >/dev/null || die "base64 is missing: checked nothing"
list=$(git rev-parse --git-path info/forbidden-words) || die "could not find .git/info"
# CI's checkout has no list; one here is a developer's (often a link to the machine's list), which
# writing the secret would overwrite.
if [ -e "$list" ] || [ -L "$list" ]; then
	die "$list is already here: this script runs in CI, on a checkout without a word list; checked nothing"
fi
# GitHub reads a line "::<command>::" of a step's output as a command: no file name may become one.
if [ "${GITHUB_ACTIONS:-}" = true ]; then
	stop=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
	[ "${#stop}" = 32 ] || die "no token to stop commands with: checked nothing"
	echo "::stop-commands::$stop"
fi
optout=

if [ -n "$secret" ]; then
	umask 077
	printf '%s' "$secret" | base64 -d >"$list" 2>/dev/null || { rm -f "$list"; die "the secret DODOTUX_FORBIDDEN_WORDS is not base64: checked nothing"; }
	n=$(grep -c -v -e '^#' -e '^[[:space:]]*$' "$list") || n=0
	[ "$n" -gt 0 ] || die "the secret DODOTUX_FORBIDDEN_WORDS holds no words: checked nothing"
	echo "ci-forbidden-words: $n words loaded from the secret"
elif [ "$event" = pull_request ] && [ "${DODOTUX_FORK:-}" = true ]; then
	echo "ci-forbidden-words: SKIPPED the forbidden words: a pull request from a fork gets no secrets; the push to dev checks them"
	# For the checks below only, never written to the clone's config.
	optout=1
else
	echo "ci-forbidden-words: the secret DODOTUX_FORBIDDEN_WORDS is not set: the forbidden words were NOT checked (docs/checks.md)" >&2
	exit 1
fi

# <args>: the text check, with the words skipped on purpose when there are none to check.
text() {
	if [ -n "$optout" ]; then
		env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=dodotux.forbiddenWords GIT_CONFIG_VALUE_0=none sh tools/check-text.sh "$@"
	else sh tools/check-text.sh "$@"; fi
}
found=0
text && rc=0 || rc=$?
case $rc in 0) ;; 1) found=1 ;; *) die "could not check the tree (exit $rc)" ;; esac

# The commits the event brings. A sha of zeros or none: what the branch holds beyond origin/main.
case $from in *[!0]*) ;; *) from= ;; esac
if [ -n "$from" ] && git cat-file -e "$from^{commit}" 2>/dev/null; then
	set -- "$from..$to"
elif git rev-parse -q --verify origin/main >/dev/null; then
	set -- "origin/main..$to"
else
	die "no commit to start from: neither $from nor origin/main is here (fetch-depth: 0?)"
fi
echo "ci-forbidden-words: the commits $1"
text --commits "$@" && rc=0 || rc=$?
case $rc in 0) ;; 1) found=1 ;; *) die "could not check the commits $1 (exit $rc)" ;; esac

[ -z "${stop:-}" ] || echo "::$stop::"
[ "$found" = 0 ] || { echo "ci-forbidden-words: the lines above break the text rules" >&2; exit 1; }
echo "ci-forbidden-words: clean"
