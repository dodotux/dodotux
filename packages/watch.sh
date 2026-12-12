#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# The watch over what we carry: what moved outside this repository that a package of ours has to
# follow. It changes nothing; it reports. .github/workflows/watch.yml runs each side every day in a job
# of its own, so a failure of one side never hides the findings of the other: packages/watch-issues.sh
# turns each side's lines into issues of that side, and packages/watch-build.sh starts rebuilds.
#
# Usage: packages/watch.sh debian|upstream
# Prints one line per finding, "<kind> <package> <ours> <theirs>". The debian side:
#   rebuild        a Debian package we rebuild with our patches (packages/<p>/series) has a newer
#                  version in Debian forky than the one the build in our archive is made on. ours and
#                  theirs are Debian versions. The pin keeps users on our build until it is rebuilt.
#   debian         Debian forky's version of such a package differs from ours in another way: it is
#                  older, or gone from forky (theirs "none"), or ours was never released (ours "none").
#   uninstallable  the newest version of a binary package that our archive publishes for a package of
#                  this tree cannot be installed on Debian forky as it is now (dose-debcheck, amd64 and
#                  arm64): something it depends on moved on in Debian (a library renamed, Debian's
#                  own packages rebuilt). ours is its version, theirs "<binary>:<architecture>".
# The upstream side:
#   upstream       a project has a newer release than the one we build: packages/<p>/upstream, a
#                  component of packages/<p>/components (package "<p>:<component>"), the release whose
#                  files packages/<p>/binary lists (every line of one repository and one tag), or, for a Debian
#                  package we rebuild, the GitHub repository its packages/<p>/watch names
#                  ("github <owner>/<repo>"). ours and theirs are release tags, compared as Debian
#                  versions without a leading "v"; for a rebuild, ours is the upstream part of the
#                  Debian version of its newest build in our archive. An older release marked latest
#                  (a second branch) is no finding. A component of a project that marks no release
#                  latest is followed by its version tags instead, as packages/<p>/watch says (see
#                  rules() below); ours and theirs are then "<prefix><version>".
#   unreadable     GitHub answered about the project, but gave no release to use: none marked latest
#                  (or no version tag), the repository gone, empty or blocked (404, 409, 410, 451, a 403
#                  with no sign of a limit), or a tag that cannot be compared; theirs is "-". The other projects go on. When all
#                  of them answer so (two at least), it is GitHub or our token: the side fails.
# The report ends with the line "# end of report": a report without it was cut short.
# Exit: 0 nothing found, 1 found (the lines above), 2 could not check (and prints no finding): an index
# of Debian or of our archive (both sides read our archive's Sources: what our builds are made on),
# dose-debcheck, or GitHub itself (a rate limit; no answer, a server error or an answer that is not
# JSON, for any one project after all were asked) failing is never read as "nothing moved".
# Needs curl and dpkg; the debian side also xz, docker and timeout (dose-debcheck runs in the image
# packages/build.sh builds in), the upstream side jq.
# The operator's settings, for tests: DODOTUX_WATCH_DEBIAN (a Debian mirror), DODOTUX_WATCH_ARCHIVE
# (our archive), DODOTUX_WATCH_GITHUB (the GitHub API) are base URLs, file:// works for the first two;
# DODOTUX_WATCH_IMAGE replaces the build image. GITHUB_TOKEN, when set, goes to the GitHub API only,
# from a file, never on a command line.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "watch: $*" >&2; exit 2; }
[ "$#" = 1 ] || die "usage: packages/watch.sh debian|upstream"
side=$1
case $side in
debian) tools="curl dpkg xz docker timeout" ;;
upstream) tools="curl dpkg jq" ;;
*) die "usage: packages/watch.sh debian|upstream" ;;
esac
for t in $tools; do
	command -v "$t" >/dev/null || die "$t is missing: checked nothing"
done
debian=${DODOTUX_WATCH_DEBIAN:-https://deb.debian.org/debian}
archive=${DODOTUX_WATCH_ARCHIVE:-https://apt.dodotux.org}
github=${DODOTUX_WATCH_GITHUB:-https://api.github.com}
# One pinned image for builds and this check: the one packages/build.sh names.
# shellcheck disable=SC2016 # a literal ${ in build.sh is what is matched
build_image=$(sed -n 's/^image=\${DODOTUX_BUILD_IMAGE:-\(.*\)}$/\1/p' "$root/packages/build.sh") ||
	die "cannot read packages/build.sh"
image=${DODOTUX_WATCH_IMAGE:-$build_image}
[ -n "$image" ] || die "no build image found in packages/build.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/watch.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

# Every value read from an index or an API: a version, a tag, a package name. Nothing else passes.
safe() { case $1 in '' | *[!A-Za-z0-9.+~:_-]*) return 1 ;; esac; }
# <text from outside>: fit to quote in a message: no control characters (no line of its own, no
# escape sequence), at most 200 bytes. What keeps the runner from reading a command in it is the
# ::stop-commands:: each step of watch.yml begins with, not this.
shown() { printf '%s' "$1" | tr -d '\000-\037\177' | head -c 200; }

get() { # <url> <file>
	curl -fsSL --retry 2 --max-time 300 -o "$2" "$1" || die "could not fetch $1"
}
# <file> <what>: an index that gave no package at all is not an answer.
has_packages() {
	n=$(grep -c '^Package: ' "$1") && rc=0 || rc=$?
	[ "$rc" -le 1 ] || die "could not read $2"
	[ "$n" -gt 0 ] || die "$2 lists no package: checked nothing"
}
# <path> <what>: ask the GitHub API for <path> (after /repos/); the body of a 200 is left in
# $work/release. Who an answer is about is told as GitHub documents it (docs.github.com, "Rate limits
# for the REST API") and as Renovate and nvchecker read it: both rate limits answer 403 or 429, the
# primary one with x-ratelimit-remaining 0, the secondary one with a message saying so and sometimes
# retry-after. Returns:
#   0  a 200: the caller reads the body;
#   1  about the project (a finding): the repository gone or blocked, or nothing there (404, 410,
#      451; 409: an empty repository, whose git data GitHub cannot read), a 403 with a JSON message and no sign of a limit (in its headers or its message);
#   2  GitHub failed for this project (no answer, a server error, a 403 without a readable message):
#      ask the others, then fail the side;
#   3  GitHub limits us: asking more is pointless, fail the side now.
ask() {
	rm -f "$work/release" "$work/headers"
	code=$(curl -sSL --retry 2 --max-time 30 -H @"$work/auth" -H 'Accept: application/vnd.github+json' \
		-D "$work/headers" -o "$work/release" -w '%{http_code}' "$github/repos/$1") && rc=0 || rc=$?
	if [ "$rc" != 0 ]; then echo "watch: could not ask $github for $2 (curl exit $rc)" >&2; return 2; fi
	case $code in
	200) return 0 ;;
	429) echo "watch: $github limits us (429)" >&2; return 3 ;;
	403)
		# Any one of the signals makes it a rate limit; a 403 without one is about the project.
		signals=$(awk '{ sub(/\r$/, "") }
			tolower($1) == "x-ratelimit-remaining:" && $2 == "0" { printf "remaining-0 " }
			tolower($1) == "retry-after:" { printf "retry-after " }' "$work/headers") ||
			{ echo "watch: cannot read the headers" >&2; return 2; }
		# A 403 is about the project only when GitHub says what it is (a JSON message) and none of the
		# signals is there; a body that cannot be read is no answer about anyone.
		message=$(jq -r 'if type == "object" then .message // "" else error("not an object") end' \
			"$work/release" 2>"$work/jq.err") || message=
		lower=$(printf '%s' "$message" | tr '[:upper:]' '[:lower:]')
		case $lower in
		*"rate limit"* | *"abuse detection"*) signals="${signals}message " ;;
		esac
		if [ -n "$signals" ]; then echo "watch: $github limits us (403: ${signals% })" >&2; return 3; fi
		if [ -z "$message" ]; then
			echo "watch: $github answered 403 for $2 without a message: $(shown "$(head -c 400 "$work/release")")" >&2
			return 2
		fi
		echo "watch: $github refuses $2 (403: $(shown "$message"))" >&2; return 1 ;;
	404 | 409 | 410 | 451) echo "watch: $github has no $2 ($code)" >&2; return 1 ;;
	*) echo "watch: $github answered $code for $2" >&2; return 2 ;;
	esac
}
# <owner/repo>: the tag of its latest release (not a pre-release), on stdout. Returns as ask(), and
#   0  the tag;
#   1  also: no release marked latest (404);
#   2  also: a 200 that is not a release object;
#   4  a release, but its tag is of a form the watch cannot use (a finding, but not "gone").
latest() {
	ask "$1/releases/latest" "the latest release of $1" || return
	# A 200 is a release only as a JSON object with a tag_name; anything else (empty, a page of a proxy,
	# an object of another shape) is GitHub's.
	tag=$(jq -er 'if type == "object" and (.tag_name | type) == "string" then .tag_name
		else error("not a release object") end' "$work/release" 2>"$work/jq.err") || {
		why=$(shown "$(tail -n 1 "$work/jq.err")")
		echo "watch: $github answered 200 for $1, but not with a release: ${why:-an empty body}" >&2
		return 2
	}
	safe "$tag" || { echo "watch: the latest release of $1 has the tag '$(shown "$tag")': not used" >&2; return 4; }
	printf '%s\n' "$tag"
}
# <owner/repo> <prefix>: the highest version tag "<prefix><version>" of a project that marks no
# release latest (Ghostty: only its pre-release "tip"), on stdout, the prefix kept. A version is digits
# and dots, nothing else: a tag of another kind under the same prefix (Ghostty's "vt-1.0.0" of
# libghostty-vt, a "v2.0-rc1") is not one. Returns as ask(), and
#   0  the tag;
#   1  also: no version tag at all (a finding, counted as gone);
#   2  also: a 200 that is not a list of references.
latest_tag() {
	ask "$1/git/matching-refs/tags/$2" "the tags $2* of $1" || return
	# An empty list is a list (no tags: a finding below); jq gives no output and no error for an empty body.
	: >"$work/jq.err"
	if ! [ -s "$work/release" ] || ! jq -r 'if type == "array" and all(.[]; (.ref | type) == "string")
		then .[].ref else error("not a list of references") end' "$work/release" >"$work/refs" 2>"$work/jq.err"; then
		why=$(shown "$(tail -n 1 "$work/jq.err")")
		echo "watch: $github answered 200 for the tags of $1, but not with references: ${why:-an empty body}" >&2
		return 2
	fi
	m=
	while IFS= read -r ref; do
		v=${ref#"refs/tags/$2"}
		[ "$v" != "$ref" ] || continue
		case $v in .* | *. | *..* | *[!0-9.]*) continue ;; esac
		if [ -z "$m" ]; then m=$v; continue; fi
		vgt "$v" "$m" && rc=0 || rc=$?
		case $rc in 0) m=$v ;; 1) ;; *) echo "watch: cannot compare the tags $2$v and $2$m of $1" >&2; return 2 ;; esac
	done <"$work/refs"
	[ -n "$m" ] || { echo "watch: $1 has no version tag $2<version>" >&2; return 1; }
	printf '%s%s\n' "$2" "$m"
}
# "<owner>/<repo>" as GitHub spells them: two names, neither empty nor starting with a dot.
repo_ok() { case $1 in */*/* | /* | */ | .* | */.* | *[!A-Za-z0-9._/-]*) return 1 ;; */*) return 0 ;; *) return 1 ;; esac; }
# <url>: "<owner/repo> <tag>" of a GitHub release: its tag tarball or a file attached to it, the only
# kinds of URL this watch can follow.
from_url() {
	case $1 in
	https://github.com/*/*/archive/refs/tags/*.tar.gz | https://github.com/*/*/archive/refs/tags/*.tar.xz)
		rest=${1#https://github.com/}
		repo=${rest%%/archive/*}
		tag=${rest#*/archive/refs/tags/}
		tag=${tag%.tar.*}
		;;
	https://github.com/*/*/releases/download/*/*)
		rest=${1#https://github.com/}
		repo=${rest%%/releases/download/*}
		tag=${rest#*/releases/download/}
		file=${tag#*/}
		tag=${tag%%/*}
		# One tag and one file name: nothing more in the path, and neither empty.
		case $file in '' | */*) return 1 ;; esac
		;;
	*) return 1 ;;
	esac
	repo_ok "$repo" && safe "$tag" || return 1
	printf '%s %s\n' "$repo" "$tag"
}

# <index> <package>: the Version of every stanza of that Package. A stanza marked Extra-Source-Only is
# only kept for the licence of a binary built from it: the package is not in that suite.
versions() {
	awk -v p="$2" '
		function out() { if (x && !eso && v != "") print v; x = 0; eso = 0; v = "" }
		/^$/ { out(); next }
		/^Package: / { x = ($2 == p) }
		/^Version: / { v = $2 }
		/^Extra-Source-Only: yes$/ { eso = 1 }
		END { out() }' "$1"
}
# <a> <b>: 0 when a is a newer Debian version than b, 1 when not, 2 when dpkg cannot compare them
# (a version of bad syntax: dpkg warns or fails, and neither is an answer).
vgt() {
	dpkg --compare-versions "$1" gt "$2" 2>"$work/dpkg.err" && rc=0 || rc=$?
	[ ! -s "$work/dpkg.err" ] || return 2
	case $rc in 0 | 1) return "$rc" ;; *) return 2 ;; esac
}
# The highest of the versions on stdin, or nothing.
highest() {
	m=
	while IFS= read -r v; do
		safe "$v" || die "an index gives the version '$(shown "$v")': refused"
		if [ -z "$m" ]; then m=$v; continue; fi
		vgt "$v" "$m" && rc=0 || rc=$?
		case $rc in 0) m=$v ;; 1) ;; *) die "dpkg cannot compare the versions '$v' and '$m' of an index" ;; esac
	done
	printf '%s\n' "$m"
}
# <package>: the Debian version the newest build of a rebuild in our archive is made on, or "none".
base() {
	versions "$work/our-sources" "$1" >"$work/b" || die "could not read our Sources"
	built=$(highest <"$work/b") || exit 2
	case $built in
	'') echo none ;;
	*+dodotux[0-9]*) echo "${built%+dodotux*}" ;;
	# The suffix of rebuilds until December 2026: a package not rebuilt since still carries it.
	*+dodobian[0-9]*) echo "${built%+dodobian*}" ;;
	*) die "our archive's newest $1 is $built, not a rebuild (+dodotux<N> or +dodobian<N>)" ;;
	esac
}

# The packages of this tree and their kind, told apart as packages/build.sh tells them (its own
# components, debian/source/format 3.0 (quilt), count as own here: the watch treats them alike).
for d in "$root"/packages/*/; do
	[ -d "$d" ] || continue
	p=$(basename "$d")
	safe "$p" || die "packages/$p: a name the watch cannot use"
	if [ -f "$d/components" ]; then k=components
	elif [ -f "$d/upstream" ]; then k=upstream
	elif [ -f "$d/binary" ]; then k=binary
	elif [ -d "$d/debian" ]; then k=own
	elif [ -f "$d/series" ]; then k=patched
	else continue
	fi
	echo "$p $k"
done >"$work/tree"
[ -s "$work/tree" ] || die "found no package in $root/packages"

watch_debian() {
	get "$debian/dists/forky/main/source/Sources.xz" "$work/debian-sources.xz"
	xz -dc "$work/debian-sources.xz" >"$work/debian-sources" || die "could not unpack Debian's Sources"
	has_packages "$work/debian-sources" "Debian's Sources"
	for a in amd64 arm64; do
		get "$debian/dists/forky/main/binary-$a/Packages.xz" "$work/debian-$a.xz"
		xz -dc "$work/debian-$a.xz" >"$work/debian-$a" || die "could not unpack Debian's $a Packages"
		has_packages "$work/debian-$a" "Debian's $a Packages"
		get "$archive/dists/forky-testing/main/binary-$a/Packages" "$work/our-$a"
		has_packages "$work/our-$a" "Our archive's $a Packages"
	done

	# Debian rebuilds: the newest build in our archive against Debian forky's version.
	while read -r p k; do
		[ "$k" = patched ] || continue
		versions "$work/debian-sources" "$p" >"$work/v" || die "could not read Debian's Sources"
		theirs=$(highest <"$work/v") || exit 2
		ours=$(base "$p") || exit 2
		[ -n "$theirs" ] || theirs=none
		[ "$theirs" != "$ours" ] || continue
		kind=debian
		if [ "$ours" != none ] && [ "$theirs" != none ]; then
			vgt "$theirs" "$ours" && rc=0 || rc=$?
			case $rc in 0) kind=rebuild ;; 1) ;; *) die "dpkg cannot compare $p $theirs (Debian) with $ours (ours)" ;; esac
		fi
		echo "$kind $p $ours $theirs" >>"$work/found"
	done <"$work/tree"

	# Installability: the newest version of every binary package of this tree's packages in our archive,
	# against Debian forky. Packages of names no longer built (the old names, frozen) are left out.
	names=$(awk '{ printf "%s ", $1 }' "$work/tree") || die "cannot read $work/tree"
	for a in amd64 arm64; do
		awk -v list="$names" -v map="$work/map-$a" '
			function flush() {
				s = (src != "" ? src : pkg)
				if (buf != "" && (s in keep)) { printf "%s\n", buf; print pkg, ver, s > map }
				buf = ""; src = ""; pkg = ""; ver = ""
			}
			BEGIN { n = split(list, l, " "); for (i = 1; i <= n; i++) keep[l[i]] = 1 }
			/^$/ { flush(); next }
			{ buf = buf $0 "\n" }
			/^Package: / { pkg = $2 }
			/^Source: / { src = $2 }
			/^Version: / { ver = $2 }
			END { flush() }' "$work/our-$a" >"$work/fg-$a" || die "could not read our $a Packages"
		has_packages "$work/fg-$a" "Our archive's $a Packages, for the packages of this tree,"
	done
	# A run that hangs is no answer either (exit 124). --init puts a process in the container that passes
	# timeout's TERM on (sh as PID 1 would ignore it), and -k kills the client if that is not enough.
	started=$(date +%s)
	# shellcheck disable=SC2016 # the script runs in the container; $1 is its own argument
	timeout -k 30 900 docker run --init --rm -v "$work:$work:ro" "$image" sh -euc '
		if ! command -v dose-debcheck >/dev/null; then
			export DEBIAN_FRONTEND=noninteractive
			{ apt-get update -qq && apt-get install -y -qq --no-install-recommends dose-distcheck; } >&2
		fi
		for a in amd64 arm64; do
			dose-debcheck --deb-native-arch="$a" --bg "$1/debian-$a" --fg "$1/fg-$a" --latest 1 --failures &&
				rc=0 || rc=$?
			case $rc in 0 | 1) ;; *) echo "dose-debcheck: exit $rc on $a" >&2; exit 2 ;; esac
		done' sh "$work" >"$work/dose" 2>"$work/dose.err" && rc=0 || rc=$?
	if [ "$rc" != 0 ]; then
		tail -n 20 "$work/dose.err" >&2
		# 137 is also a kill for another reason (memory): only a run that lasted the limit timed out.
		took=$(($(date +%s) - started))
		if [ "$rc" = 124 ] || { [ "$rc" = 137 ] && [ "$took" -ge 900 ]; }; then
			die "dose-debcheck did not finish in 15 minutes: installability NOT checked"
		fi
		die "could not run dose-debcheck in $image (exit $rc): installability NOT checked"
	fi
	awk '/^native-architecture: / { a = $2; heads++ }
		/^ *package: / { p = $2 } /^ *version: / { v = $2 }
		/^ *status: broken/ { print p, v, a }
		/^broken-packages: / { said += $2 }
		END { print "#", heads, said }' "$work/dose" >"$work/broken" || die "could not read dose-debcheck's report"
	# Two reports, and as many broken packages read as they count: anything else is not an answer.
	tally=$(sed -n 's/^# //p' "$work/broken")
	lines=$(grep -vc '^#' "$work/broken") && rc=0 || rc=$?
	[ "$rc" -le 1 ] || die "cannot read $work/broken"
	[ "$tally" = "2 $lines" ] || die "dose-debcheck's report reads as '$tally' for $lines broken: not understood"
	while read -r b v a; do
		[ "$b" != '#' ] || continue
		if ! safe "$b" || ! safe "$v" || ! safe "$a"; then die "dose-debcheck reports '$(shown "$b $v $a")': refused"; fi
		s=$(awk -v b="$b" -v v="$v" '$1 == b && $2 == v { print $3; exit }' "$work/map-$a") || die "cannot read $work/map-$a"
		[ -n "$s" ] || die "dose-debcheck reports $b $v ($a), which our archive does not publish for this tree"
		echo "uninstallable $s $v $b:$a" >>"$work/found"
	done <"$work/broken"
}

# <package of kind components>: its packages/<p>/watch, checked, as "<component> <rule>" lines in
# $work/rules (empty without the file). A component with no line is followed by its URL (a GitHub release
# tarball). The lines:
#   tags <component> <owner/repo> <prefix>   the project marks no release latest: follow its version
#                                            tags "<prefix><digits and dots>"
#   with <component> <other component>       raised with the other one, which chooses its version (the
#                                            Zig a Ghostty release asks for): not looked up
rules() {
	: >"$work/rules"
	f=$root/packages/$1/watch
	[ -f "$f" ] || return 0
	names=$(awk '$1 != "" && $1 !~ /^#/ { print $1 }' "$root/packages/$1/components") || die "cannot read packages/$1/components"
	while read -r word name a b extra; do
		case $word in '' | '#'*) continue ;; esac
		[ -z "$extra" ] || die "packages/$1/watch: '$word $name': too many words"
		printf '%s\n' "$names" | grep -qxF -- "$name" || die "packages/$1/watch: '$name' is not a component of packages/$1/components"
		! awk -v n="$name" '$1 == n { f = 1 } END { exit !f }' "$work/rules" || die "packages/$1/watch: '$name' named twice"
		case $word in
		tags)
			repo_ok "$a" || die "packages/$1/watch: tags $name: '$a' is not <owner>/<repo>"
			case $b in '' | *[!A-Za-z0-9._-]*) die "packages/$1/watch: tags $name: the prefix '$b' is not [A-Za-z0-9._-]+" ;; esac
			echo "$name tags $a $b" >>"$work/rules"
			;;
		with)
			[ -z "$b" ] || die "packages/$1/watch: with $name: one other component, no more"
			printf '%s\n' "$names" | grep -qxF -- "$a" ||
				die "packages/$1/watch: with $name: '$a' is not a component of packages/$1/components"
			echo "$name with $a" >>"$work/rules"
			;;
		*) die "packages/$1/watch: '$word': not tags or with" ;;
		esac
	done <"$f"
	# The one a component goes with is looked up itself, never with another (nor itself): a chain would
	# watch nothing.
	awk '$2 == "with" { w[$1] = $3 } END { for (n in w) if (w[n] in w) { print n; exit 1 } }' "$work/rules" >/dev/null ||
		die "packages/$1/watch: a component goes with one that goes with another: nothing would be looked up"
}

watch_upstream() {
	: >"$work/auth"
	chmod 600 "$work/auth"
	if [ -n "${GITHUB_TOKEN:-}" ]; then
		printf 'Authorization: Bearer %s\n' "$GITHUB_TOKEN" >"$work/auth"
	fi
	# Upstream releases: what we build against the latest release of each project.
	failed=
	asked=0
	refused=0
	newer() { # <package> <owner/repo> <our tag> [<prefix>: look up its version tags instead of its latest release]
		asked=$((asked + 1))
		if [ "$#" = 4 ]; then theirs=$(latest_tag "$2" "$4") && rc=0 || rc=$?
		else theirs=$(latest "$2") && rc=0 || rc=$?
		fi
		case $rc in
		0) ;;
		1) refused=$((refused + 1)); echo "unreadable $1 $3 -" >>"$work/found"; return 0 ;;
		4) echo "unreadable $1 $3 -" >>"$work/found"; return 0 ;;
		2) failed="$failed $1"; return 0 ;;
		3) die "GitHub limits us${failed:+ (and failed before for$failed)}: the upstream side could not check" ;;
		# latest() and latest_tag() return nothing else; checked by reading, no input reaches this.
		*) die "the lookup returned $rc for $1: could not tell what happened" ;;
		esac
		# A release tag may lead with a v; a version tag leads with its prefix.
		if [ "$#" = 4 ]; then vgt "${theirs#"$4"}" "${3#"$4"}" && rc=0 || rc=$?
		else vgt "${theirs#v}" "${3#v}" && rc=0 || rc=$?
		fi
		case $rc in
		0) echo "upstream $1 $3 $theirs" >>"$work/found" ;;
		1) ;;
		*) echo "watch: $2: cannot compare its tag $theirs with ours, $3" >&2; echo "unreadable $1 $3 -" >>"$work/found" ;;
		esac
	}
	newer_tag() { newer "$1" "$2" "$3$4" "$3"; } # <package> <owner/repo> <prefix> <our version>
	while read -r p k; do
		case $k in
		upstream)
			url=$(sed -n 's/^url //p' "$root/packages/$p/upstream")
			r=$(from_url "$url") || die "packages/$p/upstream: '$url' is neither a GitHub release tarball nor a file of a release: cannot watch it"
			newer "$p" "${r% *}" "${r#* }"
			;;
		binary)
			# The files of one release: every line names the same repository and tag.
			one=
			while read -r arch url _ || [ -n "$arch" ]; do
				case $arch in '' | '#'*) continue ;; esac
				r=$(from_url "$url") || die "packages/$p/binary: '$url' is not a file of a GitHub release: cannot watch it"
				[ -z "$one" ] || [ "$r" = "$one" ] || die "packages/$p/binary: '$url' is of $r, another line of $one: one release, one tag"
				one=$r
			done <"$root/packages/$p/binary"
			[ -n "$one" ] || die "packages/$p/binary: lists no file: cannot watch it"
			newer "$p" "${one% *}" "${one#* }"
			;;
		components)
			rules "$p"
			while read -r name ver url _; do
				case $name in '' | '#'*) continue ;; esac
				rule=$(awk -v n="$name" '$1 == n { print $2, $3, $4; exit }' "$work/rules") ||
					die "cannot read $work/rules"
				case $rule in
				with\ *) continue ;;
				tags\ *)
					repo=${rule#tags }
					newer_tag "$p:$name" "${repo% *}" "${repo#* }" "$ver"
					;;
				*)
					r=$(from_url "$url") ||
						die "packages/$p/components: '$url' is neither a GitHub release tarball nor a file of a release, and packages/$p/watch names no other way: cannot watch it"
					newer "$p:$name" "${r% *}" "${r#* }"
					;;
				esac
			done <"$root/packages/$p/components"
			;;
		patched)
			[ -f "$root/packages/$p/watch" ] || continue
			repo=$(sed -n 's/^github //p' "$root/packages/$p/watch")
			repo_ok "$repo" || die "packages/$p/watch: needs one line 'github <owner>/<repo>'"
			ours=$(base "$p") || exit 2
			[ "$ours" != none ] || continue
			up=${ours#*:}
			up=${up%-*}
			newer "$p" "$repo" "$up"
			;;
		esac
	done <"$work/tree"
	rm -f "$work/auth"
	[ -z "$failed" ] || die "GitHub failed for$failed (the others were asked): the upstream side could not check"
	# Different projects do not all go away on the same day: when every one asked (two at least)
	# answered as gone, empty, refused or blocked, the answer is about GitHub or our token, not them.
	if [ "$asked" -ge 2 ] && [ "$refused" = "$asked" ]; then
		die "all $asked projects answered as gone, empty, refused or blocked: GitHub's or our token's, not theirs: could not check"
	fi
}

# Both sides read our archive's Sources: what our builds are made on.
get "$archive/dists/forky-testing/main/source/Sources" "$work/our-sources"
has_packages "$work/our-sources" "Our archive's Sources"
: >"$work/found"
case $side in debian) watch_debian ;; upstream) watch_upstream ;; esac

sort -u "$work/found" >"$work/report" || die "cannot sort the findings"
cat "$work/report"
echo "# end of report"
[ ! -s "$work/report" ]
