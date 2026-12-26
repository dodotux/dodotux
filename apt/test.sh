#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests apt/release.sh and apt/keygen.sh end to end, failure paths first, without secrets, the
# network to GitHub or the real server: the archive key is made by keygen.sh in a throwaway
# keyring, gh is a stub that hands out prepared "CI runs", and the upload target is a local
# directory reached through the same rsync an upload uses.
#
# Usage: apt/test.sh [case...]     every case, or the named ones (fetch watch all build_guards release rename pin oldhost keygen)
# APT_TEST_RELEASE and APT_TEST_KEYGEN run the cases against another copy of a script: that is how a
# new case is proven to fail, once, by breaking its guard in a copy (the result goes in the commit
# message; the broken copies are not kept).
# APT_TEST_KEYRING=<dir> takes the keyring package from a directory where packages/build.sh built it
# (build/dodotux-archive-keyring) instead of building it again: minutes less for each of many copies
# under tools/needles.py. Only for needles of release.sh or of this test, never of the keyring
# package or packages/build.sh, whose change that build would have to show.
# Needs docker, bash, git (this clone's history: HEAD and two parents), gpg, rsync, jq. Installs nothing on the host;
# leaves only build/dodotux-archive-keyring, a normal build of the package; the packages of a real
# release in build/apt/ are never touched.
# SC2015: ok and bad always return 0, so "test && ok || bad" is an if-then-else here.
# SC2016: the single-quoted strings are scripts run inside the container, expanded there.
# shellcheck disable=SC2015,SC2016
set -u
export LC_ALL=C

root=$(cd "$(dirname "$0")/.." && pwd)
image=${DODOTUX_BUILD_IMAGE:-debian:forky@sha256:f3671d5a279b1ae356c7318ce6cdb84c600c2063d708ee97d3cce607bebfb85a}
# The repository whose CI runs a release takes, and the Origin and Label of its Release file.
repo=dodotux/dodotux
origin=Dodotux
suite=forky-testing
work=$(mktemp -d "${TMPDIR:-/tmp}/dodotux-apt-test.XXXXXX")
cleanup() {
	gpgconf --homedir "$work/gnupg" --kill gpg-agent 2>/dev/null
	for d in "$work"/kg-*/gnupg; do [ -d "$d" ] && gpgconf --homedir "$d" --kill gpg-agent 2>/dev/null; done
	rm -rf "$work"
}
trap cleanup EXIT
failures=0

say() { printf '%s\n' "$*"; }
step() { say "== $*"; }
ok() { say "PASS $*"; }
bad() { say "FAIL $*"; failures=$((failures + 1)); }
skipped=
skip() { skipped="$skipped${skipped:+; }$*"; }
in_image() { docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$work:/w" "$image" sh -euc "$1"; }

# Run a command and judge it: <label> <want: pass|fail> <pattern in output> <stdin> <cmd...>
expect() {
	local label=$1 want=$2 pat=$3 input=$4 out rc; shift 4
	out=$(printf '%s\n' "$input" | "$@" 2>&1); rc=$?
	last=$out # what the step said, for a case to read further
	if { [ "$want" = pass ] && [ $rc = 0 ]; } || { [ "$want" = fail ] && [ $rc != 0 ]; }; then
		if printf '%s' "$out" | grep -q -- "$pat"; then ok "$label"; return 0; fi
	fi
	bad "$label (exit $rc): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"
	return 1
}

# ---------------------------------------------------------------- fixtures

fixtures() {
	step "fixtures"
	# The git remote a release fetches dev and main from and pushes main to: a bare clone of this one,
	# never GitHub. dev is HEAD, main one commit behind; reset_remote puts them back.
	dev=$(git -C "$root" rev-parse HEAD) || { say "cannot read HEAD"; exit 2; }
	older=$(git -C "$root" rev-parse HEAD~1 2>/dev/null) || { say "HEAD has no parent here (shallow clone?)"; exit 2; }
	oldest=$(git -C "$root" rev-parse HEAD~2 2>/dev/null) || { say "HEAD~1 has no parent here (shallow clone?)"; exit 2; }
	git clone -q --bare "$root" "$work/remote.git" || { say "cannot make the throwaway remote"; exit 2; }
	# release.sh (or the copy under test) is run by rel() from inside its own clone, whose origin is
	# that remote, with a throwaway HOME and XDG_DATA_HOME and git allowed local paths only: a copy
	# that ignores DODOTUX_ROOT or the state and config variables, or runs git without -C, still
	# finds only the clone, never this repository, the real archive state, the server's
	# release.conf or GitHub.
	git clone -q "$root" "$work/clone" || { say "cannot clone this repository"; exit 2; }
	git -C "$work/clone" remote set-url origin "$work/remote.git"
	cp "$RELEASE" "$work/clone/apt/release.sh" || { say "cannot put $RELEASE into the clone"; exit 2; }
	mkdir -p "$work/home" "$work/xdg-data"
	# A commit that exists but is on no branch the release reads.
	aside=$(GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.org GIT_COMMITTER_NAME=test \
		GIT_COMMITTER_EMAIL=test@example.org git -C "$work/clone" commit-tree -m aside "$older^{tree}") ||
		{ say "cannot make a commit aside"; exit 2; }
	reset_remote
	real_rsync=$(command -v rsync)

	# The archive key, made by keygen.sh itself, and a second key for a keyring that lies.
	for k in main other; do
		kg=$work/kg-$k; mkdir -p "$kg/apt" "$kg/gnupg"; chmod 700 "$kg/gnupg"
		cp "$root/apt/keygen.sh" "$kg/apt/"
		printf 'pinentry-mode loopback\npassphrase test\nbatch\n' >"$kg/gnupg/gpg.conf"
		GNUPGHOME=$kg/gnupg sh "$kg/apt/keygen.sh" "$kg/out" >"$kg/log" 2>&1 ||
			{ say "keygen failed:"; tail -5 "$kg/log"; exit 2; }
	done
	export GNUPGHOME=$work/kg-main/gnupg
	key=$work/kg-main/packages/dodotux-archive-keyring/keyrings/dodotux-archive-keyring.asc
	otherkey=$work/kg-other/packages/dodotux-archive-keyring/keyrings/dodotux-archive-keyring.asc
	export DODOTUX_ARCHIVE_KEY=$key

	# The keyring package as packages/build.sh builds it, with the test key put in its place; or, with
	# APT_TEST_KEYRING, as it was built once already (see the header).
	kb=${APT_TEST_KEYRING:-}
	if [ -z "$kb" ]; then
		sh "$root/packages/build.sh" dodotux-archive-keyring >"$work/keyring-build.log" 2>&1 ||
			{ say "keyring package build failed:"; tail -5 "$work/keyring-build.log"; exit 2; }
		kb=$root/build/dodotux-archive-keyring
	fi
	mkdir -p "$work/kr"
	cp "$kb"/*.deb "$kb"/*.dsc "$kb"/*.tar.xz "$work/kr/" ||
		{ say "no keyring package in $kb"; exit 2; }
	krdeb=$(basename "$work"/kr/dodotux-archive-keyring_*_all.deb)
	[ -f "$work/kr/$krdeb" ] || { say "the keyring build gave no package"; exit 2; }
	cp "$key" "$work/kr/test.asc"; cp "$otherkey" "$work/kr/other.asc"
	in_image '
		cd /w/kr
		repack() { # <package file> <out> <edit>
			rm -rf t && dpkg-deb -R "$1" t && eval "$3" && dpkg-deb --root-owner-group -b t "$2" >/dev/null; }
		deb=$(ls dodotux-archive-keyring_*_all.deb)
		k=t/usr/share/keyrings/dodotux-archive-keyring.asc
		repack "$deb" good.deb "cp test.asc $k"
		repack "$deb" lying.deb "cp other.asc $k"
		# The archive key with a source and a pin of the old address (only the address leading nowhere
		# stops it in check); a package of the old name.
		repack "$deb" oldhost.deb "cp test.asc $k && sed -i s/apt.dodotux.org/apt.dodobian.org/ t/usr/share/dodotux-archive-keyring/dodotux.sources t/usr/share/dodotux-archive-keyring/dodotux.pref"
		repack "$deb" oldname.deb "cp test.asc $k && sed -i s/^Package:.*/Package:\\ dodobian-archive-keyring/ t/DEBIAN/control"
		repack "$deb" olddesk.deb "cp test.asc $k && sed -i s/^Package:.*/Package:\\ dodo-desktop/ t/DEBIAN/control"
		rm -rf t'

	# Stand-ins for our other packages: dodo-atoll for two architectures with a debug package beside it,
	# xfce4-panel, whose name Debian has too (the pin), a session that depends on both, an
	# all-architecture package also left in the arm64 build, which names in Enhances a package of the
	# archive that check does not install (dpkg then knows it, as "un" with no version: check must not
	# take it for installed).
	in_image '
		mk() { # <name> <version> <arch> [depends] [another control line]
			d=/w/pkgs/t; rm -rf $d; mkdir -p $d/DEBIAN /w/pkgs
			printf "Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: test <test@example.org>\nDescription: test stand-in\n" "$1" "$2" "$3" >$d/DEBIAN/control
			[ -z "${4:-}" ] || echo "Depends: $4" >>$d/DEBIAN/control
			[ -z "${5:-}" ] || echo "$5" >>$d/DEBIAN/control
			dpkg-deb --root-owner-group -b $d /w/pkgs/$1_$2_$3.deb >/dev/null; rm -rf $d; }
		mk dodo-atoll 0.0.9-1 amd64; mk dodo-atoll 0.0.9-1 arm64
		mk dodo-atoll-dbgsym 0.0.9-1 amd64
		mk xfce4-panel 4.20.9-2+dodotux3 amd64
		mk dodo-session 0.0.9 all "dodo-atoll, xfce4-panel"; mk dodo-theme 0.0.9 all "" "Enhances: dodo-extra"; mk dodo-extra 0.0.9 all'

	# What gh run download hands out: one directory per artifact, as CI names them.
	art() { # <dir> <artifact name> <files...>
		local d=$1/$2; shift 2; mkdir -p "$d"; cp "$@" "$d/"; }
	# good: the keyring with the archive key. lying: one with another key. oldname, olddesk: the good
	# keyring with a package of an old name beside it, in a file named like another package.
	for set in good lying oldname olddesk; do
		a=$work/art-$set
		art "$a" dodo-atoll-amd64 "$work"/pkgs/dodo-atoll_*_amd64.deb "$work"/pkgs/dodo-atoll-dbgsym_*.deb
		art "$a" dodo-atoll-arm64 "$work"/pkgs/dodo-atoll_*_arm64.deb "$work"/pkgs/dodo-theme_*_all.deb
		art "$a" xfce4-panel-amd64 "$work"/pkgs/xfce4-panel_*_amd64.deb
		art "$a" dodo-session-all "$work"/pkgs/dodo-session_*.deb
		art "$a" dodo-theme-all "$work"/pkgs/dodo-theme_*.deb
		art "$a" dodo-extra-all "$work"/pkgs/dodo-extra_*.deb
		art "$a" dodotux-archive-keyring-all "$work"/kr/*.dsc "$work"/kr/*.tar.xz
		case $set in lying) kr=lying.deb ;; *) kr=good.deb ;; esac
		cp "$work/kr/$kr" "$a/dodotux-archive-keyring-all/$krdeb"
		[ "$set" != oldname ] || cp "$work/kr/oldname.deb" "$a/dodotux-archive-keyring-all/zz-not-a-keyring_0.2.0_all.deb"
		[ "$set" != olddesk ] || cp "$work/kr/olddesk.deb" "$a/dodotux-archive-keyring-all/zz-desk_0.2.0_all.deb"
	done

	# gh: answers from STUB_* only. rsync: logs every call, then does the real thing.
	# The runs of lint.yml and apt.yml are JSON lists, cut down to the fields the caller names in --json,
	# as gh does, and put through its own -q filter with jq; STUB_LINT or STUB_APT set to "gh fails" makes
	# gh fail. Asked about another repository it fails too; about another branch than dev or another
	# commit than the run's (STUB_SHA), GitHub would have no runs. The watch (watch.yml) last ran
	# STUB_WATCH hours ago (1 when unset; "gh fails" fails, "none" has no run). STUB_EAT_STDIN makes
	# gh api, which only fetch calls, read all its input first, as a tool that asks something would.
	mkdir -p "$work/bin"
	cat >"$work/bin/gh" <<-'EOF'
	#!/bin/sh
	case "$1 $2" in
	"run list")
		w= q= b= c= f= R=
		while [ $# -gt 0 ]; do
			case $1 in --workflow) w=$2 ;; -q) q=$2 ;; --branch) b=$2 ;; --commit) c=$2 ;; --json) f=$2 ;; -R) R=$2 ;; esac
			shift
		done
		green='[{"databaseId":3,"event":"push","status":"completed","conclusion":"success"}]'
		if [ "$w" = watch.yml ]; then
			[ "$R" = dodotux/dodotux ] || { echo "gh stub: no runs of $w in '$R'" >&2; exit 1; }
			case ${STUB_WATCH:-1} in
			"gh fails") echo "gh stub: HTTP 502" >&2; exit 1 ;;
			none) list='[]' ;;
			*) list="[{\"createdAt\":\"$(date -u -d "@$(($(date +%s) - ${STUB_WATCH:-1} * 3600 - 60))" +%Y-%m-%dT%H:%M:%SZ)\"}]" ;;
			esac
			printf '%s\n' "$list" | jq -r "$q"; exit
		fi
		case $w in
		lint.yml) list=${STUB_LINT-$green} ;;
		apt.yml) list=${STUB_APT-$green} ;;
		*) echo "$STUB_RUN"; exit 0 ;;
		esac
		[ "$R" = dodotux/dodotux ] || { echo "gh stub: no runs of $w in '$R'" >&2; exit 1; }
		[ "$list" != "gh fails" ] || { echo "gh stub: HTTP 502" >&2; exit 1; }
		[ "$list" != "gh hangs" ] || exec sleep 30
		[ "$b $c" = "dev $STUB_SHA" ] || list='[]'
		printf '%s\n' "$list" | jq -c --arg f "$f" 'map(with_entries(select(.key as $k | $f | split(",") | index($k))))' |
			jq -r "$q" ;;
	"api "*) [ -z "${STUB_EAT_STDIN:-}" ] || cat >/dev/null; echo "$STUB_INFO" ;;
	"run download") shift 2; while [ $# -gt 0 ]; do [ "$1" = -D ] && { mkdir -p "$2"; cp -r "$STUB_ART"/. "$2"/; }; shift; done ;;
	*) echo "gh stub: $*" >&2; exit 1 ;;
	esac
	EOF
	# RSYNC_FAIL_ON makes the call whose arguments contain it fail, as a dropped connection would.
	printf '#!/bin/sh\necho "$*" >>"%s/rsync.log"\ncase "$*" in *"${RSYNC_FAIL_ON:-NEVER}"*) echo "rsync stub: failing" >&2; exit 23 ;; esac\nexec %s "$@"\n' "$work" "$real_rsync" >"$work/bin/rsync"
	chmod +x "$work/bin/gh" "$work/bin/rsync"
	export PATH=$work/bin:$PATH

	# Upload targets: one empty, one that already holds a release, one that cannot be reached.
	conf() { mkdir -p "$work/cfg-$1/dodotux"; printf "upload_to='%s'\nupload_ssh='%s'\n" "$2" "$3" >"$work/cfg-$1/dodotux/release.conf"; }
	mkdir -p "$work/t-held/dists/$suite"; echo "Origin: $origin" >"$work/t-held/dists/$suite/Release"
	conf held "$work/t-held/" ssh
	conf down "nobody@127.0.0.1:apt/" "ssh -p 1 -o ConnectTimeout=3 -o BatchMode=yes"
}

# The throwaway remote: dev at HEAD, main at HEAD~1 (or at <commit>).
reset_remote() {
	git -C "$work/remote.git" update-ref refs/heads/dev "$dev"
	git -C "$work/remote.git" update-ref refs/heads/main "${1:-$older}"
}
remote_main() { git -C "$work/remote.git" rev-parse refs/heads/main; }
# A release.sh run in its own state, with a given target: rel <state> <target conf> <args...>
# REL_SH: the shell it runs under (sh when unset).
rel() {
	local st=$1 cf=$2; shift 2
	(cd "$work/clone" || exit 2
	 env -u SSH_AUTH_SOCK HOME="$work/home" XDG_DATA_HOME="$work/xdg-data" XDG_CONFIG_HOME="$work/cfg-$cf" \
		DODOTUX_ROOT="$work/clone" DODOTUX_INCOMING="$work/incoming" DODOTUX_APTLY_ROOT="$work/st-$st" \
		GIT_ALLOW_PROTOCOL=file "${REL_SH:-sh}" apt/release.sh "$@")
}
run_as() { # <artifact set> <run> <repo event branch sha conclusion name [workflow path]>
	local info=$3
	[ "$(printf '%s' "$info" | wc -w)" -ge 7 ] || info="$info .github/workflows/packages.yml"
	# shellcheck disable=SC2086 # the words of info, split on purpose
	STUB_SHA=$(set -- $info; echo "$4")
	export STUB_ART=$work/art-$1 STUB_RUN=$2 STUB_INFO=$info STUB_SHA; }
fresh_target() { rm -rf "$work/t-$1"; mkdir -p "$work/t-$1"; mkdir -p "$work/cfg-$1/dodotux"
	printf "upload_to='%s/'\nupload_ssh=ssh\n" "$work/t-$1" >"$work/cfg-$1/dodotux/release.conf"; }

# ---------------------------------------------------------------- cases

# Runs of lint.yml or apt.yml as gh lists them: green, red.
gs='{"databaseId":8,"event":"push","status":"completed","conclusion":"success"}'
gr='{"databaseId":9,"event":"push","status":"completed","conclusion":"failure"}'

case_fetch() {
	step "fetch: only this repository's push or manual runs on dev's history, ahead of main, with green lint and apt"
	reset_remote
	run_as good 1 "$repo push dev $dev success packages"
	expect "run of dev" pass "CI run 1" "" rel f held fetch &&
		{ set -- "$work"/incoming/*dbgsym*; [ -e "$1" ] && bad "debug package left out: $1 taken" || ok "debug package left out"
		  set -- "$work"/incoming/dodo-theme_*_all.deb; [ $# = 1 ] && [ -e "$1" ] && ok "all-architecture package taken once" || bad "all-architecture package taken once: $# times"
		  [ "$(cat "$work/commit")" = "$dev" ] && ok "the released commit is recorded" || bad "recorded commit: $(cat "$work/commit" 2>/dev/null)"; }
	run_as good 2 "someone/fork push dev $dev success packages"
	expect "fork run refused" fail "not $repo" "" rel f held fetch 2
	[ "$(cat "$work/commit" 2>/dev/null)" = "$dev" ] && ok "a refused fetch leaves the last fetch as it was" || bad "a refused fetch changed the commit to $(cat "$work/commit" 2>/dev/null)"
	run_as good 3 "$repo pull_request dev $dev success packages"
	expect "pull request run refused" fail "pull_request run" "" rel f held fetch 3
	run_as good 4 "$repo push main $dev success packages"
	expect "push run of main refused" fail "built main, not dev" "" rel f held fetch 4
	run_as good 5 "$repo schedule main $older success packages"
	expect "a scheduled run on main: refused" fail "is a schedule run" "" rel f held fetch 5
	run_as good 6 "$repo schedule dev $dev success packages"
	expect "a scheduled run on dev: refused" fail "is a schedule run" "" rel f held fetch 6
	reset_remote "$oldest"
	run_as good 7 "$repo push dev $older success packages"
	expect "older dev commit by run id" pass "CI run 7" "" rel f held fetch 7
	reset_remote
	run_as good 8 "$repo push dev $aside success packages"
	expect "a commit that exists but is not on dev: refused" fail "not in the history of dev" "" rel f held fetch 8
	run_as good 9 "$repo push dev $dev failure packages"
	expect "red run refused" fail "failure" "" rel f held fetch 9
	run_as good 10 "$repo push dev $dev success packages .github/workflows/other.yml"
	expect "a run of another workflow named packages: refused" fail "not packages.yml" "" rel f held fetch 10
	expect "a run id that is not a number: refused" fail "is a number" "" rel f held fetch "1;x"
	reset_remote "$dev"
	run_as good 11 "$repo push dev $older success packages"
	expect "a commit main is already past: refused" fail "forward only" "" rel f held fetch 11
	reset_remote
	case_gates
}

# A release warns, and goes on, when the watch has not run for 48 hours or GitHub cannot say.
case_watch() {
	step "fetch warns when the watch is late, and releases anyway"
	reset_remote
	run_as good 1 "$repo push dev $dev success packages"
	STUB_WATCH=49 expect "watch 49 hours ago: a warning, fetch goes on" pass "last ran 49 hours ago" "" rel w held fetch
	STUB_WATCH=none expect "watch never ran: a warning, fetch goes on" pass "has never run" "" rel w held fetch
	STUB_WATCH="gh fails" expect "GitHub cannot say: a warning, fetch goes on" pass "cannot ask GitHub when the watch" "" rel w held fetch
	out=$(STUB_WATCH=47 rel w held fetch 2>&1) && case $out in *watch*) bad "watch 47 hours ago: no warning: it warned: $out" ;; *) ok "watch 47 hours ago: no warning" ;; esac ||
		bad "watch 47 hours ago: no warning: fetch failed: $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"
}

# The commit's own lint and apt runs, as gh lists them for it on dev: every one must be green, in
# whatever order they come.
case_gates() {
	step "fetch: every lint and apt run of the commit must be green, and there must be one"
	local s=$gs r=$gr
	run_as good 12 "$repo push dev $dev success packages"
	expect "green lint and apt: taken" pass "CI run 12" "" rel f held fetch 12
	STUB_LINT="[$r]" expect "red lint: refused" fail "lint.yml run 9 of $dev is failure" "" rel f held fetch 12
	[ "$(cat "$work/commit" 2>/dev/null)" = "$dev" ] && [ -n "$(ls -A "$work/incoming")" ] &&
		ok "a refused gate leaves the last fetch as it was" ||
		bad "a refused gate leaves the last fetch as it was: commit $(cat "$work/commit" 2>/dev/null)"
	STUB_LINT="[$r]" expect "red lint: says how to rerun it" fail "gh run rerun 9 -R $repo" "" rel f held fetch 12
	STUB_APT="[$r]" expect "red apt: refused" fail "apt.yml run 9 of $dev is failure" "" rel f held fetch 12
	STUB_LINT='[]' expect "no lint run on dev's tip: refused, says how to start one" fail "gh workflow run lint.yml -R $repo --ref dev" "" rel f held fetch 12
	STUB_APT='[]' expect "no apt run: refused" fail "no apt.yml run of $dev on dev" "" rel f held fetch 12
	STUB_LINT='[{"databaseId":5,"event":"push","status":"in_progress","conclusion":""}]' \
		expect "lint still running: refused" fail "lint.yml run 5 of $dev is still in_progress: wait" "" rel f held fetch 12
	STUB_LINT='[{"databaseId":5,"event":"push","status":"queued","conclusion":""}]' \
		expect "lint queued: refused" fail "lint.yml run 5 of $dev is still queued" "" rel f held fetch 12
	STUB_LINT='[{"databaseId":6,"event":"push","status":"completed","conclusion":"cancelled"}]' \
		expect "lint cancelled: refused" fail "lint.yml run 6 of $dev is cancelled" "" rel f held fetch 12
	STUB_LINT='[{"databaseId":6,"event":"push","status":"completed","conclusion":"timed_out"}]' \
		expect "lint timed out: refused" fail "lint.yml run 6 of $dev is timed_out" "" rel f held fetch 12
	STUB_LINT="[$r,$s]" expect "a red lint run listed before a green one: refused" fail "run 9 of $dev is failure" "" rel f held fetch 12
	STUB_LINT="[$s,$r]" expect "a red lint run listed after a green one: refused" fail "run 9 of $dev is failure" "" rel f held fetch 12
	STUB_LINT="[$s,$s]" expect "two green lint runs: taken" pass "CI run 12" "" rel f held fetch 12
	STUB_LINT='[{"databaseId":4,"event":"pull_request","status":"completed","conclusion":"success"}]' \
		expect "only a pull request's lint run: refused" fail "no lint.yml run of $dev" "" rel f held fetch 12
	STUB_LINT="[{\"databaseId\":4,\"event\":\"pull_request\",\"status\":\"completed\",\"conclusion\":\"failure\"},$s]" \
		expect "a red pull request run beside a green push: taken" pass "CI run 12" "" rel f held fetch 12
	STUB_LINT='[{"databaseId":7,"event":"workflow_dispatch","status":"completed","conclusion":"success"}]' \
		expect "a manual lint run: taken" pass "CI run 12" "" rel f held fetch 12
	STUB_LINT='gh fails' expect "gh cannot be asked: refused" fail "cannot read the lint.yml runs of $dev" "" rel f held fetch 12
	if command -v timeout >/dev/null || command -v gtimeout >/dev/null; then
		started=$(date +%s)
		DODOTUX_GH_TIMEOUT=2 STUB_LINT='gh hangs' expect "gh hangs: refused at the timeout" fail "GitHub did not answer about the lint.yml runs of $dev in 2 s" "" rel f held fetch 12
		took=$(($(date +%s) - started))
		[ "$took" -lt 20 ] && ok "gh hangs: cut off in seconds" || bad "gh hangs: cut off in seconds: took $took s"
	else
		skip "gh hangs: no timeout or gtimeout here"
	fi
	STUB_LINT='[{"databaseId":6,"event":"push","status":"completed","conclusion":""}]' \
		expect "lint completed without a conclusion: refused, saying so" fail "lint.yml run 6 of $dev is without a conclusion" "" rel f held fetch 12
	STUB_APT='gh fails' expect "gh cannot be asked about apt: refused" fail "cannot read the apt.yml runs of $dev" "" rel f held fetch 12
	reset_remote "$oldest"
	run_as good 13 "$repo push dev $older success packages"
	expect "an older dev commit by run id: its own lint and apt asked" pass "CI run 13" "" rel f held fetch 13
	STUB_LINT='[]' expect "no lint run on an older commit: refused, release a newer one" fail "this commit cannot be released, release a newer one" "" rel f held fetch 13
	reset_remote
}

case_build_guards() {
	step "build: an empty state publishes only where the target holds nothing"
	run_as lying 1 "$repo push dev $dev success packages"
	expect "fetch a keyring that lies" pass "CI run 1" "" rel f held fetch || return 1
	fresh_target lie
	expect "keyring carrying another key refused" fail "another key" "" rel lie lie build
	run_as oldname 1 "$repo push dev $dev success packages"
	expect "fetch a package of the old name under another file name" pass "CI run 1" "" rel f held fetch || return 1
	fresh_target oldname
	expect "a package of the old name refused by its Package field" fail "no package of the old names" "" rel oldname oldname build
	run_as olddesk 1 "$repo push dev $dev success packages"
	expect "fetch dodo-desktop under another file name" pass "CI run 1" "" rel f held fetch || return 1
	fresh_target olddesk
	expect "dodo-desktop refused by its Package field" fail "is dodo-desktop: no package of the old names" "" rel olddesk olddesk build
	run_as good 1 "$repo push dev $dev success packages"
	expect "fetch" pass "CI run 1" "" rel f held fetch || return 1
	expect "empty state, target holds a release: refused" fail "holds a release" "" rel e1 held build
	expect "empty state, target unreachable: refused" fail "cannot ask" "" rel e2 down build
}

case_release() {
	step "build, sign, check, upload into an empty target"
	run_as good 1 "$repo push dev $dev success packages"
	expect "fetch" pass "CI run 1" "" rel f held fetch || return 1
	fresh_target a
	expect "build on an empty state, empty target" pass "next: apt/release.sh sign" "" rel a a build || return 1
	expect "sign" pass "signed with" "" rel a a sign || return 1
	expect "check" pass "checked; next" "" rel a a check || return 1
	# It compared what it installed, our versions: the session, the theme, and Atoll and the panel they pull in.
	for want in "ours dodo-session 0.0.9" "ours dodo-theme 0.0.9" "ours dodo-atoll 0.0.9-1" \
		"ours xfce4-panel 4.20.9-2+dodotux3" "pin holds (default): 4.20.9-2+dodotux3"; do
		printf '%s\n' "$last" | grep -qxF "$want" && ok "check reports '$want'" || bad "check reports '$want'"
	done
	# A refused fetch (a typo in the run id, a red run) keeps what was signed and checked.
	run_as good 2 "someone/fork push dev $dev success packages"
	expect "a refused fetch after check" fail "not $repo" "" rel a a fetch 2
	[ -s "$work/st-a/checked" ] && ok "a refused fetch keeps the check" || bad "a refused fetch voided the check"
	run_as good 1 "$repo push dev $dev success packages"
	expect "upload refused when the target cannot be asked" fail "cannot ask" "yes" rel a down upload
	expect "upload answered no sends nothing" fail "not uploaded" "no" rel a a upload
	out=$(rel a a upload </dev/null 2>&1) && bad "upload with no answer at all says not uploaded: it uploaded" ||
		case $out in *"not uploaded"*) ok "upload with no answer at all says not uploaded" ;;
		*) bad "upload with no answer at all says not uploaded: $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')" ;; esac
	# bash keeps a variable's old value when read fails (stdin closed); here the old value is a yes.
	if command -v bash >/dev/null 2>&1; then
		out=$(answer=yes REL_SH=bash rel a a upload <&- 2>&1) && bad "upload under bash, stdin closed, answer=yes around: not uploaded: it uploaded" ||
			case $out in *"not uploaded"*) ok "upload under bash, stdin closed, answer=yes around: not uploaded" ;;
			*) bad "upload under bash, stdin closed, answer=yes around: not uploaded: $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')" ;; esac
	else skip "bash for the stale answer"; fi
	[ -z "$(ls -A "$work/t-a")" ] && ok "target still empty after no" || bad "files sent after no"
	git -C "$work/clone" push -q origin "$aside:refs/heads/aside"
	reset_remote "$aside"
	expect "upload refused when main moved aside since fetch" fail "no longer in the history of $dev" "yes" rel a a upload
	reset_remote "$older"
	git -C "$work/remote.git" update-ref refs/heads/dev "$older"
	expect "upload refused when dev was rewritten since fetch" fail "rewritten since fetch" "yes" rel a a upload
	reset_remote
	printf '%s\n' "$older" >"$work/commit"
	expect "upload refused when fetched again since the build" fail "fetched again since the tree was built" "yes" rel a a upload
	printf '%s\n' "$dev" >"$work/commit"
	STUB_LINT="[$gr]" expect "upload refused when a lint run turned red since fetch" fail "lint.yml run 9 of $dev is failure" "yes" rel a a upload
	STUB_APT="[$gr]" expect "upload refused when an apt run turned red since fetch" fail "apt.yml run 9 of $dev is failure" "yes" rel a a upload
	[ -z "$(ls -A "$work/t-a")" ] && ok "target still empty after those refusals" || bad "files sent although refused"
	RSYNC_FAIL_ON="--exclude=/$suite/InRelease" expect "an upload cut off half-way says main was not moved" fail "half-way; main was not moved" "yes" rel a a upload
	[ "$(remote_main)" = "$older" ] && ok "main not moved by the cut-off upload" || bad "main moved to $(remote_main) by a cut-off upload"

	: >"$work/rsync.log"
	expect "first upload moves main" pass "main on origin moved to $dev" "yes" rel a a upload || return 1
	[ "$(remote_main)" = "$dev" ] && ok "main names the released commit" || bad "main is $(remote_main), not $dev"
	# Order: files, then indexes without the Release files, then the Release files, then deletions.
	awk '/--list-only/ { next } { n++ }
		n && /\/pool\/ /                                   { p = n }
		n && /--exclude=\/'"$suite"'\/InRelease/ && /\/dists\/ / { d = n }
		n && /\/dists\/'"$suite"'\/InRelease/ && !/--exclude/ { r = n }
		n && /--delete/                                     { x = n }
		END { exit !(p && d && r && x && p < d && d < r && r < x) }' "$work/rsync.log" &&
		ok "upload order: pool, indexes, Release, deletions" || bad "upload order: $(tr '\n' '|' <"$work/rsync.log")"
	diff -r --no-dereference "$work/st-a/public" "$work/t-a" 2>&1 | grep -v -e '^Only in .*by-hash' >/dev/null &&
		bad "target differs from the checked tree" || ok "target equals the checked tree"
	expect "second upload of the same tree passes the guard" pass "still in the tree" "yes" rel a a upload
	expect "second upload: main already there" pass "main on origin already names $dev" "yes" rel a a upload
	reset_remote
	# The check names a hash, not a file: a copy of the state with another InRelease is not checked.
	fresh_target x
	rm -rf "$work/st-x" && cp -a "$work/st-a" "$work/st-x"
	echo >>"$work/st-x/public/dists/$suite/InRelease"
	expect "a tree whose InRelease is not the checked one: refused" fail "not checked" "yes" rel x x upload
	fresh_target pr
	rm -rf "$work/st-pr" && cp -a "$work/st-a" "$work/st-pr"
	printf '#!/bin/sh\nexit 1\n' >"$work/remote.git/hooks/pre-receive"; chmod +x "$work/remote.git/hooks/pre-receive"
	expect "an upload whose push of main is refused says how to finish" fail "was not moved; move it with" "yes" rel pr pr upload
	rm -f "$work/remote.git/hooks/pre-receive"
	[ "$(remote_main)" = "$older" ] && ok "main not moved by the refused push" || bad "main moved to $(remote_main)"
	reset_remote "$dev"
	printf '\nPackage: ghost\nVersion: 1\nArchitecture: arm64\n' >>"$work/t-a/dists/$suite/main/binary-arm64/Packages"
	expect "target publishing what the tree lacks: refused" fail "lacks what" "yes" rel a a upload
	grep -q ghost "$work/t-a/dists/$suite/main/binary-arm64/Packages" && ok "target untouched after refusal" || bad "target changed after refusal"
	step "a new build drops the old signature and check before anything else"
	expect "rebuild" pass "nothing new" "" rel a a build
	expect "upload after an unsigned rebuild refused" fail "not checked" "yes" rel a a upload
}

# all: the five steps in one run; the answer reaches upload alone, and a refusal stops the rest.
case_all() {
	step "all: fetch, build, sign, check and upload in one run"
	reset_remote
	run_as good 1 "$repo push dev $dev success packages"
	expect "without a step: the usage names all" fail "all \[run-id\]" "" rel u u
	fresh_target all1
	expect "all answered no uploads nothing" fail "not uploaded" "no" rel all1 all1 all 1
	# After a fetch that took packages (above): a chain that went on past a refused fetch would build
	# and sign what that one left in incoming/ (upload then stops at the same red lint run).
	fresh_target all2
	out=$(printf 'yes\n' | STUB_LINT="[$gr]" rel all2 all2 all 2>&1) && bad "all stops at a refused fetch: it went on" ||
		case $out in
		*"signed with"* | *uploaded*) bad "all stops at a refused fetch: it went on: $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')" ;;
		*"lint.yml run 9 of $dev is failure"*) ok "all stops at a refused fetch" ;;
		*) bad "all stops at a refused fetch: refused for another reason: $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')" ;;
		esac
	# STUB_EAT_STDIN, an input needle: real gh, docker and gpg read no input here; gh api, which only
	# fetch calls, stands for a step that would, and the answer must still reach upload.
	fresh_target all3
	STUB_EAT_STDIN=1 expect "all answered yes releases" pass "main on origin moved to $dev" "yes" rel all3 all3 all 1
	reset_remote
}

# The archive was published as Dodobian before it was renamed: aptly keeps the Origin and Label of
# the first publication, so a build must publish the suite anew, and lose no package doing it.
case_rename() {
	step "a suite published under the old Origin and Label is published anew"
	run_as good 1 "$repo push dev $dev success packages"
	expect "fetch" pass "CI run 1" "" rel f held fetch || return 1
	fresh_target r
	# The state as the old release.sh left it: this script with the old name in its place.
	sed "s/^origin=$origin\$/origin=Dodobian/" "$work/clone/apt/release.sh" >"$work/clone/apt/release-old.sh"
	grep -qx 'origin=Dodobian' "$work/clone/apt/release-old.sh" || { bad "could not make the release.sh of the old name"; return 1; }
	cp "$work/clone/apt/release.sh" "$work/release-new.sh"
	cp "$work/clone/apt/release-old.sh" "$work/clone/apt/release.sh"
	expect "build under the old name" pass "next: apt/release.sh sign" "" rel r r build
	cp "$work/release-new.sh" "$work/clone/apt/release.sh"; rm -f "$work/clone/apt/release-old.sh"
	local rel_file=$work/st-r/public/dists/$suite/Release
	grep -qx 'Origin: Dodobian' "$rel_file" && ok "the old state says Origin: Dodobian" || { bad "the old state has no Origin: Dodobian"; return 1; }
	local before; before=$(awk '/^Package: /{ p = $2 } /^Version: /{ print p, $2 }' "$work/st-r/public/dists/$suite/main/binary-amd64/Packages" | sort -u)
	# A snapshot is named by the second it is made in: the second build must not share one with the first.
	sleep 1
	expect "build after the rename publishes anew" pass "publishing $suite anew" "" rel r r build || return 1
	grep -qx "Origin: $origin" "$rel_file" && grep -qx "Label: $origin" "$rel_file" &&
		ok "Release names $origin" || bad "Release after the rename: $(grep -e '^Origin' -e '^Label' "$rel_file" | tr '\n' ' ')"
	local after; after=$(awk '/^Package: /{ p = $2 } /^Version: /{ print p, $2 }' "$work/st-r/public/dists/$suite/main/binary-amd64/Packages" | sort -u)
	[ -n "$before" ] && [ "$before" = "$after" ] && ok "every package is still published" || bad "packages changed by the rename: before [$before] after [$after]"
	local missing=0 f
	while read -r f; do [ -f "$work/st-r/public/$f" ] || missing=1; done < <(sed -n 's/^Filename: //p' "$work/st-r/public/dists/$suite/main/binary-amd64/Packages")
	[ "$missing" = 0 ] && ok "every published file is in the pool" || bad "a file the index names is not in the pool"
	expect "sign after the rename" pass "signed with" "" rel r r sign || return 1
	expect "check after the rename" pass "checked; next" "" rel r r check
}

case_pin() { # <keyring deb> : a release whose keyring is that package must pass check
	step "check with keyring $1"
	run_as good 1 "$repo push dev $dev success packages"
	expect "fetch" pass "CI run 1" "" rel f held fetch || return 1
	cp "$work/kr/$1" "$work/incoming/$krdeb"
	fresh_target "p$1"
	expect "build with $1" pass "next: apt/release.sh sign" "" rel "p$1" "p$1" build || return 1
	expect "sign with $1" pass "signed with" "" rel "p$1" "p$1" sign || return 1
	expect "check passes with $1" pass "pin holds -o APT::Default-Release" "" rel "p$1" "p$1" check
}

case_oldhost() { # a keyring whose source still names the old host fails check, and reaches nothing
	step "check with a keyring whose source names apt.dodobian.org"
	run_as good 1 "$repo push dev $dev success packages"
	expect "fetch" pass "CI run 1" "" rel f held fetch || return 1
	cp "$work/kr/oldhost.deb" "$work/incoming/$krdeb"
	fresh_target oldhost
	expect "build with the old host in the source" pass "next: apt/release.sh sign" "" rel oldhost oldhost build || return 1
	expect "sign with the old host in the source" pass "signed with" "" rel oldhost oldhost sign || return 1
	expect "check fails on a source of the old host" fail "Unable to connect to apt.dodobian.org" "" rel oldhost oldhost check
}

case_keygen() {
	step "keygen"
	kg=$work/kg-main
	[ "$(gpg --with-colons -K 2>/dev/null | awk -F: '$1 == "sec" { print $15; exit }')" = '#' ] &&
		ok "only the subkey stays in the keyring" || bad "primary secret still in the keyring"
	expect "second run refused" fail "already exists" "" env GNUPGHOME="$kg/gnupg" sh "$KEYGEN" "$work/kg-again"
	# Ctrl-C after the key exists: the gpg stand-in holds at the subkey step.
	local sh
	for sh in bash dash; do
		k=$work/kc-$sh; rm -rf "$k"; mkdir -p "$k/apt" "$k/gnupg" "$k/bin"; chmod 700 "$k/gnupg"
		cp "$KEYGEN" "$k/apt/keygen.sh"
		printf 'pinentry-mode loopback\npassphrase test\nbatch\n' >"$k/gnupg/gpg.conf"
		printf '#!/bin/sh\ncase "$*" in *--quick-add-key*) sleep 60 ;; esac\nexec /usr/bin/gpg "$@"\n' >"$k/bin/gpg"
		chmod +x "$k/bin/gpg"
		# A terminal (-t) so the background job takes Ctrl-C as it would at a prompt.
		docker run --rm -t -v "$k:/k" "$image" sh -c '
			apt-get update -qq >/dev/null && apt-get install -y -qq gnupg >/dev/null 2>&1
			chown -R root /k/gnupg; export GNUPGHOME=/k/gnupg; set -m
			PATH=/k/bin:$PATH '"$sh"' /k/apt/keygen.sh /k/out 2>/k/err & p=$!
			while ! gpg --list-keys "=Dodotux Archive Signing Key" >/dev/null 2>&1; do sleep 0.2; done
			sleep 1; kill -INT -$p; wait $p; echo "exit $?" >>/k/err; chown -R '"$(id -u):$(id -g)"' /k' >/dev/null 2>&1
		if grep -q 'To start over' "$k/err" && grep -q 'exit 130' "$k/err"; then ok "Ctrl-C under $sh says how to start over"
		else bad "Ctrl-C under $sh: $(tail -n 2 "$k/err" 2>/dev/null | tr '\n' ' ')"; fi
	done
}

# ---------------------------------------------------------------- run

RELEASE=${APT_TEST_RELEASE:-$root/apt/release.sh}
KEYGEN=${APT_TEST_KEYGEN:-$root/apt/keygen.sh}
fixtures
if [ $# -eq 0 ]; then set -- fetch watch all build_guards release rename pin oldhost keygen; fi
for c in "$@"; do
	case $c in
	pin) case_pin good.deb ;;
	fetch | watch | all | build_guards | release | rename | oldhost | keygen) "case_$c" ;;
	*) say "no such case: $c"; exit 2 ;;
	esac
done
if [ -n "$skipped" ]; then
	say "SKIPPED (a tool is missing): $skipped"
	[ "${CI:-}" != true ] || bad "cases skipped in CI: $skipped"
fi
say "== $failures failed"
[ "$failures" = 0 ]
