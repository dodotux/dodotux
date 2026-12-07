#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# The watch over what we carry: what moved outside this repository that a package of ours has to
# follow. It changes nothing; it reports. .github/workflows/watch.yml runs it every day and turns its
# lines into issues (packages/watch-issues.sh).
#
# Usage: packages/watch.sh
# Prints one line per finding, "<kind> <package> <ours> <theirs>":
#   rebuild        a Debian package we rebuild with our patches (packages/<p>/series) has a newer
#                  version in Debian forky than the one the build in our archive is made on. ours and
#                  theirs are Debian versions. The pin keeps users on our build until it is rebuilt.
#   debian         Debian forky's version of such a package differs from ours in another way: it is
#                  older, or gone from forky (theirs "none"), or ours was never released (ours "none").
#   upstream       a project has a newer release than the one we build: packages/<p>/upstream, a
#                  component of packages/<p>/components (package "<p>:<component>"), or, for a Debian
#                  package we rebuild, the GitHub repository its packages/<p>/watch names
#                  ("github <owner>/<repo>"). ours and theirs are release tags, compared without a
#                  leading "v"; for a rebuild, ours is the upstream part of its Debian version.
#   uninstallable  the newest version of a binary package that our archive publishes for a package of
#                  this tree cannot be installed on Debian forky as it is now (dose-debcheck, amd64 and
#                  arm64): something it depends on moved on in Debian (a library renamed, Debian's
#                  own packages rebuilt). ours is its version, theirs "<binary>:<architecture>".
# Exit: 0 nothing found, 1 found (the lines above), 2 could not check (and prints no finding).
# Needs curl, xz, jq, dpkg and docker: dose-debcheck runs in the image packages/build.sh builds in.
# The operator's settings, for tests: DODOTUX_WATCH_DEBIAN (a Debian mirror), DODOTUX_WATCH_ARCHIVE
# (our archive), DODOTUX_WATCH_GITHUB (the GitHub API) are base URLs, file:// works;
# DODOTUX_WATCH_IMAGE replaces the build image. GITHUB_TOKEN, when set, goes to the GitHub API only,
# from a file, never on a command line.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "watch: $*" >&2; exit 2; }
for t in curl xz jq dpkg docker; do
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

get() { # <url> <file>
	curl -fsSL --retry 2 --max-time 300 -o "$2" "$1" || die "could not fetch $1"
}
# <file> <what>: an index that gave no package at all is not an answer.
has_packages() {
	n=$(grep -c '^Package: ' "$1") && rc=0 || rc=$?
	[ "$rc" -le 1 ] || die "could not read $2"
	[ "$n" -gt 0 ] || die "$2 lists no package: checked nothing"
}
: >"$work/auth"
if [ -n "${GITHUB_TOKEN:-}" ]; then
	printf 'Authorization: Bearer %s\n' "$GITHUB_TOKEN" >"$work/auth"
fi
chmod 600 "$work/auth"
latest() { # <owner/repo>: the tag of its latest release (not a pre-release)
	curl -fsSL --retry 2 --max-time 60 -H @"$work/auth" -H 'Accept: application/vnd.github+json' \
		-o "$work/release" "$github/repos/$1/releases/latest" || die "could not ask $github for the latest release of $1"
	tag=$(jq -r '.tag_name // empty' "$work/release") || die "the latest release of $1 is not JSON"
	safe "$tag" || die "the latest release of $1 has the tag '$tag': refused"
	printf '%s\n' "$tag"
}
# "<owner>/<repo>" as GitHub spells them: two names, neither empty nor starting with a dot.
repo_ok() { case $1 in */*/* | /* | */ | .* | */.* | *[!A-Za-z0-9._/-]*) return 1 ;; */*) return 0 ;; *) return 1 ;; esac; }
# <url>: "<owner/repo> <tag>" of a GitHub release tarball, the only kind of URL this watch can follow.
from_url() {
	case $1 in https://github.com/*/*/archive/refs/tags/*.tar.gz | https://github.com/*/*/archive/refs/tags/*.tar.xz) ;;
	*) return 1 ;;
	esac
	rest=${1#https://github.com/}
	repo=${rest%%/archive/*}
	tag=${rest#*/archive/refs/tags/}
	tag=${tag%.tar.*}
	repo_ok "$repo" && safe "$tag" || return 1
	printf '%s %s\n' "$repo" "$tag"
}

# <index> <package>: the Version of every stanza of that Package.
versions() { awk -v p="$2" '/^$/ { x = 0 } /^Package: / { x = ($2 == p) } x && /^Version: / { print $2 }' "$1"; }
# The highest of the versions on stdin, or nothing.
highest() {
	m=
	while IFS= read -r v; do
		safe "$v" || die "an index gives the version '$v': refused"
		if [ -z "$m" ] || dpkg --compare-versions "$v" gt "$m"; then m=$v; fi
	done
	printf '%s\n' "$m"
}

# The packages of this tree and their kind, told apart as packages/build.sh tells them.
for d in "$root"/packages/*/; do
	[ -d "$d" ] || continue
	p=$(basename "$d")
	safe "$p" || die "packages/$p: a name the watch cannot use"
	if [ -f "$d/components" ]; then k=components
	elif [ -f "$d/upstream" ]; then k=upstream
	elif [ -d "$d/debian" ]; then k=own
	elif [ -f "$d/series" ]; then k=patched
	else continue
	fi
	echo "$p $k"
done >"$work/tree"
[ -s "$work/tree" ] || die "found no package in $root/packages"

get "$debian/dists/forky/main/source/Sources.xz" "$work/debian-sources.xz"
xz -dc "$work/debian-sources.xz" >"$work/debian-sources" || die "could not unpack Debian's Sources"
has_packages "$work/debian-sources" "Debian's Sources"
get "$archive/dists/forky-testing/main/source/Sources" "$work/our-sources"
has_packages "$work/our-sources" "Our archive's Sources"
for a in amd64 arm64; do
	get "$debian/dists/forky/main/binary-$a/Packages.xz" "$work/debian-$a.xz"
	xz -dc "$work/debian-$a.xz" >"$work/debian-$a" || die "could not unpack Debian's $a Packages"
	has_packages "$work/debian-$a" "Debian's $a Packages"
	get "$archive/dists/forky-testing/main/binary-$a/Packages" "$work/our-$a"
	has_packages "$work/our-$a" "Our archive's $a Packages"
done

# Debian rebuilds: the newest build in our archive against Debian forky's version. For a rebuild whose
# upstream we follow ahead of Debian (packages/<p>/watch), note the upstream part of what ours is on.
: >"$work/found"
: >"$work/upstreams"
while read -r p k; do
	[ "$k" = patched ] || continue
	versions "$work/debian-sources" "$p" >"$work/v" || die "could not read Debian's Sources"
	theirs=$(highest <"$work/v") || exit 2
	versions "$work/our-sources" "$p" >"$work/v" || die "could not read our Sources"
	built=$(highest <"$work/v") || exit 2
	case $built in
	'') ours=none ;;
	*+dodotux[0-9]*) ours=${built%+dodotux*} ;;
	*) die "our archive's newest $p is $built, not a rebuild (+dodotux<N>)" ;;
	esac
	if [ -f "$root/packages/$p/watch" ] && [ "$ours" != none ]; then
		up=${ours#*:}
		echo "$p ${up%-*}" >>"$work/upstreams"
	fi
	[ -n "$theirs" ] || theirs=none
	[ "$theirs" != "$ours" ] || continue
	if [ "$ours" != none ] && [ "$theirs" != none ] && dpkg --compare-versions "$theirs" gt "$ours"; then
		echo "rebuild $p $ours $theirs"
	else
		echo "debian $p $ours $theirs"
	fi >>"$work/found"
done <"$work/tree"

# Upstream releases: what we build against the latest release of each project.
newer() { # <package> <owner/repo> <our tag>
	theirs=$(latest "$2") || exit 2
	[ "${theirs#v}" = "${3#v}" ] || echo "upstream $1 $3 $theirs" >>"$work/found"
}
while read -r p k; do
	case $k in
	upstream)
		url=$(sed -n 's/^url //p' "$root/packages/$p/upstream")
		r=$(from_url "$url") || die "packages/$p/upstream: '$url' is not a GitHub release tarball: cannot watch it"
		newer "$p" "${r% *}" "${r#* }"
		;;
	components)
		while read -r name _ url _; do
			case $name in '' | '#'*) continue ;; esac
			r=$(from_url "$url") || die "packages/$p/components: '$url' is not a GitHub release tarball: cannot watch it"
			newer "$p:$name" "${r% *}" "${r#* }"
		done <"$root/packages/$p/components"
		;;
	patched)
		[ -f "$root/packages/$p/watch" ] || continue
		repo=$(sed -n 's/^github //p' "$root/packages/$p/watch")
		repo_ok "$repo" || die "packages/$p/watch: needs one line 'github <owner>/<repo>'"
		up=$(awk -v p="$p" '$1 == p { print $2 }' "$work/upstreams") || die "cannot read $work/upstreams"
		[ -n "$up" ] || continue
		newer "$p" "$repo" "$up"
		;;
	esac
done <"$work/tree"

# Installability: the newest version of every binary package of this tree's packages in our archive,
# against Debian forky. Packages of names no longer built (the old names, frozen) are left out.
cut -d' ' -f1 "$work/tree" | tr '\n' ' ' >"$work/names"
for a in amd64 arm64; do
	awk -v list="$(cat "$work/names")" -v map="$work/map-$a" '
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
# shellcheck disable=SC2016 # the script runs in the container; $1 is its own argument
docker run --rm -v "$work:$work:ro" "$image" sh -euc '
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
	if ! safe "$b" || ! safe "$v" || ! safe "$a"; then die "dose-debcheck reports '$b $v $a': refused"; fi
	s=$(awk -v b="$b" -v v="$v" '$1 == b && $2 == v { print $3; exit }' "$work/map-$a") || s=
	[ -n "$s" ] || die "dose-debcheck reports $b $v ($a), which our archive does not publish for this tree"
	echo "uninstallable $s $v $b:$a" >>"$work/found"
done <"$work/broken"

sort -u "$work/found" >"$work/report"
cat "$work/report"
[ ! -s "$work/report" ]
