#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# For .github/workflows/packages.yml: which packages a push to dev builds, and the run the others are
# taken from. A package none of whose inputs changed since the newest green packages run on the
# history of the commit built (the base) is not built again: its job takes the base run's artifact,
# checks it (packages/ci-check-taken.sh) and uploads it as its own, so the run still holds every
# package and apt/release.sh, which releases the packages of one run, works as before.
# The inputs of a package, which build it again:
#   - its directory packages/<package>/, and wherever a link in it leads (packages/labwc/patches is
#     labwc/patches; the path still counts as itself too: a link to brand/chamarel/palette.json counts
#     as the palette);
#   - the files of brand/ that its brand.list names (packages/brand-list.sh, as build.sh reads it).
# A package that does not build but whose test-with names a package that builds, or is tested again,
# however deep, is tested again: its bytes are taken as above and only its install test runs
# (packages/build.sh --test-only), with the new bytes of the others it is installed with.
# The copy of Chamarel's release (brand/chamarel/: its palette and theme tool) and this monorepo's
# targets of the palette (brand/theme-targets.json) build the packages the theme writes into: the
# package of each output brand/theme-targets.json lists, read from the commit built (the palette's own
# targets are Chamarel's, built in its release, and name no file here). Outputs are generated and committed with the
# change (the hooks refuse a stale one, and packages/build.sh checks the theme before any build), so
# no other package takes anything of them. A list that cannot be read, an output outside packages/
# or in no package builds every package.
# A changed path that is none of these either reaches no package (the list under "reach no package"
# below) or builds every package: packages/build.sh, the CI scripts, the workflow, the other brand
# tools, and any path this script does not know. Every package builds too on any event but a push
# (the watch's daily and weekly rebuilds and a manual start are workflow_dispatch runs; a pull
# request), and whenever the base
# cannot be had: no green push or manual run of the last 7 days (half of the 14 days an artifact is
# kept) whose commit is in the history of the commit built, gh missing, failing or not answering;
# and while a manual run (the watch's rebuilds) started after the base is not green - red, cancelled
# or still going - so the bytes of a Debian source that has moved on are never carried past a rebuild
# that failed. A link that leads to the top of the repository builds everything too.
# Doubt builds; it never skips.
#
# Usage: packages/ci-plan.sh <event> <commit>
#        GITHUB_REPOSITORY (environment): owner/name, whose runs gh is asked for (GH_TOKEN in CI).
#        GITHUB_OUTPUT (environment, optional): gets the two lines below; without it they are printed.
# Output: base=<run id>, empty when every package builds; build=<packages>, each between spaces
#        (" aa bb "; " " for none), every package when base is empty; retest=<packages> the same way,
#        those taken from the base run and tested again.
# Exit:  0 decided (every package building is a decision too); 2 could not: a bad call, not a
#        commit, a directory under packages/ not named like a package, an output not written.
set -eu
export LC_ALL=C
say() { echo "ci-plan: $*"; }
die() {
	[ "${GITHUB_ACTIONS:-}" != true ] || echo "::error::ci-plan: $*"
	echo "ci-plan: $*" >&2
	exit 2
}
# <text from outside>: fit to quote (no control characters, which could start a command to the
# runner on a line of its own; at most 200 bytes).
shown() { printf '%s' "$1" | tr -d '\000-\037\177' | head -c 200; }
[ "$#" = 2 ] || die "usage: packages/ci-plan.sh <event> <commit>"
event=$1
repo=${GITHUB_REPOSITORY:-}
[ -n "$repo" ] || die "GITHUB_REPOSITORY is empty: it names the repository whose runs are asked for"
# CDPATH would send a relative cd elsewhere, and make it print where it went.
CDPATH='' cd -- "$(dirname "$0")/.." || die "cannot go to the repository of $0"
head=$(git rev-parse -q --verify "$2^{commit}") || die "$2 is not a commit of this repository"

# Every package: a directory under packages/, in the order of the glob.
all=
for d in packages/*/; do
	[ -d "$d" ] || continue
	p=$(basename "$d")
	case $p in [!a-z0-9]* | *[!a-z0-9+.-]*) die "packages/$p: not a package name (a-z, 0-9, +, . and -)" ;; esac
	all="$all $p"
done
[ -n "$all" ] || die "no packages under packages/"

out() { # <base> <build> <retest>
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		printf 'base=%s\nbuild=%s\nretest=%s\n' "$1" "$2" "$3" >>"$GITHUB_OUTPUT" || die "cannot write to $GITHUB_OUTPUT"
	else
		printf 'base=%s\nbuild=%s\nretest=%s\n' "$1" "$2" "$3"
	fi
}
everything() { say "every package builds: $*"; out '' "$all " ' '; exit 0; }

[ "$event" = push ] || everything "a $event run builds everything"

# A gh call that hangs is cut off (docs/shell.md 27), as in apt/release.sh.
limit=
for t in timeout gtimeout; do
	command -v "$t" >/dev/null 2>&1 || continue
	if "$t" --foreground 5 true >/dev/null 2>&1; then
		limit="$t --foreground ${DODOTUX_GH_TIMEOUT:-60}"
	else
		limit="$t ${DODOTUX_GH_TIMEOUT:-60}"
	fi
	break
done
[ -n "$limit" ] || say "no timeout or gtimeout here: asking GitHub without a time limit"
command -v gh >/dev/null 2>&1 || everything "gh is missing: no green run could be asked for"
# One answer, two kinds of line: "B <id> <commit> <time>" for each green push or manual run of the
# last 7 days, newest first (GitHub does not document the order of the list, so it is sorted here),
# and "W <id> <time> <state>" for each manual run (the watch's rebuilds) that is not green: red,
# cancelled or still going. Times are seconds since 1970.
# shellcheck disable=SC2086,SC2016 # $limit is empty or a command and its seconds; $r is jq's
runs=$($limit gh run list -R "$repo" --workflow packages.yml --branch dev --limit 100 \
	--json databaseId,event,headSha,createdAt,status,conclusion -q '[.[]
	| select(.event == "push" or .event == "workflow_dispatch") | . + {t: (.createdAt | fromdateiso8601)}] as $r
	| ([$r[] | select(.status == "completed" and .conclusion == "success" and .t > (now - 604800))]
	| sort_by(.t) | reverse | .[] | "B \(.databaseId) \(.headSha) \(.t)"),
	($r[] | select(.event == "workflow_dispatch" and (.status != "completed" or .conclusion != "success"))
	| "W \(.databaseId) \(.t) \(if .status == "completed" then .conclusion else .status end)")') && rc=0 || rc=$?
case $rc in
0) ;;
124) everything "GitHub did not answer about the runs in ${DODOTUX_GH_TIMEOUT:-60} s" ;;
*) everything "cannot read the runs from GitHub (gh exit $rc)" ;;
esac
# Every line is checked before any is used: an answer that is not runs is not read at all.
notone() { everything "GitHub answered a run that is not one: '$(shown "$1")'"; }
while IFS= read -r line; do
	[ -n "$line" ] || continue
	set -f
	# shellcheck disable=SC2086 # split into words on purpose (no globbing: set -f)
	set -- $line
	set +f
	[ "$#" = 4 ] || notone "$line"
	case $2 in '' | *[!0-9]*) notone "$line" ;; esac
	case $1 in
	B)
		case $3 in *[!0-9a-f]*) notone "$line" ;; esac
		[ "${#3}" = 40 ] || notone "$line"
		case $4 in '' | *[!0-9]*) notone "$line" ;; esac ;;
	W)
		case $3 in '' | *[!0-9]*) notone "$line" ;; esac
		case $4 in '' | *[!a-z_]*) notone "$line" ;; esac ;;
	*) notone "$line" ;;
	esac
done <<EOF
$runs
EOF
base='' bsha='' btime=''
while IFS=' ' read -r kind id sha t; do
	[ "$kind" = B ] || continue
	# Not in the history (another branch, a rewritten dev) or not here at all: passed over.
	if git merge-base --is-ancestor "$sha" "$head" 2>/dev/null; then base=$id bsha=$sha btime=$t; break; fi
done <<EOF
$runs
EOF
[ -n "$base" ] || everything "no green push or manual packages run of the last 7 days on the history of $head"
# A rebuild by the watch (a new Debian version of a package we rebuild, or the weekly one) that did
# not end green after the base: what it was to build anew may be old in the base run, and taking it
# would carry it on. Everything builds until a manual run is green again.
while IFS=' ' read -r kind id t state; do
	[ "$kind" = W ] || continue
	[ "$t" -le "$btime" ] || everything "manual run $id, after the base run $base, is $state: a rebuild of the watch did not end green"
done <<EOF
$runs
EOF

changed=$(git -c core.quotePath=true diff --no-renames --name-only "$bsha" "$head") ||
	everything "cannot compare $bsha (run $base) with $head"

# "<package> <path>" lines: where the links in the packages lead, from the commit built.
links=$(git -c core.quotePath=true ls-tree -r "$head" -- packages/) || die "cannot list packages/ of $head"
# <path with . and .. in it>: the path without them; fails when it climbs out of the repository.
norm() {
	n=
	old=$IFS IFS=/
	set -f
	# shellcheck disable=SC2086 # split on / on purpose (no globbing: set -f)
	set -- $1
	set +f
	IFS=$old
	for s in "$@"; do
		case $s in
		'' | .) ;;
		..)
			[ -n "$n" ] || return 1
			case $n in */*) n=${n%/*} ;; *) n= ;; esac ;;
		*) n=${n:+$n/}$s ;;
		esac
	done
	printf '%s\n' "$n"
}
leads=
while IFS= read -r line; do
	case $line in 120000\ *) ;; *) continue ;; esac
	obj=${line#120000 blob } obj=${obj%%	*} path=${line#*	}
	case $path in \"*) everything "a link git had to quote: $path" ;; esac
	p=${path#packages/} p=${p%%/*}
	to=$(git cat-file blob "$obj") || die "cannot read the link $path"
	case $to in /*) everything "the link $path leads out of the repository, to $to" ;; esac
	to=$(norm "$(dirname "$path")/$to") || everything "the link $path leads out of the repository"
	[ -n "$to" ] || everything "the link $path leads to the top of the repository"
	leads="$leads$p $to
"
done <<EOF
$links
EOF

build=
add() { case " $build " in *" $1 "*) ;; *) build="$build $1" ;; esac; }
theme=
# <path of brand/>: build each package whose brand.list names it, as packages/brand-list.sh reads the
# list for packages/build.sh too.
listed() {
	for p in $all; do
		names=$(sh packages/brand-list.sh "$p") || everything "packages/$p/brand.list is refused by packages/brand-list.sh"
		while IFS= read -r l; do
			[ "$l" != "$1" ] || add "$p"
		done <<-NAMES
		$names
		NAMES
	done
}
while IFS= read -r f; do
	[ -n "$f" ] || continue
	case $f in \"*) everything "a changed path git had to quote: $f" ;; esac
	# A package a link of which leads to the path builds; the path counts as itself all the same.
	hit=
	while IFS=' ' read -r p to; do
		# The list ends with a newline: its empty last line names no package.
		[ -n "$to" ] || continue
		case $f in "$to" | "$to/"*) add "$p"; hit=1 ;; esac
	done <<-EOF
	$leads
	EOF
	case $f in
	# Into the packages the theme writes into (below, once).
	# A brand.list may name the palette or its targets too.
	brand/chamarel/* | brand/theme-targets.json) theme="$theme $f"; listed "$f" ;;
	# Into every build.
	packages/build.sh | packages/ci-*.sh | .github/workflows/packages.yml | brand/tools/*)
		everything "$f changed: it goes into every build" ;;
	# Reach no package: the watch, its tests and the other tests of packages/, the list of file kinds.
	packages/README.md | packages/file-kinds | packages/watch.sh | packages/watch-*.sh | packages/test-*.sh) ;;
	packages/*/*)
		p=${f#packages/} p=${p%%/*}
		case "$all " in *" $p "*) add "$p" ;; *) everything "$f changed, and packages/$p is no package now" ;; esac ;;
	# Only a package whose brand.list names it takes a file of brand/.
	brand/*) listed "$f" ;;
	# Reach no package: the site, the documents, the archive tooling, the repository's checks and
	# hooks, the labwc tools, the other workflows, the files at the top (checks.conf: settings of the checks).
	site/* | docs/* | apt/* | tools/* | .githooks/* | labwc/tools/* | .github/workflows/*) ;;
	README.md | CONTRIBUTING.md | AUTHORS | LICENSE | .gitignore | .shellcheckrc | checks.conf) ;;
	# Known only as where a link leads (labwc/patches): that package, nothing else.
	*) [ -n "$hit" ] || everything "$f changed, and this script does not know what it goes into" ;;
	esac
done <<EOF
$changed
EOF

# The packages the theme writes into, when the palette, its targets or the tool changed.
if [ -n "$theme" ]; then
	command -v python3 >/dev/null 2>&1 || everything "${theme# } changed, and python3 is missing to read where the theme writes"
	# One output a line, from the targets of the commit built; a list that is not one fails. -I: no
	# module is taken from the repository or the environment.
	outs=$(python3 -I -c 'import json, subprocess, sys
for j in ("brand/theme-targets.json",):
    blob = subprocess.run(["git", "cat-file", "blob", sys.argv[1] + ":" + j], capture_output=True, check=True).stdout
    for t in json.loads(blob)["targets"]:
        o = t["output"]
        if not isinstance(o, str) or not o or any(c < " " for c in o):
            sys.exit(f"{j}: an output that is no path")
        print(o)' "$head") || everything "${theme# } changed, and the outputs of the theme cannot be read"
	[ -n "$outs" ] || everything "${theme# } changed, and the theme lists no output"
	while IFS= read -r o; do
		case $o in
		packages/*/*)
			p=${o#packages/} p=${p%%/*}
			case "$all " in *" $p "*) add "$p" ;; *) everything "the theme writes $o, and packages/$p is no package" ;; esac ;;
		*) everything "the theme writes $o, outside packages/" ;;
		esac
	done <<-EOF
	$outs
	EOF
	say "the theme changed (${theme# }): it writes into$build"
fi

# A package is tested again when a package its test-with names builds or is tested again, however
# deep.
again=
more=1
while [ -n "$more" ]; do
	more=
	for q in $all; do
		case " $again " in *" $q "*) continue ;; esac
		[ -f "packages/$q/test-with" ] || continue
		while IFS= read -r l || [ -n "$l" ]; do
			case $l in '#'*) continue ;; esac
			set -f
			# shellcheck disable=SC2086 # split into words on purpose (no globbing: set -f)
			set -- $l
			set +f
			for w in "$@"; do
				case " $build $again " in *" $w "*) again="$again $q"; more=1 ;; esac
			done
		done <"packages/$q/test-with"
	done
done

list='' test='' take=''
for p in $all; do
	case " $build " in *" $p "*) list="$list $p"; continue ;; esac
	take="$take $p"
	case " $again " in *" $p "*) test="$test $p" ;; esac
done
[ -n "$take" ] || everything "every package changed since run $base"
say "base: run $base ($bsha)"
say "build:${list:- nothing}"
say "take from run $base:$take"
say "of those, test again:${test:- none}"
out "$base" "$list " "$test "
