#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Release our packages to the Dodotux APT archive, https://apt.dodotux.org.
# CI builds and tests the packages; signing and uploading happen here, on a machine that holds the
# archive signing subkey (apt/keygen.sh). Neither CI nor the server ever sees the key.
#
# Usage: apt/release.sh <step>, the steps in this order:
#   fetch [run-id]  packages of the green push or manual CI run of the commit dev points at (or of
#                   run-id: a push or manual run on dev's history), whose commit must have main in its
#                   history (main moves forward only) and green lint and apt runs of its own
#   build           add what is new to the aptly repo, snapshot it, publish the snapshot unsigned
#   sign            sign the Release file (InRelease, Release.gpg) with the archive subkey
#   check           in a clean debian:forky container, served as apt.dodotux.org over local http:
#                   install the keyring package, apt update (amd64, arm64, sources) with that key only,
#                   install our packages, prove the pin beats a higher Debian version, remove the keyring
#   upload          rsync the checked tree to the server (asks first): files, then indexes, then Release;
#                   then move main to the commit that tree was built from (a plain push: fast-forward or
#                   nothing), after checking again that it is still on dev, main has not moved aside, and
#                   its lint and apt runs are still green
#   all [run-id]    the five in a row, stopping at the first that refuses; only upload reads what is
#                   typed (echo yes | apt/release.sh all), the others get no input
#
# Branches (CONTRIBUTING.md, "How a change reaches users"): work is pushed to dev, CI builds and tests
# it there, a release takes a green dev commit, and main names the commit of the last finished
# release (upload moves it last: a release that stops before that says how to finish it).
# Channel: suite forky-testing, component main; amd64, arm64 and source. Debug symbols stay out.
# A package whose name, version and architecture are already in the archive is skipped: another
# build of the same version (the weekly CI rebuild) never replaces a published file.
# State: aptly's database, its snapshots and the published tree live in $DODOTUX_APTLY_ROOT
# (default ~/.local/share/dodotux/aptly), outside the repository. That state is the archive: a
# machine without it must not publish. Both guards ask the upload target itself, over the same
# rsync and ssh the upload uses, never the web server in front of it: build goes on with an empty
# state only when the target has no Release, and upload refuses a tree that lacks anything the
# target publishes now, or when the target cannot be asked.
# Needs docker and git; gh for fetch and upload, gpg for sign, rsync and ssh for upload. Installs nothing
# on the host. build (on an empty state) and upload read the target from
# ~/.config/dodotux/release.conf (see below).
set -eu

# DODOTUX_ROOT lets apt/test.sh run this script, or a sabotaged copy, in a throwaway clone whose
# origin is a throwaway remote.
root=${DODOTUX_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
repo=dodotux/dodotux
from=dev
to=main
# The git remote dev and main are read from and main is pushed to: the clone's origin.
remote=origin
suite=forky-testing
# Origin and Label of the signed Release file.
origin=Dodotux
site=https://apt.dodotux.org
key=${DODOTUX_ARCHIVE_KEY:-$root/packages/dodotux-archive-keyring/keyrings/dodotux-archive-keyring.asc}
state=${DODOTUX_APTLY_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/dodotux/aptly}
public=$state/public
# DODOTUX_INCOMING keeps apt/test.sh away from the packages of a real release.
incoming=${DODOTUX_INCOMING:-$root/build/apt/incoming}
ci=$(dirname "$incoming")/ci
# The commit the fetched packages were built from, for upload to move main to.
released=$(dirname "$incoming")/commit
# The image packages/build.sh builds in, plus aptly.
image=${DODOTUX_BUILD_IMAGE:-debian:forky@sha256:f3671d5a279b1ae356c7318ce6cdb84c600c2063d708ee97d3cce607bebfb85a}
tool=dodotux-aptly:$(printf %s "$image" | sha256sum | cut -c1-12)
# Where upload sends the tree: not in this public repository. The file sets upload_to (an rsync
# target, ending in the archive directory and a slash) and upload_ssh (the ssh command for -e).
conf=${XDG_CONFIG_HOME:-$HOME/.config}/dodotux/release.conf

die() { echo "$*" >&2; exit 1; }
# The sha256 of the signed index of this tree: check records it, upload compares.
inrelease_hash() { sha256sum <"$public/dists/$suite/InRelease" | cut -d' ' -f1; }

# The commit a branch of the remote points at now, fetched so that its history is here to check.
tip() {
	git -C "$root" fetch -q "$remote" "refs/heads/$1" || die "cannot fetch $1 from $remote"
	git -C "$root" rev-parse FETCH_HEAD || die "cannot read the commit of $1"
}

load_conf() {
	[ -f "$conf" ] || die "no $conf: it names the upload target (upload_to=, upload_ssh=)"
	upload_to='' upload_ssh=''
	# shellcheck source=/dev/null
	. "$conf"
	[ -n "$upload_to" ] && [ -n "$upload_ssh" ] || die "$conf must set upload_to and upload_ssh"
}

# Does the upload target hold a Release? Sets on_target to yes or no. The target's root is listed,
# filtered down to the Release: the root always exists, so any error (ssh, a refused path, a timeout)
# means the target could not be asked and stops the release. No error text is interpreted: rsync and
# the server's rrsync word a missing file differently.
target_release() {
	errf=$(mktemp "${TMPDIR:-/tmp}/release-ask.XXXXXX")
	listing=$(rsync --list-only -r --include=/dists/ --include="/dists/$suite/" \
		--include="/dists/$suite/Release" --exclude='*' -e "$upload_ssh" "$upload_to" 2>"$errf") && rc=0 || rc=$?
	err=$(head -n 2 "$errf"); rm -f "$errf"
	[ "$rc" = 0 ] || die "cannot ask $upload_to whether a release is there (rsync $rc): $err"
	case $listing in
	*" dists/$suite/Release"*) on_target=yes ;;
	*) on_target=no ;;
	esac
}

# Copy what one CI artifact holds into incoming/: binary packages without debug symbols, and the
# source package from one architecture only (two builds of one source differ in their bytes).
take() { # <dir> <arch of the build>
	for f in "$1"/*.deb; do
		[ -e "$f" ] || continue
		case $f in *-dbgsym_*) continue ;; esac
		case $2 in arm64) case $f in *_arm64.deb) ;; *) continue ;; esac ;; esac
		cp "$f" "$incoming/"
	done
	[ "$2" != arm64 ] || return 0
	for f in "$1"/*.dsc; do
		[ -e "$f" ] || continue
		cp "$f" "$incoming/"
		sed -n '/^Files:/,/^[^ ]/{/^ /p}' "$f" | awk '{ print $3 }' | while read -r s; do
			cp "$1/$s" "$incoming/"
		done
	done
}

# A gh call that hangs is cut off (docs/shell.md 27): by timeout, or gtimeout from coreutils on a Mac,
# in the foreground where it can (GNU), so Ctrl-C still reaches gh; without either the call runs
# unbounded, and green() says so.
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

# A release takes a commit only when its other checks are green too: every push or manual run of
# <workflow> on dev for <commit> must have completed with success, and there must be one. Not the newest
# one: GitHub does not document the order of the list, and a rerun changes a run in place rather than
# adding one. No run, a run still going, a red or cancelled one, or gh failing all refuse: what could
# not be asked never reads as green. Each refusal says what to do.
green() { # <workflow file> <commit> <the commit dev points at>
	[ -n "$limit" ] || echo "no timeout or gtimeout here: asking GitHub without a time limit" >&2
	# shellcheck disable=SC2086 # $limit is empty or a command and its seconds
	g=$($limit gh run list -R "$repo" --workflow "$1" --branch "$from" --commit "$2" --limit 100 \
		--json databaseId,event,status,conclusion -q '[.[] | select(.event == "push" or .event == "workflow_dispatch")]
		| if length == 0 then "none" else ((map(select(.status != "completed" or .conclusion != "success")) | .[0])
		// {status: "completed", conclusion: "success", databaseId: 0})
		| "\(.status)|\(if (.conclusion // "") == "" then "without a conclusion" else .conclusion end)|\(.databaseId)" end') || {
		[ $? != 124 ] || die "GitHub did not answer about the $1 runs of $2 in ${DODOTUX_GH_TIMEOUT:-60} s: try again"
		die "cannot read the $1 runs of $2 from GitHub"
	}
	id=${g##*|}
	case $g in
	"completed|success|"*) ;;
	none)
		if [ "$2" = "$3" ]; then
			die "no $1 run of $2 on $from: GitHub's search can lag a few minutes behind a run; try again, and if none ran (a push with [skip ci]), start one: gh workflow run $1 -R $repo --ref $from"
		fi
		die "no $1 run of $2 on $from: it was not the last commit of its push, or its runs are gone; this commit cannot be released, release a newer one" ;;
	completed\|*)
		end=${g#completed|}
		die "the $1 run $id of $2 is ${end%%|*}: a release takes only a commit whose checks are all green; rerun it (within 30 days of the run): gh run rerun $id -R $repo" ;;
	*\|*\|*) die "the $1 run $id of $2 is still ${g%%|*}: wait for it" ;;
	*) die "cannot read the $1 runs of $2 from GitHub: it answered '$g'" ;;
	esac
}

# The watch (watch.yml, daily) must have run in the last 48 hours: GitHub delays a scheduled run by up
# to a day and drops one now and then, and a watch that stopped would be noticed by nobody. A warning
# only: what is released does not depend on it.
watch_fresh() {
	# shellcheck disable=SC2086 # $limit is empty or a command and its seconds
	last=$($limit gh run list -R "$repo" --workflow watch.yml --limit 1 --json createdAt \
		-q '.[0].createdAt // empty | fromdateiso8601' 2>/dev/null) || last=unknown
	case $last in
	'') echo "warning: the watch (watch.yml) has never run: see gh run list -R $repo --workflow watch.yml" >&2 ;;
	*[!0-9]*) echo "warning: cannot ask GitHub when the watch (watch.yml) last ran: see gh run list -R $repo --workflow watch.yml" >&2 ;;
	*)
		hours=$((($(date +%s) - last) / 3600))
		[ "$hours" -lt 48 ] ||
			echo "warning: the watch (watch.yml) last ran $hours hours ago: GitHub may have dropped its schedule; see gh run list -R $repo --workflow watch.yml" >&2 ;;
	esac
}

fetch() {
	case ${1:-0} in *[!0-9]*) die "a run id is a number, not $1" ;; esac
	sha=$(tip "$from") || exit 1
	run=${1:-$(gh run list -R "$repo" --workflow packages.yml --branch "$from" --commit "$sha" --status success \
		--json databaseId,event -q '[.[] | select(.event == "push" or .event == "workflow_dispatch")][0].databaseId // empty')}
	[ -n "$run" ] || die "no green push or manual packages run for $from ($sha) yet"
	# Only what this repository built from dev: a fork's pull request can be called dev too.
	info=$(gh api "repos/$repo/actions/runs/$run" \
		-q '[.head_repository.full_name, .event, .head_branch, .head_sha, .conclusion, .name, .path] | join(" ")')
	# shellcheck disable=SC2086 # seven words, split on purpose
	set -- $info
	[ "$1" = "$repo" ] || die "run $run was built in $1, not $repo"
	# Push and manual runs of dev only: the watch starts rebuilds on dev as manual runs, and packages.yml
	# has no schedule.
	case $2 in push | workflow_dispatch) ;; *) die "run $run is a $2 run" ;; esac
	[ "$3" = "$from" ] || die "run $run built $3, not $from (a $2 run)"
	[ "${7:-}" = .github/workflows/packages.yml ] || die "run $run is of ${7:-no workflow}, not packages.yml"
	# The newest green run is on dev itself; a run named by hand may be an older dev commit
	# (when the newest one is red or still building), but never one outside dev's history.
	git -C "$root" merge-base --is-ancestor "$4" "$sha" 2>/dev/null ||
		die "run $run built $4, which is not in the history of $from ($sha)"
	[ "$5" = success ] && [ "$6" = packages ] || die "run $run is $6, $5"
	# main names what the archive holds; a release moves it forward, never back or aside.
	now=$(tip "$to") || exit 1
	git -C "$root" merge-base --is-ancestor "$now" "$4" 2>/dev/null ||
		die "run $run built $4, and $to ($now) is not in its history: a release moves $to forward only"
	green lint.yml "$4" "$sha"
	green apt.yml "$4" "$sha"
	watch_fresh
	# New packages void the last check, and the commit of the last fetch: build, sign and check run
	# again before an upload. A fetch refused before this point (a wrong or red run) leaves both as
	# they were; one whose download fails leaves neither.
	rm -f "$released" "$state/checked"
	rm -rf "$ci" "$incoming" && mkdir -p "$incoming"
	gh run download "$run" -R "$repo" -D "$ci" ||
		die "no artifacts for run $run: they expire after 14 days; rerun it (gh run rerun $run -R $repo)"
	for d in "$ci"/*/; do
		a=$(basename "$d")
		take "$d" "${a##*-}"
	done
	printf '%s\n' "$4" >"$released"
	echo "CI run $run, $4:"; ls "$incoming"
}

build() {
	ls "$incoming"/*.deb >/dev/null 2>&1 || die "nothing in build/apt/incoming: run fetch first"
	[ -s "$released" ] || die "no $released: run fetch first"
	# A fetch refused before downloading leaves the last one standing: say which commit this is of.
	echo "building the packages fetched for $(cat "$released")"
	# First of all: a build that stops halfway must not leave an old signature or check standing.
	rm -f "$public/dists/$suite/InRelease" "$public/dists/$suite/Release.gpg" "$state/checked"
	# The commit this tree is built from goes with the tree: upload moves main to it.
	{ mkdir -p "$state" && cp "$released" "$state/commit"; } || die "cannot record the commit in $state"
	if [ ! -f "$state/db/CURRENT" ]; then
		# An empty state may start an archive only where the target has none: no answer must not
		# read as "no release", or upload would wipe what is published.
		load_conf
		target_release
		[ "$on_target" = no ] ||
			die "$state is empty but $upload_to holds a release: publish from the machine that holds the archive state"
	fi
	if ! docker image inspect "$tool" >/dev/null 2>&1; then
		printf 'FROM %s\nRUN apt-get update -qq && apt-get install -y -qq --no-install-recommends aptly >/dev/null && rm -rf /var/lib/apt/lists/*\n' \
			"$image" | docker build -q -t "$tool" - >/dev/null || die "could not build the aptly image $tool"
	fi
	mkdir -p "$state"
	[ -f "$state/aptly.conf" ] ||
		printf '{"rootDir": "/aptly", "architectures": ["amd64", "arm64"], "gpgDisableSign": true, "gpgDisableVerify": true}\n' \
			>"$state/aptly.conf"
	snap=$suite-$(date -u +%Y%m%dT%H%M%SZ)
	docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e SUITE="$suite" -e SNAP="$snap" -e ORIGIN="$origin" \
		-v "$state:/aptly" -v "$incoming:/incoming:ro" -v "$key:/key.asc:ro" "$tool" sh -euc '
		a() { aptly -config=/aptly/aptly.conf "$@"; }
		a repo show "$SUITE" >/dev/null 2>&1 || a repo create -distribution="$SUITE" -component=main "$SUITE"
		# Keys as name_version_arch, sources as name_version_source (-format would print the .dsc architecture).
		have=$(a repo search "$SUITE" 2>/dev/null || true)
		mkdir /tmp/add && cd /incoming
		skip() { if printf "%s\n" "$have" | grep -qxF "$1"; then echo "already published: $1"; else return 1; fi; }
		for f in *.deb; do
			k=$(dpkg-deb -f "$f" Package)_$(dpkg-deb -f "$f" Version)_$(dpkg-deb -f "$f" Architecture)
			skip "$k" || cp "$f" /tmp/add/
		done
		for f in *.dsc; do
			[ -e "$f" ] || continue
			k=$(sed -n "s/^Source: //p" "$f")_$(sed -n "s/^Version: //p" "$f")_source
			skip "$k" && continue
			cp "$f" /tmp/add/
			sed -n "/^Files:/,/^[^ ]/{/^ /p}" "$f" | awk "{ print \$3 }" | while read -r s; do cp "$s" /tmp/add/; done
		done
		# Every package by its Package field, whatever its file is called: none of the old names, and
		# the keyring package carries the archive key this release is signed with (a machine
		# with another key could no longer read the archive). What its source and pin do is tested by
		# check, on a clean machine.
		for f in /tmp/add/*.deb; do
			[ -e "$f" ] || continue
			p=$(dpkg-deb -f "$f" Package)
			case $p in
			dodobian-* | dodo-desktop)
				echo "$(basename "$f") is $p: no package of the old names is added any more" >&2; exit 1 ;;
			dodotux-archive-keyring)
				rm -rf /tmp/kr && dpkg-deb -x "$f" /tmp/kr
				k=/tmp/kr/usr/share/keyrings/dodotux-archive-keyring.asc
				cmp -s "$k" /key.asc ||
					{ echo "$(basename "$f") carries another key than the archive key" >&2; exit 1; } ;;
			esac
		done
		if [ -n "$(ls /tmp/add)" ]; then a repo add "$SUITE" /tmp/add; else echo "nothing new"; fi
		a snapshot create "$SNAP" from repo "$SUITE" >/dev/null
		publish() {
			a publish snapshot -skip-signing -distribution="$SUITE" -component=main \
				-architectures=amd64,arm64,source -origin="$ORIGIN" -label="$ORIGIN" -acquire-by-hash \
				"$SNAP" >/dev/null
		}
		if a publish list -raw | grep -qx ". $SUITE"; then
			# aptly keeps the Origin and Label a suite was first published with. When they are not
			# the ones of this script (the archive was renamed), the suite is published anew from the
			# snapshot: the same package files, a Release that names the archive as it is called now.
			rel=/aptly/public/dists/$SUITE/Release
			if grep -qx "Origin: $ORIGIN" "$rel" && grep -qx "Label: $ORIGIN" "$rel"; then
				a publish switch -skip-signing "$SUITE" "$SNAP" >/dev/null
			else
				echo "the published Release is not of $ORIGIN: publishing $SUITE anew"
				a publish drop -skip-cleanup "$SUITE" >/dev/null
				publish
			fi
		else
			publish
		fi
		echo "published snapshot $SNAP:"
		a snapshot show -with-packages "$SNAP" | sed -n "/^Packages:/,\$p"
	'
	cp "$key" "$public/dodotux-archive-keyring.asc"
	rm -f "$public/dodobian-archive-keyring.asc"
	cat >"$public/README" <<-'EOF'
	Dodotux APT archive. https://github.com/dodotux/dodotux

	Channel: forky-testing (Debian forky), component main, amd64 and arm64. Packages are being
	tested; nothing here is ready for daily use yet.

	The archive is signed with the key in dodotux-archive-keyring.asc. The package
	dodotux-archive-keyring installs that key, the APT source and the pin.
	EOF
	echo "next: apt/release.sh sign"
}

sign() {
	rel=$public/dists/$suite/Release
	[ -f "$rel" ] || die "nothing published: run build first"
	fpr=$(gpg --show-keys --with-colons "$key" | awk -F: '/^fpr/ { print $10; exit }')
	[ -n "$fpr" ] || die "no archive key in $key: run apt/keygen.sh"
	gpg --yes --local-user "$fpr" --digest-algo SHA512 --clearsign -o "${rel%Release}InRelease" "$rel"
	gpg --yes --local-user "$fpr" --digest-algo SHA512 --armor --detach-sign -o "$rel.gpg" "$rel"
	rm -f "$state/checked"
	echo "signed with $fpr; next: apt/release.sh check"
}

check() {
	[ -f "$public/dists/$suite/InRelease" ] || die "not signed: run sign first"
	docker run --rm -v "$public:/repo:ro" -e SUITE="$suite" "$image" sh -euc '
		export DEBIAN_FRONTEND=noninteractive
		apt-get update -qq
		apt-get install -y -qq --no-install-recommends busybox apt-utils >/dev/null
		# The archive under its own name, so the pin (Pin: origin apt.dodotux.org) is the one users get.
		# The old name leads nowhere: a source that still named it fails the update below instead of
		# reaching this tree or the server.
		echo "127.0.0.1 apt.dodotux.org" >>/etc/hosts
		echo "127.0.0.2 apt.dodobian.org" >>/etc/hosts
		busybox httpd -p 127.0.0.1:80 -h /repo
		dpkg --add-architecture arm64
		kr=$(ls /repo/pool/main/d/dodotux-archive-keyring/dodotux-archive-keyring_*.deb | sort -V | tail -n1)
		dpkg -i "$kr" >/dev/null
		# The shipped source, over http instead of https (no certificate here) and with deb-src, so the
		# arm64 and source indexes are fetched and checked against InRelease too.
		src=/etc/apt/sources.list.d/dodotux.sources
		# Edited through the link, so apt reads the shipped symlink and remove takes the link away.
		sed -i --follow-symlinks "s|^URIs: https://|URIs: http://|; s|^Types: deb$|Types: deb deb-src|" "$src"
		[ -L "$src" ] || { echo "$src is not the shipped symlink"; exit 1; }
		echo "--- apt update with the archive key from the keyring package"
		apt-get update --error-on=any 2>&1 | grep -e apt.dodotux.org -e "^[EW]:" || true
		apt-get update -qq --error-on=any
		pk=/repo/dists/$SUITE/main/binary-$(dpkg --print-architecture)/Packages
		awk "/^Package: /{ p = \$2 } /^Version: /{ print p, \$2 }" "$pk" | sort -u >/tmp/ours
		echo "--- install"
		apt-get install -y -qq --no-install-recommends dodo-session dodo-theme >/dev/null
		bad=0
		: >/tmp/checked
		for p in $(cut -d" " -f1 /tmp/ours | sort -u); do
			# Installed ones only: dpkg also knows, as "un" with no version, every package another one
			# names in its relations (Enhances, Breaks…), and dpkg-query answers for those too. One line
			# per instance of the name (another architecture is another instance), the installed one
			# taken: state "ii" (the third mark is dpkg'"'"'s error flag, kept: a broken package is still
			# compared).
			v=$(dpkg-query -W -f="\${db:Status-Abbrev}\${Version}\n" "$p" 2>/dev/null | sed -n "s/^ii.//p") || v=
			[ -n "$v" ] || continue
			echo "$p" >>/tmp/checked
			if grep -qxF "$p $v" /tmp/ours; then echo "ours $p $v"; else echo "NOT OURS: $p $v"; bad=1; fi
		done
		# What check installs itself must have been compared: a check that compared nothing passes nothing.
		for p in dodo-session dodo-theme dodo-atoll; do
			grep -qx "$p" /tmp/checked || { echo "NOT CHECKED: $p, which check installs"; bad=1; }
		done
		[ "$bad" = 0 ]
		echo "--- pin: a higher Debian xfce4-panel must not win, with or without APT::Default-Release"
		ourv=$(dpkg-query -W -f="\${db:Status-Abbrev}\${Version}\n" xfce4-panel | sed -n "s/^ii.//p")
		mkdir -p /tmp/deb/xfce4-panel/DEBIAN /tmp/fake && cd /tmp/fake
		printf "Package: xfce4-panel\nVersion: 99:1-1\nArchitecture: %s\nMaintainer: test <t@t>\nDescription: higher Debian version\n" \
			"$(dpkg --print-architecture)" >/tmp/deb/xfce4-panel/DEBIAN/control
		dpkg-deb -b /tmp/deb/xfce4-panel xfce4-panel.deb >/dev/null
		apt-ftparchive packages . >Packages
		apt-ftparchive -o APT::FTPArchive::Release::Origin=Debian -o APT::FTPArchive::Release::Suite=forky \
			-o APT::FTPArchive::Release::Codename=forky release . >Release
		echo "deb [trusted=yes] file:/tmp/fake ./" >/etc/apt/sources.list.d/fake-debian.list
		apt-get update -qq
		for opt in "" "-o APT::Default-Release=forky"; do
			c=$(apt-cache $opt policy xfce4-panel | sed -n "s/^  Candidate: //p")
			[ "$c" = "$ourv" ] || { echo "pin lost ($opt): candidate $c"; apt-cache $opt policy xfce4-panel; exit 1; }
			echo "pin holds ${opt:-(default)}: $c"
		done
		rm /etc/apt/sources.list.d/fake-debian.list
		echo "--- remove the keyring package: its source and pin go with it, apt update stays clean"
		apt-get remove -y -qq dodotux-archive-keyring >/dev/null
		for f in /etc/apt/sources.list.d/dodotux.sources /etc/apt/preferences.d/dodotux.pref; do
			[ ! -e "$f" ] && [ ! -L "$f" ] || { echo "$f left after remove"; exit 1; }
		done
		apt-get update -qq --error-on=any
		echo "removed cleanly"
	'
	# The hash alone, not the path: upload compares it with the InRelease of its own tree.
	inrelease_hash >"$state/checked"
	echo "checked; next: apt/release.sh upload"
}

# Everything the target publishes now must still be in the tree we send: the indexes we upload
# replace the target's, so a package missing here would vanish for every user. A first upload is
# the one case where the target has no Release.
published_kept() {
	target_release
	if [ "$on_target" = no ]; then echo "$upload_to has no release yet: first upload"; return 0; fi
	tmp=$(mktemp -d) && trap 'rm -rf "$tmp"' EXIT
	for idx in main/binary-amd64/Packages main/binary-arm64/Packages main/source/Sources; do
		rsync -q -e "$upload_ssh" "${upload_to}dists/$suite/$idx" "$tmp/target" ||
			die "cannot fetch $idx from $upload_to: not uploading"
		pairs() { awk '/^Package: /{ p = $2 } /^Version: /{ print p, $2 }' "$1" | sort -u; }
		pairs "$tmp/target" >"$tmp/t"
		pairs "$public/dists/$suite/$idx" >"$tmp/l"
		gone=$(comm -23 "$tmp/t" "$tmp/l")
		[ -z "$gone" ] || die "$idx here lacks what $upload_to publishes now: $(echo "$gone" | tr '\n' ';')"
	done
	echo "everything $upload_to publishes now is still in the tree"
}

upload() {
	h=$(cat "$state/checked" 2>/dev/null) || h=
	if [ -z "$h" ] || [ "$h" != "$(inrelease_hash 2>/dev/null)" ]; then
		die "the signed tree is not checked: run check first"
	fi
	load_conf
	published_kept
	# The commit this tree was built from: main moves to it once the tree is uploaded. A fetch since
	# the build would name other packages, so the two must agree.
	c=$(cat "$state/commit" 2>/dev/null) || die "no $state/commit: run build, sign and check first"
	case $c in '' | *[!0-9a-f]*) die "$state/commit does not hold a commit: run fetch and build again" ;; esac
	[ "$(cat "$released" 2>/dev/null)" = "$c" ] ||
		die "fetched again since the tree was built from $c: run build, sign and check again"
	now=$(tip "$to") || exit 1
	git -C "$root" merge-base --is-ancestor "$now" "$c" 2>/dev/null ||
		die "$to ($now) is no longer in the history of $c: run fetch again"
	tip_from=$(tip "$from") || exit 1
	git -C "$root" merge-base --is-ancestor "$c" "$tip_from" 2>/dev/null ||
		die "$c is no longer on $from ($tip_from): it was rewritten since fetch; nothing uploaded"
	# Again, as fetch did: a check run may have been rerun, and turned red, since.
	green lint.yml "$c" "$tip_from"
	green apt.yml "$c" "$tip_from"
	echo "upload $public/ to $upload_to ($site), then move $to on $remote to $c?"
	printf 'type yes: '
	# No answer at all (end of input) is no yes; an answer without its newline still counts. Emptied
	# first: bash keeps the old value (one from the environment too) when read itself fails.
	answer=
	read -r answer || :
	[ "$answer" = yes ] || die "not uploaded"
	# aptly keeps its own symlinks in by-hash/ (absolute paths inside its container); clients use the
	# hash-named files, which are regular files. Symlinks are left out on purpose, without a warning each.
	r() { rsync -rt --info=nonreg0 --chmod=D755,F644 -e "$upload_ssh" "$@"; }
	d=$public/dists/$suite
	# A client updating in the middle must never get a Release naming a file that is not there yet:
	# package files, then the indexes, then the signed Release last, and only then the deletions.
	half="upload stopped half-way; $to was not moved: run upload again"
	r "$public/pool/" "${upload_to}pool/" || die "$half"
	r --exclude="/$suite/InRelease" --exclude="/$suite/Release" --exclude="/$suite/Release.gpg" \
		"$public/dists/" "${upload_to}dists/" || die "$half"
	r "$d/Release" "$d/Release.gpg" "$d/InRelease" "${upload_to}dists/$suite/" || die "$half"
	r --delete "$public/" "$upload_to" || die "$half"
	echo "uploaded"
	if [ "$now" = "$c" ]; then
		echo "$to on $remote already names $c"
	elif git -C "$root" push -q "$remote" "$c:refs/heads/$to"; then
		echo "$to on $remote moved to $c"
	else
		die "uploaded, but $to was not moved; move it with: git push $remote $c:refs/heads/$to"
	fi
}

# Every step in a row. Line by line, not joined by &&: set -e does not apply inside a function run on
# the left of &&, and a command failing there without die would go on. The answer typed for upload is
# read by upload alone: the steps before it get no input, whatever they run.
all() {
	fetch "$@" </dev/null
	build </dev/null
	sign </dev/null
	check </dev/null
	upload
}

step=${1:-}
[ $# -eq 0 ] || shift
case $step in
fetch | all) "$step" "$@" ;;
build | sign | check | upload) "$step" ;;
*) sed -n '9,23p' "$0" >&2; exit 2 ;;
esac
