#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests packages/watch.sh, packages/watch-issues.sh and packages/watch-build.sh without the network.
# watch.sh runs as a copy in a throwaway root (it finds its root from where it lies) with a tree of
# five small packages, one of each kind; a Debian mirror and our archive are files it reads through
# file:// URLs, and the GitHub API is a small local HTTP server over files (a file "<path>.status" makes
# it answer that status instead: its first line the status, then header lines, then "--" and a body;
# every path asked is written to $work/requests). Each case changes one thing in those files and checks the lines and the
# exit code. dose-debcheck runs for real, in an image built here once from the build image with
# dose-distcheck added (tag dodotux-watch-test, kept for the next run).
# watch-issues.sh runs against a fake gh that logs what it is asked and answers from a file.
#
# Usage: packages/test-watch.sh   exit 0 when every case behaves, 1 otherwise, 2 could not test
# Needs docker, curl, xz, jq, dpkg, python3.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
for t in docker curl xz jq dpkg python3; do
	command -v "$t" >/dev/null || { echo "test-watch: $t is missing: tested nothing" >&2; exit 2; }
done
work=$(mktemp -d "${TMPDIR:-/tmp}/test-watch.XXXXXX")
trap '[ -z "${server:-}" ] || kill "$server" 2>/dev/null; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }

# shellcheck disable=SC2016 # a literal ${ in build.sh is what is matched
base=$(sed -n 's/^image=\${DODOTUX_BUILD_IMAGE:-\(.*\)}$/\1/p' "$root/packages/build.sh")
[ -n "$base" ] || { echo "test-watch: no build image in packages/build.sh: tested nothing" >&2; exit 2; }
printf 'FROM %s\nRUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends dose-distcheck >/dev/null && rm -rf /var/lib/apt/lists/*\n' \
	"$base" >"$work/Dockerfile"
docker build -q -t dodotux-watch-test "$work" >"$work/build.log" 2>&1 ||
	{ tail -n 20 "$work/build.log" >&2; echo "test-watch: could not build the dose image: tested nothing" >&2; exit 2; }

# --- watch.sh
# The GitHub API: files under $work/github, a 404 for a missing one, any status a .status file names.
cat >"$work/serve.py" <<'EOF2'
import http.server, os, sys
root = sys.argv[1]
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=root, **k)
    def log_message(self, *a):
        pass
    def do_GET(self):
        status = os.path.join(root, self.path.lstrip('/') + '.status')
        with open(sys.argv[3], 'a') as log:
            log.write(self.path + '\n')
        if os.path.isfile(status):
            # The first line is the status, then "Header: value" lines, then "--" and the body.
            head, _, body = open(status).read().partition('--\n')
            lines = head.splitlines()
            self.send_response(int(lines[0]))
            for h in lines[1:]:
                k, _, v = h.partition(':')
                self.send_header(k.strip(), v.strip())
            self.end_headers()
            self.wfile.write(body.encode())
            return
        super().do_GET()
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
with open(sys.argv[2], 'w') as f:
    f.write(str(server.server_address[1]))
server.serve_forever()
EOF2
mkdir -p "$work/github"
python3 -I "$work/serve.py" "$work/github" "$work/port.tmp" "$work/requests" &
server=$!
n=0
until [ -s "$work/port.tmp" ]; do
	n=$((n + 1))
	[ "$n" -le 100 ] || { echo "test-watch: the local API server did not start: tested nothing" >&2; exit 2; }
	sleep 0.1
done
port=$(cat "$work/port.tmp")
case $port in '' | *[!0-9]*) echo "test-watch: the local API server gave no port: tested nothing" >&2; exit 2 ;; esac
r=$work/root
mkdir -p "$r/packages"
cp "$root/packages/watch.sh" "$root/packages/build.sh" "$r/packages/"
mk() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" >"$1"; }
mk "$r/packages/pat/series" "a.patch"
mk "$r/packages/pat/watch" "github up/pat"
mk "$r/packages/plain/series" "b.patch"
mk "$r/packages/own/debian/changelog" "own (1.0) unstable; urgency=medium"
mk "$r/packages/up/upstream" "url https://github.com/up/up/archive/refs/tags/v1.0.tar.gz
sha256 0000000000000000000000000000000000000000000000000000000000000000"
mk "$r/packages/up/debian/changelog" "up (1.0-0dodotux1) unstable; urgency=medium"
mk "$r/packages/comp/components" "# name version url sha256
kora 1.0 https://github.com/c/kora/archive/refs/tags/v1.0.tar.gz 0000000000000000000000000000000000000000000000000000000000000000"
mk "$r/packages/comp/debian/changelog" "comp (1.0-1) unstable; urgency=medium"
# A package of the files of a release, one per architecture.
rel_binary="# arch url sha256
amd64 https://github.com/r/rel/releases/download/v1.0/rel-x86_64 0000000000000000000000000000000000000000000000000000000000000000
arm64 https://github.com/r/rel/releases/download/v1.0/rel-aarch64 1111111111111111111111111111111111111111111111111111111111111111"
mk "$r/packages/rel/binary" "$rel_binary"
mk "$r/packages/rel/debian/changelog" "rel (1.0-0dodotux1) unstable; urgency=medium"
# A project with no release marked latest, followed by its version tags, and a component raised with it.
mk "$r/packages/gho/components" "gho 1.0 https://example.org/gho-1.0.tar.gz 0000000000000000000000000000000000000000000000000000000000000000
zx 0.1 https://example.org/zx-0.1.tar.xz 0000000000000000000000000000000000000000000000000000000000000000"
gho_watch="# follow the tags, not releases
tags gho g/gho v

with zx gho"
mk "$r/packages/gho/watch" "$gho_watch"
mk "$r/packages/gho/debian/changelog" "gho (1.0-1) unstable; urgency=medium"
mkdir -p "$r/packages/not-a-package"

stanza() { printf 'Package: %s\nVersion: %s\n' "$1" "$2"; shift 2; for f in "$@"; do printf '%s\n' "$f"; done; echo; }
# The state where everything matches: our newest pat is on Debian's 1.0-1, an older one of pat and a
# package of an old name (no directory here) cannot be installed, and neither counts. Each index lists
# two versions of pat, in opposite orders (Debian newest first, ours oldest first), and our archive also
# holds a build of the old suffix (+dodobian), which sorts below +dodotux: only the newest may count.
reset() {
	rm -rf "$work/debian" "$work/archive" "$work/github"
	d=$work/debian/dists/forky/main
	o=$work/archive/dists/forky-testing/main
	mkdir -p "$d/source" "$d/binary-amd64" "$d/binary-arm64" "$o/source" "$o/binary-amd64" "$o/binary-arm64"
	{ stanza pat 1.0-1; stanza pat 0.9-1; stanza plain 2.0-1; stanza other 3.0-1; } >"$work/d-src"
	for a in amd64 arm64; do
		{ stanza libc6 1 "Architecture: $a"; stanza libfoo1 1.0 "Architecture: $a" "Depends: libc6"; } >"$work/d-$a"
		{
			stanza pat 1.0-1+dodotux2 "Architecture: $a" "Depends: libfoo1"
			stanza pat 1.0-1+dodotux1 "Architecture: $a" "Depends: libgone1"
			stanza own-bin 1.0 "Source: own" "Architecture: all" "Depends: pat (>= 1.0-1+dodotux2)"
			stanza plain 2.0-1+dodotux1 "Architecture: $a" "Depends: libc6"
			stanza libplain0 2.0-1+dodotux1 "Source: plain (2.0-1+dodotux1)" "Architecture: $a"
			stanza up 1.0-0dodotux1 "Architecture: all"
			stanza comp 1.0-1 "Architecture: all"
			stanza rel 1.0-0dodotux1 "Architecture: $a"
			stanza oldname 0.1 "Architecture: all" "Depends: libgone1"
		} >"$work/o-$a"
	done
	{ stanza pat 0.9-1+dodotux1; stanza pat 1.0-1+dodobian9; stanza pat 1.0-1+dodotux2; stanza plain 2.0-1+dodotux1; stanza own 1.0
		stanza up 1.0-0dodotux1; stanza comp 1.0-1; stanza rel 1.0-0dodotux1; stanza oldname 0.1; } >"$work/o-src"
	tag up/pat 1.0
	tag up/up v1.0
	tag c/kora v1.0
	tag r/rel v1.0
	refs g/gho v0.9 v1.0 tip vt-1.2
	# What "github ../pat" would reach if the name were not refused: an answer, so only the refusal
	# stands between that watch file and a result.
	mkdir -p "$work/github/pat/releases"
	printf '{"tag_name": "1.0"}\n' >"$work/github/pat/releases/latest"
}
# <owner/repo> <tag>...: its tags starting with v, as git/matching-refs/tags/v lists them (in the order given).
refs() {
	x=$1; shift
	mkdir -p "$work/github/repos/$x/git/matching-refs/tags"
	for t in "$@"; do printf '{"ref": "refs/tags/%s", "object": {"type": "commit"}}\n' "$t"; done |
		jq -s 'map(select(.ref | startswith("refs/tags/v")))' >"$work/github/repos/$x/git/matching-refs/tags/v"
}
tag() { mkdir -p "$work/github/repos/$1/releases"; printf '{"tag_name": "%s", "prerelease": false}\n' "$2" >"$work/github/repos/$1/releases/latest"; }
publish() {
	xz -c "$work/d-src" >"$d/source/Sources.xz"
	cp "$work/o-src" "$o/source/Sources"
	for a in amd64 arm64; do
		xz -c "$work/d-$a" >"$d/binary-$a/Packages.xz"
		cp "$work/o-$a" "$o/binary-$a/Packages"
	done
}
# <label> <side> <want exit> <want lines, newline-separated, or empty>; a report (exit 0 or 1) ends
# with its end line, a refusal (exit 2) prints nothing.
check() {
	publish
	[ -z "${gone:-}" ] || rm "$gone"
	: >"$work/requests"
	DODOTUX_WATCH_DEBIAN=file://$work/debian DODOTUX_WATCH_ARCHIVE=file://$work/archive \
		DODOTUX_WATCH_GITHUB=${api:-http://127.0.0.1:$port} DODOTUX_WATCH_IMAGE=${image:-dodotux-watch-test} \
		TMPDIR=$work "$r/packages/watch.sh" ${2:+"$2"} >"$work/out" 2>"$work/err" && rc=0 || rc=$?
	want=
	[ "$3" = 2 ] || want="${4:+$4
}# end of report"
	if [ "$rc" = "$3" ] && [ "$(cat "$work/out")" = "$want" ] &&
		{ [ -z "${errwant:-}" ] || grep -qF -- "$errwant" "$work/err"; }; then ok "$1"
	else bad "$1: exit $rc (want $3), lines: $(tr '\n' '|' <"$work/out") err: $(tail -n 2 "$work/err" | tr '\n' ' ')"; fi
	[ -n "${keep:-}" ] || reset
}
# <file> <sed program>: change one fixture.
ed_() { sed "$2" "$1" >"$1.new" && mv "$1.new" "$1"; }

echo "== watch.sh"
reset
check "debian: everything matches (old versions and old names do not count)" debian 0 ""
check "upstream: everything matches" upstream 0 ""
check "no side: refused" "" 2 ""
check "a side of another name: refused" both 2 ""
ed_ "$work/d-src" 's/^Version: 1.0-1$/Version: 1.0-2/'
check "a new Debian revision: rebuild" debian 1 "rebuild pat 1.0-1 1.0-2"
ed_ "$work/d-src" 's/^Version: 1.0-1$/Version: 0.9-1/'
check "an older version in Debian: debian, not rebuild" debian 1 "debian pat 1.0-1 0.9-1"
ed_ "$work/d-src" 's/^Package: plain$/Package: plainer/'
check "gone from Debian: debian ... none" debian 1 "debian plain 2.0-1 none"
ed_ "$work/o-src" 's/^Package: plain$/Package: plainer/'
check "never released by us: debian none ..." debian 1 "debian plain none 2.0-1"
ed_ "$work/d-src" 's/^Version: 2.0-1$/Version: 2.0-1\nExtra-Source-Only: yes/'
check "kept only as Extra-Source-Only: gone from Debian" debian 1 "debian plain 2.0-1 none"
ed_ "$work/o-src" 's/^Version: 2.0-1+dodotux1$/Version: 2.0-1+dodobian1/'
check "a rebuild still under the old suffix (+dodobian) is ours" debian 0 ""
for a in amd64 arm64; do ed_ "$work/d-$a" 's/^Package: libfoo1$/Package: libfoo2/'; done
check "a library gone from Debian: what needs it cannot be installed, on each architecture" debian 1 "uninstallable own 1.0 own-bin:amd64
uninstallable own 1.0 own-bin:arm64
uninstallable pat 1.0-1+dodotux2 pat:amd64
uninstallable pat 1.0-1+dodotux2 pat:arm64"
ed_ "$work/d-arm64" 's/^Package: libfoo1$/Package: libfoo2/'
check "gone on arm64 only: arm64 only" debian 1 "uninstallable own 1.0 own-bin:arm64
uninstallable pat 1.0-1+dodotux2 pat:arm64"
ed_ "$work/o-amd64" 's/^Package: libplain0$/Package: libplain0\nDepends: libgone1/'
check "a binary named by Source with a version in brackets is ours" debian 1 "uninstallable plain 2.0-1+dodotux1 libplain0:amd64"
# Never released by us, so no dpkg comparison stands between Debian's version and the report.
ed_ "$work/o-src" 's/^Package: plain$/Package: plainer/'
ed_ "$work/d-src" 's/^Version: 2.0-1$/Version: 2.0-1;x/'
check "a version with a stray character: refused" debian 2 ""
ed_ "$work/d-src" 's/^Version: 2.0-1$/Version: 2.0-/'
check "Debian's version of bad syntax, against ours: could not check" debian 2 ""
ed_ "$work/d-src" 's/^Version: 0.9-1$/Version: 0.9-/'
check "a version of bad syntax among others in an index: could not check" debian 2 ""
printf '' >"$work/d-arm64"
check "an empty index: could not check" debian 2 ""
gone=$work/archive/dists/forky-testing/main/binary-arm64/Packages
check "a missing index: could not check" debian 2 ""
gone=
ed_ "$work/o-src" 's/^Version: 1.0-1+dodotux2$/Version: 1.0-2/'
check "our newest rebuild without +dodotux: refused" debian 2 ""
image=dodotux-watch-test-none:absent
check "no dose-debcheck: could not check" debian 2 ""
image=
tag up/up v1.1
check "a new release of an upstream tarball" upstream 1 "upstream up v1.0 v1.1"
tag c/kora v2.0
check "a new release of a component" upstream 1 "upstream comp:kora v1.0 v2.0"
tag r/rel v1.1
check "a new release of the files of a binary package" upstream 1 "upstream rel v1.0 v1.1"
# An upstream and a component given as a file attached to a release (as Chamarel's packages take it),
# not as the archive of a tag.
mk "$r/packages/up/upstream" "url https://github.com/up/up/releases/download/v1.0/up-1.0.tar.gz
sha256 0000000000000000000000000000000000000000000000000000000000000000"
tag up/up v1.1
check "a new release of an upstream taken as a release file" upstream 1 "upstream up v1.0 v1.1"
mk "$r/packages/up/upstream" "url https://github.com/up/up/archive/refs/tags/v1.0.tar.gz
sha256 0000000000000000000000000000000000000000000000000000000000000000"
mk "$r/packages/comp/components" "# name version url sha256
kora 1.0 https://github.com/c/kora/releases/download/v1.0/kora-1.0.tar.gz 0000000000000000000000000000000000000000000000000000000000000000"
tag c/kora v2.0
check "a new release of a component taken as a release file" upstream 1 "upstream comp:kora v1.0 v2.0"
mk "$r/packages/comp/components" "# name version url sha256
kora 1.0 https://github.com/c/kora/archive/refs/tags/v1.0.tar.gz 0000000000000000000000000000000000000000000000000000000000000000"
mk "$r/packages/rel/binary" "$(printf '%s\n' "$rel_binary" | sed '/^arm64/s,/v1\.0/,/v0.9/,')"
check "binary: lines of two tags: refused" upstream 2 ""
mk "$r/packages/rel/binary" "$(printf '%s\n' "$rel_binary" | sed '/^arm64/s,/r/rel/,/r/other/,')"
check "binary: lines of two repositories: refused" upstream 2 ""
mk "$r/packages/rel/binary" "$(printf '%s\n' "$rel_binary" | sed '/^arm64/s,https://github.com/r/rel/releases/download,https://example.org,')"
check "binary: a file not attached to a GitHub release: refused" upstream 2 ""
mk "$r/packages/rel/binary" "$(printf '%s\n' "$rel_binary" | sed '/^arm64/s,/v1\.0/,/v1.0/sub/,')"
check "binary: more than a tag and a file name in the path: refused" upstream 2 ""
mk "$r/packages/rel/binary" "$(printf '%s\n' "$rel_binary" | sed '/^arm64/s,/rel-aarch64 ,/ ,')"
check "binary: a release path with an empty file name: refused" upstream 2 ""
printf '%s' "$(printf '%s\n' "$rel_binary" | sed '/^arm64/s,/v1\.0/,/v0.9/,')" >"$r/packages/rel/binary"
check "binary: a last line without its newline is read: two tags refused" upstream 2 ""
mk "$r/packages/rel/binary" "# no file"
check "binary: no file listed: refused" upstream 2 ""
mk "$r/packages/rel/binary" "$rel_binary"
tag up/pat 1.1
check "a new upstream release of a rebuild we follow" upstream 1 "upstream pat 1.0 1.1"
tag up/pat v1.0
check "a leading v is no difference" upstream 0 ""
tag up/pat 0.9
check "an older release marked latest (a second branch): nothing" upstream 0 ""
ed_ "$work/o-src" 's/^Version: 1.0-1+dodotux2$/Version: 1:1.0-1+dodotux2/'
tag up/pat 1.1
check "an epoch is not part of the upstream version" upstream 1 "upstream pat 1.0 1.1"
# shellcheck disable=SC2016 # the tag is meant to carry a literal $(
tag up/up 'v1.1$(x)'
check "a tag with a stray character: unreadable, the rest goes on" upstream 1 "unreadable up v1.0 -"
tag up/up next
check "a tag dpkg cannot compare: unreadable" upstream 1 "unreadable up v1.0 -"
rm "$work/github/repos/up/up/releases/latest"
tag c/kora v2.0
check "a project with no latest release (404): unreadable, the others still asked" upstream 1 "unreadable up v1.0 -
upstream comp:kora v1.0 v2.0"
echo 451 >"$work/github/repos/up/up/releases/latest.status"
check "a repository blocked (451): unreadable" upstream 1 "unreadable up v1.0 -"
st=$work/github/repos/up/up/releases/latest.status
printf '403\n--\n{"message": "Repository access blocked"}\n' >"$st"
tag c/kora v2.0
check "a 403 with no sign of a rate limit is about the project: unreadable, the others asked" upstream 1 "unreadable up v1.0 -
upstream comp:kora v1.0 v2.0"
# Each signal alone: the header here, with a message that says nothing of a limit, so only the header
# can make it one.
printf '403\nX-RateLimit-Remaining: 0\n--\n{"message": "Forbidden"}\n' >"$st"
check "403 with x-ratelimit-remaining 0: the rate limit, could not check" upstream 2 ""
printf '403\nRetry-After: 60\n--\n{"message": "Forbidden"}\n' >"$st"
check "403 with retry-after: the rate limit, could not check" upstream 2 ""
printf '403\nX-RateLimit-Remaining: 4999\n--\n{"message": "You have exceeded a secondary rate limit. Please wait."}\n' >"$st"
check "403 whose message says secondary rate limit: could not check" upstream 2 ""
printf '403\n--\n{"message": "You have triggered an abuse detection mechanism."}\n' >"$st"
check "403 whose message says abuse detection: could not check" upstream 2 ""
printf '403\n--\n{"message": "Repository access blocked for abuse"}\n' >"$st"
check "a 403 naming abuse, but not abuse detection: about the project" upstream 1 "unreadable up v1.0 -"
errwant="GitHub failed for up (the others were asked)"
printf '403\n--\n<html>forbidden</html>\n' >"$st"
check "a 403 whose body is not JSON: no answer about anyone, could not check" upstream 2 ""
printf '403\n--\n{"documentation_url": "x"}\n' >"$st"
check "a 403 without a message: could not check" upstream 2 ""
errwant=
printf '429\n--\n{}\n' >"$st"
check "GitHub limiting us (429): could not check" upstream 2 ""
errwant="GitHub failed for up (the others were asked)"
printf '200\n--\n' >"$st"
check "a 200 with an empty body is GitHub's: could not check" upstream 2 ""
printf '200\n--\n{"message": "ok"}\n' >"$st"
check "a 200 that is an object without a tag: GitHub's, could not check" upstream 2 ""
errwant=
printf '403\n--\n{"message": "Blocked\\n::stop-commands::x\\u001b[31m"}\n' >"$st"
keep=1
check "a 403 message is quoted in the log ..." upstream 1 "unreadable up v1.0 -"
keep=
if grep -q '^[[:space:]]*::' "$work/err" || grep -q "$(printf '\033')" "$work/err"; then bad "... with no line of its own and no escape: $(tr '\n' '|' <"$work/err")"
else ok "... with no line of its own and no escape"; fi
reset
# One project only, gone: a finding about it, not "all gone" (the guard needs two at least).
mv "$r/packages/comp/components" "$work/components.aside"
mv "$r/packages/gho/components" "$work/gho-components.aside"
mv "$r/packages/pat/watch" "$work/watch.aside"
mv "$r/packages/rel/binary" "$work/binary.aside"
echo 404 >"$work/github/repos/up/up/releases/latest.status"
check "a single project asked and gone: a finding, not GitHub's" upstream 1 "unreadable up v1.0 -"
mv "$work/components.aside" "$r/packages/comp/components"
mv "$work/gho-components.aside" "$r/packages/gho/components"
mv "$work/watch.aside" "$r/packages/pat/watch"
mv "$work/binary.aside" "$r/packages/rel/binary"
# Every project with a tag of another form: findings about each, not "all gone". gho, followed by
# its tags, is set aside: with it answering, every other project counted as gone would not be all.
mv "$r/packages/gho/components" "$work/gho-components.aside"
tag up/up 'release/2'
tag c/kora 'release/2'
tag up/pat 'release/2'
tag r/rel 'release/2'
check "every tag of another form: a finding for each, not GitHub's" upstream 1 "unreadable comp:kora v1.0 -
unreadable pat 1.0 -
unreadable rel v1.0 -
unreadable up v1.0 -"
mv "$work/gho-components.aside" "$r/packages/gho/components"
# Every project answering as gone: that is GitHub or our token, not the projects.
for x in up/up c/kora up/pat r/rel; do echo 404 >"$work/github/repos/$x/releases/latest.status"; done
echo 404 >"$work/github/repos/g/gho/git/matching-refs/tags/v.status"
errwant="all 5 projects answered as gone"
check "every project gone at once: GitHub's or our token's, could not check" upstream 2 ""
errwant=
# A failure first, then the limit: the limit's message names what failed before it.
printf '502\n--\nbad gateway\n' >"$work/github/repos/c/kora/releases/latest.status"
printf '429\n--\n{}\n' >"$st"
errwant="GitHub limits us (and failed before for comp:kora)"
check "a limit after a failure names the failure" upstream 2 ""
errwant=
# The limit on the first project asked (comp before up): the asking stops there.
printf '429\n--\n{}\n' >"$work/github/repos/c/kora/releases/latest.status"
keep=1
check "GitHub limiting us on the first project: could not check" upstream 2 ""
keep=
if grep -q '^/repos/up/' "$work/requests"; then bad "... and nothing more was asked after the limit: $(tr '\n' ' ' <"$work/requests")"
else ok "... and nothing more was asked after the limit"; fi
reset
printf '200\n--\n<html>maintenance</html>\n' >"$st"
check "a 200 that is not JSON is GitHub's: could not check" upstream 2 ""
# The tree is asked in order (comp before up): the first project fails, the one after it is still asked.
printf '502\n--\nbad gateway\n' >"$work/github/repos/c/kora/releases/latest.status"
errwant="GitHub failed for comp:kora (the others were asked)"
keep=1
check "GitHub failing for one project: the others asked, then could not check" upstream 2 ""
keep=
errwant=
if grep -q '^/repos/up/up/' "$work/requests"; then ok "... and up was asked after kora failed"
else bad "... and up was asked after kora failed: requests $(tr '\n' ' ' <"$work/requests")"; fi
reset
echo 500 >"$work/github/repos/up/up/releases/latest.status"
ed_ "$work/d-src" 's/^Version: 1.0-1$/Version: 1.0-2/'
keep=1
check "GitHub answering 500: the upstream side could not check" upstream 2 ""
keep=
check "... while the debian side still reports" debian 1 "rebuild pat 1.0-1 1.0-2"
api=http://127.0.0.1:1
check "GitHub not reachable: could not check" upstream 2 ""
api=
mk "$r/packages/up/upstream" "url https://example.org/up-1.0.tar.gz"
check "an upstream that is not a GitHub release: refused" upstream 2 ""
mk "$r/packages/up/upstream" "url https://github.com/up/up/archive/refs/tags/v1.0.tar.gz"
mk "$r/packages/pat/watch" "github ../pat"
check "a watch file naming no repository: refused" upstream 2 ""
mk "$r/packages/pat/watch" "github up/pat"

# A component followed by its version tags (packages/gho/watch).
gt=$work/github/repos/g/gho/git/matching-refs/tags/v
refs g/gho v1.0 v1.1
check "tags: a newer version tag" upstream 1 "upstream gho:gho v1.0 v1.1"
refs g/gho v1.9 v1.10 v1.2
check "tags: the highest by version, not by order or by text" upstream 1 "upstream gho:gho v1.0 v1.10"
refs g/gho v1.0 vt-9.0.0 v2.0-rc1 v3.0.0a v.4 v5. v6..0 v
check "tags: a tag of another kind under the prefix is no version" upstream 0 ""
refs g/gho
check "tags: no tag at all: unreadable" upstream 1 "unreadable gho:gho v1.0 -"
refs g/gho vt-9.0.0
check "tags: no version tag among them: unreadable" upstream 1 "unreadable gho:gho v1.0 -"
printf '200\n--\n[{"ref": "refs/tags/v1.0"}, {"ref": "9.0"}, {"ref": "refs/heads/v9.0"}]\n' >"$gt.status"
check "tags: a reference not under refs/tags/<prefix> is not a version" upstream 0 ""
mk "$r/packages/gho/watch" "tags gho g/gho rel-
with zx gho"
mkdir -p "$work/github/repos/g/gho/git/matching-refs/tags"
printf '[{"ref": "refs/tags/rel-1.0"}, {"ref": "refs/tags/rel-1.1"}]\n' >"$work/github/repos/g/gho/git/matching-refs/tags/rel-"
check "tags: a prefix other than v: compared without it" upstream 1 "upstream gho:gho rel-1.0 rel-1.1"
mk "$r/packages/gho/watch" "$gho_watch"
echo 404 >"$gt.status"
tag c/kora v2.0
check "tags: the repository gone (404): unreadable, the others still asked" upstream 1 "unreadable gho:gho v1.0 -
upstream comp:kora v1.0 v2.0"
echo 409 >"$gt.status"
tag c/kora v2.0
check "tags: an empty repository (409): unreadable, the others still asked" upstream 1 "unreadable gho:gho v1.0 -
upstream comp:kora v1.0 v2.0"
printf '429\n--\n{}\n' >"$gt.status"
check "tags: GitHub limiting us: could not check" upstream 2 ""
errwant="GitHub failed for gho:gho (the others were asked)"
printf '200\n--\n{"x": {"ref": "refs/tags/v9"}}\n' >"$gt.status"
check "tags: a 200 that is not a list: GitHub's, could not check" upstream 2 ""
printf '200\n--\n[null]\n' >"$gt.status"
check "tags: a list of other than objects: GitHub's" upstream 2 ""
printf '200\n--\n[{"ref": 9}]\n' >"$gt.status"
check "tags: a reference that is not a string: GitHub's" upstream 2 ""
printf '200\n--\n' >"$gt.status"
check "tags: an empty body: GitHub's" upstream 2 ""
printf '500\n--\nboom\n' >"$gt.status"
keep=1
check "tags: GitHub answering 500: could not check, after asking the rest" upstream 2 ""
keep=
errwant=
if grep -q '^/repos/up/up/' "$work/requests"; then ok "... and up was asked after gho failed"
else bad "... and up was asked after gho failed: requests $(tr '\n' ' ' <"$work/requests")"; fi
reset
# Refusals of the watch file, each alone: one bad line (or pair) beside lines that would pass, so
# only that refusal stands between the file and a result.
for w in "bump gho g/gho v" "tags nosuch g/gho v" "tags gho ../gho v" "tags gho g/gho v/x" \
	"tags gho g/gho" "tags gho g/gho v extra" "tags g.o g/gho v"; do
	mk "$r/packages/gho/watch" "$w
tags gho g/gho v
with zx gho"
	# The bad tags lines of gho itself stand alone: a second line for gho would be refused as a twin.
	case $w in "tags gho "*) mk "$r/packages/gho/watch" "$w
with zx gho" ;; esac
	check "a watch file refused: $w" upstream 2 ""
done
mk "$r/packages/gho/watch" "$gho_watch
tags gho g/gho v"
check "a watch file refused: a component named twice" upstream 2 ""
for w in "with zx nosuch" "with zx zx" "with zx gho extra" "with zx g.o"; do
	mk "$r/packages/gho/watch" "tags gho g/gho v
$w"
	check "a watch file refused: $w" upstream 2 ""
done
mk "$r/packages/gho/watch" "with zx gho
with gho zx"
check "a watch file refused: a chain of with" upstream 2 ""
mk "$r/packages/gho/watch" "tags gho g/gho v"
check "a component neither on GitHub nor named in the watch file: refused" upstream 2 ""
mk "$r/packages/gho/watch" "$gho_watch"
check "back to everything matching: debian" debian 0 ""
check "back to everything matching: upstream" upstream 0 ""

# --- watch-issues.sh
echo "== watch-issues.sh"
mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$FAKE_GH_LOG"
case " $* " in *" $FAKE_GH_FAIL "*) exit 1 ;; esac
prev=
for a in "$@"; do [ "$prev" != --body-file ] || { printf -- '--- body\n' >>"$FAKE_GH_LOG"; cat "$a" >>"$FAKE_GH_LOG"; }; prev=$a; done
[ "$1 $2" != "issue list" ] || cat "$FAKE_GH_OPEN"
EOF
chmod +x "$work/bin/gh"
# <label> <want exit> <want: grep -c patterns of the gh log, "pattern=count;...">: judge one run.
judge() {
	why=
	[ "$rc" = "$2" ] || why="exit $rc, want $2"
	rest=$3
	while [ -n "$rest" ]; do
		item=${rest%%;*}
		if [ "$item" = "$rest" ]; then rest=; else rest=${rest#*;}; fi
		n=$(grep -c -F -- "${item%=*}" "$work/log") || n=0
		[ "$n" = "${item##*=}" ] || why="$why; '${item%=*}' $n times, want ${item##*=}"
	done
	if [ -z "$why" ]; then ok "$1"; else bad "$1: $why; err: $(tail -n 2 "$work/err" | tr '\n' ' ')"; fi
}
# The report a case gives, with the end line packages/watch.sh writes unless raw is set.
report() {
	printf '%s' "$1" >"$work/report"
	[ -n "${raw:-}" ] || printf '# end of report\n' >>"$work/report"
}
fake() { PATH=$work/bin:$PATH FAKE_GH_LOG=$work/log FAKE_GH_OPEN=$work/open FAKE_GH_FAIL=${fail:-no-such-word} TMPDIR=$work "$@"; }
# <label> <want exit> <report> <open issues, "number<TAB>title" lines> <want patterns>
issues() {
	report "$3"
	printf '%s' "$4" >"$work/open"
	: >"$work/log"
	cd "$work" || exit 2
	fake "$root/packages/watch-issues.sh" "${iside:-debian}" "$work/report" >"$work/out" 2>"$work/err" && rc=0 || rc=$?
	judge "$1" "$2" "$5"
}
tab=$(printf '\t')
reb="rebuild pat 1.0-1 1.0-2"
reb_t="watch: rebuild pat on Debian 1.0-2 (ours is on 1.0-1)"
issues "nothing found, nothing open: nothing done" 0 "" "" "label create watch-debian=1;issue list --label watch-debian=1;issue create=0;issue close=0;workflow run=0"
issues "a rebuild: one issue, and no build started here" 0 "$reb
" "" "issue create --label watch-debian --title $reb_t=1;workflow run=0;issue close=0"
issues "the body of a rebuild says what to do" 0 "$reb
" "" "release it with apt/release.sh=1"
issues "already open: nothing again" 0 "$reb
" "12$tab$reb_t
" "issue create=0;issue close=0"
issues "a finding gone: its issue closed" 0 "" "7${tab}watch: old finding
" "issue close 7 =1;issue create=0"
iside=upstream
issues "an upstream release: an issue of the upstream side" 0 "upstream up v1.0 v1.1
" "" "label create watch-upstream=1;issue list --label watch-upstream=1;issue create --label watch-upstream --title watch: up v1.1 is released upstream (we build v1.0)=1"
iside=
issues "uninstallable on two architectures: one issue naming both" 0 "uninstallable pat 1.0-1+dodotux2 pat:amd64
uninstallable pat 1.0-1+dodotux2 pat:arm64
" "" "issue create=1;- pat:amd64=1;- pat:arm64=1"
iside=upstream
issues "an unreadable upstream: an issue" 0 "unreadable up v1.0 -
" "" "issue create --label watch-upstream --title watch: the latest release of up cannot be read (we build v1.0)=1"
issues "a finding of the debian side in the upstream report: refused before gh" 2 "$reb
" "" "label create=0;issue=0"
iside=core
issues "a core copy behind main: an issue of the core side" 0 "core-behind chamarel:dev 0123456789ab 89abcdef0123
" "" "label create watch-core=1;issue list --label watch-core=1;issue create --label watch-core --title watch: the check core in chamarel:dev is behind main (pinned to 0123456789ab)=1"
issues "a core copy that differs, one unreadable: two issues" 0 "core-differs chamarel:main - -
core-unreadable gone - -
" "" "issue create --label watch-core --title watch: chamarel:main does not hold the check core it pins=1;issue create --label watch-core --title watch: the check core in gone cannot be read=1"
issues "a finding of the upstream side in the core report: refused before gh" 2 "upstream up v1.0 v1.1
" "" "label create=0;issue=0"
iside=upstream
issues "a finding of the core side in the upstream report: refused before gh" 2 "core-behind chamarel:dev 0123456789ab 89abcdef0123
" "" "label create=0;issue=0"
iside=
issues "a finding of the upstream side in the debian report: refused before gh" 2 "upstream up v1.0 v1.1
" "" "label create=0;issue=0"
issues "a line of five words: refused before gh" 2 "rebuild pat 1.0-1 1.0-2 x
" "" "label create=0;issue=0"
issues "a stray character: refused before gh" 2 "rebuild pat 1.0-1 1.0-2;x
" "" "label create=0;issue=0"
esc=$(printf '\033')
issues "a control character: refused before gh ..." 2 "rebuild pat 1.0-1 1.0-2${esc}x
" "" "label create=0;issue=0"
if grep -q "$esc" "$work/err"; then bad "... and not echoed into the log"; else ok "... and not echoed into the log"; fi
issues "an unknown kind: refused before gh" 2 "rebiuld pat 1.0-1 1.0-2
" "" "label create=0;issue=0"
fail="issue list"
issues "the open issues cannot be listed: nothing opened or closed" 2 "$reb
" "" "issue create=0;issue close=0"
fail="issue create"
issues "an issue cannot be opened: refused" 2 "$reb
" "" "issue close=0"
fail="issue close"
issues "an issue cannot be closed: refused, the new issue already open" 2 "$reb
" "7${tab}watch: old finding
" "issue create=1"
fail="label create"
issues "the label cannot be made: nothing opened or closed" 2 "$reb
" "" "issue create=0;issue close=0"
fail=
raw=1
issues "a report without its end line: refused before gh" 2 "$reb
" "" "label create=0;issue=0"
issues "a line after the end line: refused before gh" 2 "$reb
# end of report
debian pat 1.0-1 0.9-1
" "" "label create=0;issue=0"
raw=
: >"$work/pa"
issues "a word is never globbed into a name" 2 "rebuild p[a] 1.0-1 1.0-2
" "" "label create=0;issue=0"
issues "an issue number that is not a number: refused" 2 "" "7x${tab}watch: old finding
" "issue close=0"
report ""
printf '' >"$work/open"
: >"$work/log"
fake "$root/packages/watch-issues.sh" debian "$work/report" --weekly >"$work/out" 2>"$work/err" && rc=0 || rc=$?
judge "a third argument: refused" 2 "label create=0"
fake "$root/packages/watch-issues.sh" both "$work/report" >"$work/out" 2>"$work/err" && rc=0 || rc=$?
judge "issues: a side of another name: refused" 2 "label create=0"

# --- watch-build.sh
echo "== watch-build.sh"
# <label> <want exit> <report, or "-" for none> <want patterns> [--weekly]
build() {
	set -- "$1" "$2" "$3" "$4" ${5:+"$5"}
	: >"$work/log"
	if [ "$3" = - ]; then set -- "$1" "$2" "$4" ${5:+"$5"}
	else report "$3"; set -- "$1" "$2" "$4" ${5:+"$5"} --report "$work/report"; fi
	label=$1 want=$2 pats=$3
	shift 3
	fake "$root/packages/watch-build.sh" "$@" >"$work/out" 2>"$work/err" && rc=0 || rc=$?
	judge "$label" "$want" "$pats"
}
run="workflow run packages.yml --ref dev"
build "nothing to build: nothing started" 0 "debian pat 1.0-1 0.9-1
" "workflow run=0;issue=0"
build "a rebuild: packages.yml on dev" 0 "$reb
" "$run=1;issue=0"
build "two rebuilds: started once" 0 "$reb
rebuild plain 2.0-1 2.0-2
" "$run=1"
build "weekly with nothing found: started" 0 "" "$run=1" --weekly
build "weekly without a report (look failed): started" 0 - "$run=1" --weekly
build "no report and not weekly: nothing started" 0 - "workflow run=0"
raw=1
build "a report without its end line: no rebuild started" 2 "$reb
" "workflow run=0"
build "a report without its end line on a Monday: the week still started" 2 "$reb
" "$run=1" --weekly
build "a line after the end line: no rebuild started" 2 "# end of report
$reb
" "workflow run=0"
raw=
build "a bad line: no rebuild started" 2 "rebuild pat 1.0-1 1.0-2;x
" "workflow run=0"
build "a control character: no rebuild started ..." 2 "rebuild pat 1.0-1 1.0-2${esc}x
" "workflow run=0"
if grep -q "$esc" "$work/err"; then bad "... and not echoed into the log (build)"; else ok "... and not echoed into the log (build)"; fi
build "a finding of the upstream side: no rebuild started" 2 "$reb
upstream up v1.0 v1.1
" "workflow run=0"
build "build: a word is never globbed into a name" 2 "rebuild p[a] 1.0-1 1.0-2
" "workflow run=0"
fail="workflow run"
build "packages.yml cannot be started: refused" 2 "$reb
" "$run=1"
fail=
: >"$work/log"
fake "$root/packages/watch-build.sh" --rebuild >"$work/out" 2>"$work/err" && rc=0 || rc=$?
judge "an unknown option: refused, nothing started" 2 "workflow run=0"

echo "== $failures failed"
[ "$failures" = 0 ]
