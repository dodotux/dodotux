#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests tools/chamarel-bump.sh on throwaway repositories of its own: a Chamarel with tags v0.4.1 and
# v0.4.2 (a bare repository, its tags asked by git ls-remote through CHAMAREL_GIT), and a Dodotux tree
# taking 0.4.1 (both pins, the icon theme's components, the three changelogs, brand/chamarel/ with this
# repository's copy of theme.py, one target of a package dodo-x). gh and curl are stubs: gh answers
# from the STUB_* variables, curl hands over the archive git made of a tag. Each case changes one thing
# and wants the script's exit and text; a refusal must leave the tree as committed.
#
# Usage: tools/test-chamarel-bump.sh   exit 0 when every case behaves, 1 otherwise, 2 could not test
set -eu
export LC_ALL=C
# The fixture's git as the bump's: an empty environment, so nothing of the developer's git setup (config,
# attributes, templates, GIT_* variables) shapes the archives the bump is compared with. A case that
# wants some setup gives it to the bump alone.
if [ -z "${TEST_CHAMAREL_BUMP_CLEAN:-}" ]; then
	exec env -i PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" HOME=/nonexistent LC_ALL=C GIT_CONFIG_NOSYSTEM=1 \
		GIT_ATTR_NOSYSTEM=1 TEST_CHAMAREL_BUMP_CLEAN=1 sh "$0" "$@"
fi
root=$(cd "$(dirname "$0")/.." && pwd)
for t in git python3 sha256sum tar gzip; do
	command -v "$t" >/dev/null || { echo "test-chamarel-bump: $t is missing: tested nothing" >&2; exit 2; }
done
[ -f "$root/brand/chamarel/tools/theme.py" ] || { echo "test-chamarel-bump: brand/chamarel/tools/theme.py is missing: tested nothing" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-chamarel-bump.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
# Nothing from the user's git configuration: an author for the commits, no signing, no hooks.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.org GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.org

mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/bin/sh
# release view [<tag>] ...: the latest release's tag, or "<draft> <pre-release> <digest|none>" of <tag>.
[ -z "${STUB_GH_FAIL:-}" ] || exit 1
case $3 in
-R) printf '%s\n' "$STUB_LATEST" ;;
*) printf '%s\n' "$STUB_INFO" ;;
esac
EOF
cat >"$work/bin/curl" <<'EOF'
#!/bin/sh
[ -z "${STUB_CURL_FAIL:-}" ] || exit 22
# Someone working in the tree while the release is fetched.
[ -z "${STUB_CURL_DURING:-}" ] || sh -c "$STUB_CURL_DURING"
out=
while [ $# -gt 0 ]; do
	case $1 in -o) out=$2; shift ;; esac
	shift
done
cp "$STUB_ARCHIVE" "$out"
EOF
chmod +x "$work/bin/gh" "$work/bin/curl"

palette() { # <fg colour> <about>: a palette whose one consumer target draws fg on bg
	printf '{ "about": "%s", "brand": {}, "variants": { "light": { "fg": { "color": "%s" }, "bg": { "color": "#FFFFFF" } } },\n' "$2" "$1"
	printf '  "pairs": { "light": [ ["fg", "bg", "text"] ] }, "targets": [], "given": { "light": ["fg", "bg"] } }\n'
}

# palette() with a role old besides, given: only a second target draws it.
palette_old() { # <about>
	printf '{ "about": "%s", "brand": {}, "variants": { "light": { "fg": { "color": "#101010" }, "bg": { "color": "#FFFFFF" }, "old": { "color": "#202020" } } },\n' "$1"
	printf '  "pairs": { "light": [ ["fg", "bg", "text"] ] }, "targets": [], "given": { "light": ["fg", "bg", "old"] } }\n'
}

# Chamarel: v0.4.1, then v0.4.2 with a new Kora and its own palette (fg $1) and, given $2, that file as
# its tools/theme.py; each an annotated tag; the archive of v0.4.2 as GitHub makes it, its sum. Given $3
# (old), v0.4.1's palette has the role old, which v0.4.2's no longer gives.
chamarel() {
	rm -rf "$work/ch" "$work/ch.git"
	git init -q --template= "$work/ch"
	mkdir -p "$work/ch/tools" "$work/ch/icons"
	cp "$root/brand/chamarel/tools/theme.py" "$work/ch/tools/"
	if [ "${3:-}" = old ]; then palette_old 0.4.1; else palette '#101010' 0.4.1; fi >"$work/ch/palette.json"
	printf '# releases\nkora 2.0.6 https://example.org/kora/v2.0.6.tar.gz %064d\ntela 2026-07-07 https://example.org/tela/2026-07-07.tar.gz %064d\n' 1 2 >"$work/ch/icons/components"
	git -C "$work/ch" add -A && git -C "$work/ch" commit -q -m 0.4.1 && git -C "$work/ch" tag -a -m v0.4.1 v0.4.1
	palette "$1" 0.4.2 >"$work/ch/palette.json"
	sed -i 's/^kora 2.0.6 .*/kora 2.0.7 https:\/\/example.org\/kora\/v2.0.7.tar.gz 3333333333333333333333333333333333333333333333333333333333333333/' "$work/ch/icons/components"
	[ -z "${2:-}" ] || cp "$2" "$work/ch/tools/theme.py"
	git -C "$work/ch" commit -q -a -m 0.4.2 && git -C "$work/ch" tag -a -m v0.4.2 v0.4.2
	git clone -q --bare --template= "$work/ch" "$work/ch.git"
	git -C "$work/ch" archive --format=tar.gz --prefix=chamarel-0.4.2/ v0.4.2 >"$work/archive.tar.gz"
	sum=$(sha256sum "$work/archive.tar.gz") sum=${sum%% *}
}

# Dodotux at 0.4.1, committed, its one target fresh; the stubs answering for a whole v0.4.2. Given $3
# (old): a second target, b-old, drawing the role old, and a file of its package naming it.
reset() {
	chamarel "${1:-#101010}" "${2:-}" "${3:-}"
	rm -rf "$work/d"
	git init -q --template= "$work/d"
	d=$work/d
	mkdir -p "$d/tools" "$d/brand/chamarel/tools" "$d/packages/chamarel-theme/debian" \
		"$d/packages/chamarel-icon-theme/debian" "$d/packages/chamarel-terminal-theme/debian" "$d/packages/dodo-x"
	cp "$root/tools/chamarel-bump.sh" "$root/tools/check-chamarel.sh" "$d/tools/"
	git -C "$work/ch" show v0.4.1:palette.json >"$d/brand/chamarel/palette.json"
	cp "$root/brand/chamarel/tools/theme.py" "$d/brand/chamarel/tools/"
	u=https://github.com/dodotux/chamarel/releases/download/v0.4.1/chamarel-0.4.1.tar.gz
	printf '# the release\nurl %s\nsha256 %064d\n' "$u" 9 >"$d/packages/chamarel-theme/upstream"
	printf '# the same release\nurl %s\nsha256 %064d\n' "$u" 9 >"$d/packages/chamarel-terminal-theme/upstream"
	printf '# our header\nkora 2.0.6 https://example.org/kora/v2.0.6.tar.gz %064d\ntela 2026-07-07 https://example.org/tela/2026-07-07.tar.gz %064d\nchamarel 0.4.1 %s %064d\n' 1 2 "$u" 9 \
		>"$d/packages/chamarel-icon-theme/components"
	for p in chamarel-theme chamarel-terminal-theme chamarel-icon-theme; do
		printf '%s (0.4.1-1) unstable; urgency=medium\n\n  * Chamarel 0.4.1.\n\n -- Maint <m@example.org>  Thu, 17 Dec 2026 20:00:00 +0400\n' "$p" \
			>"$d/packages/$p/debian/changelog"
	done
	printf '%s\n' '# a template' 'fg @@fg@@ on @@bg@@' >"$d/packages/dodo-x/a.in"
	printf '%s\n' '{ "targets": [ { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" } ] }' \
		>"$d/brand/theme-targets.json"
	if [ "${3:-}" = old ]; then
		printf '%s\n' '# the old one' 'old @@old@@' >"$d/packages/dodo-x/b-old.in"
		printf '%s\n' 'b-old usr/share/dodo-x/' >"$d/packages/dodo-x/install"
		printf '%s\n' 'packages/dodo-x/b-old data' >"$d/packages/kinds"
		printf '%s\n' '{ "targets": [' \
			'  { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" },' \
			'  { "template": "packages/dodo-x/b-old.in", "output": "packages/dodo-x/b-old", "variant": "light", "comment": "#" }' \
			'] }' >"$d/brand/theme-targets.json"
	fi
	(cd "$d" && python3 brand/chamarel/tools/theme.py --consumer brand/theme-targets.json >/dev/null) ||
		{ echo "test-chamarel-bump: the fixture's target does not build" >&2; exit 2; }
	git -C "$d" add -A && git -C "$d" commit -q -m fixture
	STUB_LATEST=v0.4.2 STUB_INFO="false false sha256:$sum" STUB_ARCHIVE=$work/archive.tar.gz
	unset STUB_GH_FAIL STUB_CURL_FAIL STUB_CURL_DURING
	export STUB_LATEST STUB_INFO STUB_ARCHIVE
}

fail() {
	echo "FAIL $1"
	failures=$((failures + 1))
}

# Run the bump of <version> in the tree, [<VAR=value>...] added to its environment; its output in
# $work/out, its exit in $rc.
bump() {
	v=$1; shift
	# shellcheck disable=SC2086 # $BUMP_ARGS: options of the case, words without spaces, split on purpose
	(cd "$d" && env CHAMAREL_GIT="$work/ch.git" PATH="$work/bin:$PATH" "$@" sh tools/chamarel-bump.sh ${BUMP_ARGS:-} "$v") >"$work/out" 2>&1 && rc=0 || rc=$?
}

# <label> <version> <want exit> <text said> [<git status the case made>]: a refusal, which must leave
# the tree as committed (or as the case left it).
refused() {
	bump "$2"
	left=$(git -C "$d" status --porcelain)
	if [ "$rc" = "$3" ] && grep -qF -- "$4" "$work/out" && [ "$left" = "${5:-}" ]; then
		echo "PASS $1"
	else
		fail "$1 (exit $rc, wanted $3 with \"$4\"${left:+; the tree: $(printf '%s' "$left" | tr '\n' ' ')}): $(tail -n 2 "$work/out" | tr '\n' ' ')"
	fi
	reset
}

# <file>: GitHub serves it as the release file, with its sum.
serve() {
	STUB_ARCHIVE=$1
	sum=$(sha256sum "$1") sum=${sum%% *}
	STUB_INFO="false false sha256:$sum"
}

# <how> <file>: the archive git makes of v0.4.2, changed in one way only (extra: one more top-level
# directory before the end; mode: palette.json 0755), compressed into <file>.
changed_archive() {
	git -C "$work/ch" archive --format=tar --prefix=chamarel-0.4.2/ v0.4.2 >"$work/plain.tar"
	python3 -I - "$work/plain.tar" "$1" <<'PY'
import sys, tarfile
src, how = sys.argv[1:]
b = bytearray(open(src, "rb").read())
with tarfile.open(src) as t:
    members = t.getmembers()
if how == "extra":
    last = members[-1]
    end = last.offset_data + (last.size + 511) // 512 * 512
    d = tarfile.TarInfo("extra/")
    d.type, d.mode, d.mtime = tarfile.DIRTYPE, 0o755, last.mtime
    b[end:end] = d.tobuf(tarfile.USTAR_FORMAT)
else:
    h = next(m for m in members if m.name.endswith("/palette.json")).offset
    b[h + 100:h + 108] = b"%07o\0" % 0o755
    b[h + 148:h + 156] = b" " * 8
    b[h + 148:h + 156] = b"%06o\0 " % sum(b[h:h + 512])
open(src, "wb").write(b)
PY
	gzip -n -c "$work/plain.tar" >"$2"
}

# <label> <exit of the claim's check>: one claim about a bump that went through.
holds() {
	if [ "$2" = 0 ]; then echo "PASS $1"; else fail "$1"; fi
}

reset
bump 0.4.2
new=https://github.com/dodotux/chamarel/releases/download/v0.4.2/chamarel-0.4.2.tar.gz
[ "$rc" = 0 ] && r=0 || r=1
holds "a whole release is brought (exit 0)" "$r"
grep -qx "url $new" "$d/packages/chamarel-theme/upstream" && grep -qx "sha256 $sum" "$d/packages/chamarel-theme/upstream" && r=0 || r=1
holds "the pin names the release file and its sum" "$r"
grep -qx "# the release" "$d/packages/chamarel-theme/upstream" && r=0 || r=1
holds "the pin keeps its comments" "$r"
[ "$(cat "$d/packages/chamarel-terminal-theme/upstream")" = "$(printf '# the same release\nurl %s\nsha256 %s' "$new" "$sum")" ] && r=0 || r=1
holds "the terminal themes' pin names the same file and sum, its comments kept" "$r"
[ "$(cat "$d/packages/chamarel-icon-theme/components")" = "$(printf "# our header\nkora 2.0.7 https://example.org/kora/v2.0.7.tar.gz 3333333333333333333333333333333333333333333333333333333333333333\ntela 2026-07-07 https://example.org/tela/2026-07-07.tar.gz %064d\nchamarel 0.4.2 %s %s" 2 "$new" "$sum")" ] && r=0 || r=1
holds "components: our header, the release's kora and tela, the chamarel line" "$r"
(for p in chamarel-theme chamarel-terminal-theme chamarel-icon-theme; do head -n 1 "$d/packages/$p/debian/changelog" | grep -qx "$p (0.4.2-1) unstable; urgency=medium" && grep -m 1 "^ -- " "$d/packages/$p/debian/changelog" | grep -q "^ -- Maint <m@example.org>  " || exit 1; done) && r=0 || r=1
holds "the three changelogs start with 0.4.2-1, signed as before" "$r"
sed -n 4p "$d/packages/chamarel-icon-theme/debian/changelog" | grep -qx "    built with kora 2.0.7, tela 2026-07-07, chamarel 0.4.2." && r=0 || r=1
holds "the icon theme's entry names every component release, on a line of its own" "$r"
(for p in chamarel-theme chamarel-terminal-theme; do grep -qx "$p (0.4.1-1) unstable; urgency=medium" "$d/packages/$p/debian/changelog" || exit 1; done) && r=0 || r=1
holds "the older entries stay below" "$r"
(for p in chamarel-theme chamarel-terminal-theme chamarel-icon-theme; do awk 'NR > 1 && /^[^ ]/ { exit } /^  / && length > 80 { bad = 1 } END { exit bad }' "$d/packages/$p/debian/changelog" || exit 1; done) && r=0 || r=1
holds "no line of the new entries is longer than 80 characters" "$r"
git -C "$work/ch" show v0.4.2:palette.json | cmp -s - "$d/brand/chamarel/palette.json" && git -C "$work/ch" show v0.4.2:tools/theme.py | cmp -s - "$d/brand/chamarel/tools/theme.py" && r=0 || r=1
holds "the copy is the release's palette and tool" "$r"
grep -qF "no output of brand/theme-targets.json changed" "$work/out" && r=0 || r=1
holds "an unchanged output: no package named" "$r"
(cd "$d" && STUB_ARCHIVE=$work/archive.tar.gz PATH="$work/bin:$PATH" sh tools/check-chamarel.sh) >"$work/check" 2>&1 && crc=0 || crc=$?
[ "$crc" = 0 ] && r=0 || r=1
holds "check-chamarel then passes" "$r"
reset '#202020'
bump 0.4.2
[ "$rc" = 0 ] && grep -qF "changed outputs of: dodo-x: raise" "$work/out" && grep -qx "fg #202020 on #FFFFFF" "$d/packages/dodo-x/a" && r=0 || r=1
holds "a palette that changes an output names its package" "$r"
reset

refused "an older version is refused" 0.4.0 1 "0.4.0 is older than 0.4.1"
git -C "$d" rm -q packages/chamarel-terminal-theme/upstream && git -C "$d" commit -q -m "no terminal pin"
refused "a tree without the terminal themes' pin is refused" 0.4.2 1 "packages/chamarel-terminal-theme/upstream is missing"
git -C "$d" rm -q packages/chamarel-terminal-theme/debian/changelog && git -C "$d" commit -q -m "no terminal changelog"
refused "a tree without the terminal themes' changelog is refused" 0.4.2 1 "packages/chamarel-terminal-theme/debian/changelog is missing"
refused "the version taken now is refused" 0.4.1 1 "0.4.1 is the release taken now"
refused "a word that is no version is refused" 'v0.4.2' 1 "'v0.4.2' is not a version"
printf 'x\n' >>"$d/packages/dodo-x/a.in"
refused "a tree with changes not committed is refused" 0.4.2 1 "has changes not committed" " M packages/dodo-x/a.in"
STUB_LATEST=v0.4.1
refused "a release that is not the latest is refused" 0.4.2 1 "the latest release of dodotux/chamarel is 'v0.4.1'"
STUB_INFO="true false sha256:$sum"
refused "a draft is refused" 0.4.2 1 "v0.4.2 is a draft"
STUB_INFO="false true sha256:$sum"
refused "a pre-release is refused" 0.4.2 1 "v0.4.2 is a pre-release"
STUB_INFO="false false none"
refused "a release without the file is refused" 0.4.2 1 "v0.4.2 has no file chamarel-0.4.2.tar.gz"
STUB_INFO="false false no-digest"
refused "a file GitHub gives no sum for is refused" 0.4.2 1 "GitHub gives no sha256"
STUB_INFO="false false sha256:$(printf '%064d' 7)"
refused "a download whose sum is not GitHub's is refused" 0.4.2 1 "is not the one GitHub gives"
git -C "$work/ch" archive --format=tar.gz --prefix=chamarel-0.4.2/ v0.4.1 >"$work/archive.tar.gz"
sum=$(sha256sum "$work/archive.tar.gz") sum=${sum%% *}
STUB_INFO="false false sha256:$sum"
refused "an archive of another commit than the tag's is refused" 0.4.2 1 "is not byte for byte the archive git makes of the tag v0.4.2"
git -C "$work/ch.git" tag -d v0.4.2 >/dev/null
git -C "$work/ch.git" tag v0.4.2 "$(git -C "$work/ch" rev-parse 'v0.4.2^{commit}')"
refused "a tag that is not annotated is refused" 0.4.2 1 "has no annotated tag v0.4.2"
# An archive of other files under the tag's commit id: the id is only a header of the archive.
git -C "$work/ch" archive --format=tar --prefix=chamarel-0.4.2/ v0.4.2 >"$work/plain.tar"
python3 -I - "$work/plain.tar" "$work/archive.tar.gz" "$(git -C "$work/ch" rev-parse 'v0.4.2^{commit}')" <<'PY'
import gzip, io, sys, tarfile
src, dst, commit = sys.argv[1:]
with tarfile.open(src) as a, gzip.open(dst, "wb") as g, tarfile.open(fileobj=g, mode="w", format=tarfile.PAX_FORMAT, pax_headers={"comment": commit}) as b:
    for m in a.getmembers():
        data = a.extractfile(m).read() if m.isfile() else None
        if m.name.endswith("/palette.json"):
            data = b'{ "planted": true }\n'; m.size = len(data)
        b.addfile(m, io.BytesIO(data) if data is not None else None)
PY
sum=$(sha256sum "$work/archive.tar.gz") sum=${sum%% *}
STUB_INFO="false false sha256:$sum"
refused "an archive of other files under the tag's commit id is refused" 0.4.2 1 "is not byte for byte the archive git makes of the tag v0.4.2"
# The archive git makes of the tag with one more top-level directory, or one entry of another mode.
changed_archive extra "$work/extra.tar.gz"
serve "$work/extra.tar.gz"
refused "an archive with one more top-level directory is refused" 0.4.2 1 "is not byte for byte the archive git makes of the tag v0.4.2"
changed_archive mode "$work/mode.tar.gz"
serve "$work/mode.tar.gz"
refused "an archive whose one entry has another mode is refused" 0.4.2 1 "is not byte for byte the archive git makes of the tag v0.4.2"
printf 'not gzip\n' >"$work/notgz"
serve "$work/notgz"
refused "a release file that is not gzip is refused" 0.4.2 1 "could not unpack chamarel-0.4.2.tar.gz: it is not gzip"
# A tag whose name ends as ours (a/refs/tags/v0.4.2) on the older commit: it does not stand for v0.4.2.
git -C "$work/ch.git" tag -a -m decoy a/refs/tags/v0.4.2 'v0.4.1^{commit}'
bump 0.4.2
git -C "$work/ch" show v0.4.2:palette.json | cmp -s - "$d/brand/chamarel/palette.json" && [ "$rc" = 0 ] && r=0 || r=1
holds "a tag whose name only ends as ours is not taken for it" "$r"
reset
# The user's git setup that changes what git archive writes: the release is still the tag's archive.
mkdir -p "$work/user/x/git" "$work/user/tpl/info"
printf '[tar]\n\tumask = 0022\n[core]\n\tautocrlf = true\n' >"$work/user/config"
printf '[init]\n\ttemplateDir = %s\n' "$work/user/tpl" >"$work/user/template"
printf 'palette.json export-ignore\n' | tee "$work/user/x/git/attributes" >"$work/user/tpl/info/attributes"
for setup in "config:GIT_CONFIG_GLOBAL=$work/user/config" "attributes:XDG_CONFIG_HOME=$work/user/x" \
	"template:GIT_CONFIG_GLOBAL=$work/user/template"; do
	bump 0.4.2 "${setup#*:}"
	git -C "$work/ch" show v0.4.2:palette.json | cmp -s - "$d/brand/chamarel/palette.json" && [ "$rc" = 0 ] && r=0 || r=1
	case ${setup%%:*} in
	config) holds "a release is brought whatever tar.umask and core.autocrlf the user sets" "$r" ;;
	attributes) holds "a release is brought whatever attributes file the user has" "$r" ;;
	template) holds "a release is brought whatever template the user's git init takes" "$r" ;;
	esac
	reset
done
# The same setup given by variables: a template by GIT_TEMPLATE_DIR, config by GIT_CONFIG_PARAMETERS and
# by GIT_CONFIG_COUNT.
bump 0.4.2 GIT_TEMPLATE_DIR="$work/user/tpl"
git -C "$work/ch" show v0.4.2:palette.json | cmp -s - "$d/brand/chamarel/palette.json" && [ "$rc" = 0 ] && r=0 || r=1
holds "a release is brought whatever template GIT_TEMPLATE_DIR names" "$r"
reset
bump 0.4.2 "GIT_CONFIG_PARAMETERS='tar.umask'='0077'" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.autocrlf GIT_CONFIG_VALUE_0=true
git -C "$work/ch" show v0.4.2:palette.json | cmp -s - "$d/brand/chamarel/palette.json" && [ "$rc" = 0 ] && r=0 || r=1
holds "a release is brought whatever config the environment gives git" "$r"
reset
# Someone edits a template of the targets while the release is fetched, and the targets refuse the
# palette: the files the bump wrote go back, the edit stays.
reset '#EEEEEE'
STUB_CURL_DURING='echo kept >>packages/dodo-x/a.in'
export STUB_CURL_DURING
refused "a refused palette puts back only what the bump wrote: an edit made meanwhile stays" 0.4.2 1 "refuse the palette of 0.4.2" " M packages/dodo-x/a.in"
# Someone edits a file the bump writes (an output of the targets) meanwhile: nothing is written.
STUB_CURL_DURING='echo kept >>packages/dodo-x/a'
export STUB_CURL_DURING
refused "a file the bump writes changed while the release was fetched: nothing written" 0.4.2 1 "changed while the release was fetched" " M packages/dodo-x/a"
# The release's icons/components naming more than kora and tela, or kora twice.
for extra in 'foo 1 https://example.org/foo-1.tar.gz 4444444444444444444444444444444444444444444444444444444444444444' \
	'kora 2.0.8 https://example.org/kora/v2.0.8.tar.gz 5555555555555555555555555555555555555555555555555555555555555555'; do
	printf '%s\n' "$extra" >>"$work/ch/icons/components"
	git -C "$work/ch" commit -q -a -m extra && git -C "$work/ch" tag -f -a -m v0.4.2 v0.4.2 >/dev/null
	rm -rf "$work/ch.git" && git clone -q --bare --template= "$work/ch" "$work/ch.git"
	git -C "$work/ch" archive --format=tar.gz --prefix=chamarel-0.4.2/ v0.4.2 >"$work/archive.tar.gz"
	sum=$(sha256sum "$work/archive.tar.gz") sum=${sum%% *}
	STUB_INFO="false false sha256:$sum"
	case $extra in foo*) want="names other releases than kora and tela" ;; *) want="names 2 kora releases, not one" ;; esac
	refused "a release whose icons/components holds '${extra%% *}' besides is refused" 0.4.2 1 "$want"
done
STUB_GH_FAIL=1
export STUB_GH_FAIL
refused "gh that cannot answer: could not" 0.4.2 2 "gh could not read the latest release"
STUB_CURL_FAIL=1
export STUB_CURL_FAIL
refused "a download that fails: could not" 0.4.2 2 "could not download"
# A release whose palette the targets refuse (a contrast below 4.5): every file goes back.
reset '#EEEEEE'
refused "a palette the targets refuse puts every file back" 0.4.2 1 "the targets of this repository refuse the palette of 0.4.2"
# A target whose output is not committed yet, and a tool of the release that writes both outputs and
# fails: the output that was there is back, the one that was not is gone.
cat >"$work/fails.py" <<'PY'
import sys
open("packages/dodo-x/a", "a").write("written\n")
open("packages/dodo-x/b", "w").write("new\n")
sys.exit(1)
PY
reset '#101010' "$work/fails.py"
printf '%s\n' '{ "targets": [ { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" },' \
	'{ "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/b", "variant": "light", "comment": "#" } ] }' >"$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "a target not built yet"
refused "a refusal removes an output that did not exist and puts back the one that did" 0.4.2 1 "the targets of this repository refuse the palette of 0.4.2"
# A tool of the release that writes an output and stops the bump by a signal: every file goes back.
cat >"$work/stops.py" <<'PY'
import os, signal, time
open("packages/dodo-x/a", "a").write("written\n")
os.kill(os.getppid(), signal.SIGTERM)
time.sleep(0.2)
PY
reset '#101010' "$work/stops.py"
refused "a bump stopped by a signal while writing puts every file back" 0.4.2 130 "stopped while writing: the files it wrote are put back"
# A second signal while the copies go back (sent by cp as it puts the first copy back): every file
# still goes back.
mkdir -p "$work/cpbin"
cat >"$work/cpbin/cp" <<'CP'
#!/bin/sh
case $4 in */back/*) [ -e "$STUB_MARK" ] || { : >"$STUB_MARK"; kill -TERM "$PPID"; sleep 0.2; } ;; esac
exec /bin/cp "$@"
CP
chmod +x "$work/cpbin/cp"
reset '#101010' "$work/stops.py"
rm -f "$work/mark"
bump 0.4.2 STUB_MARK="$work/mark" PATH="$work/cpbin:$work/bin:$PATH"
left=$(git -C "$d" status --porcelain)
[ "$rc" = 130 ] && [ -e "$work/mark" ] && [ -z "$left" ] && grep -qF "the files it wrote are put back" "$work/out" && r=0 || r=1
holds "a second signal while the files go back stops nothing: every file goes back" "$r"
reset
# A release whose icons/components names no Tela.
sed -i '/^tela /d' "$work/ch/icons/components"
git -C "$work/ch" commit -q -a -m "no tela" && git -C "$work/ch" tag -f -a -m v0.4.2 v0.4.2 >/dev/null
rm -rf "$work/ch.git" && git clone -q --bare --template= "$work/ch" "$work/ch.git"
git -C "$work/ch" archive --format=tar.gz --prefix=chamarel-0.4.2/ v0.4.2 >"$work/archive.tar.gz"
sum=$(sha256sum "$work/archive.tar.gz") sum=${sum%% *}
STUB_INFO="false false sha256:$sum"
refused "a release whose icons name no tela release is refused" 0.4.2 1 "names 0 tela releases, not one"
# A release without icons/components.
git -C "$work/ch" rm -q icons/components && git -C "$work/ch" commit -q -m "no components" && git -C "$work/ch" tag -f -a -m v0.4.2 v0.4.2 >/dev/null
rm -rf "$work/ch.git" && git clone -q --bare --template= "$work/ch" "$work/ch.git"
git -C "$work/ch" archive --format=tar.gz --prefix=chamarel-0.4.2/ v0.4.2 >"$work/archive.tar.gz"
sum=$(sha256sum "$work/archive.tar.gz") sum=${sum%% *}
STUB_INFO="false false sha256:$sum"
refused "a release without icons/components is refused by its name" 0.4.2 1 "holds no chamarel-0.4.2/icons/components"

# --drop: a target the new palette no longer gives to (b-old draws old, which v0.4.2 drops).
reset '#101010' '' old
refused "a target drawing what the new palette no longer gives refuses it without --drop" 0.4.2 1 "the targets of this repository refuse the palette of 0.4.2"
reset '#202020' '' old
BUMP_ARGS="--drop packages/dodo-x/b-old"
bump 0.4.2
printf '%s\n' '{ "targets": [' \
	'  { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" }' '] }' >"$work/want"
[ "$rc" = 0 ] && cmp -s "$work/want" "$d/brand/theme-targets.json" && r=0 || r=1
holds "--drop takes the target's line out, the rest as written, its comma with it" "$r"
[ ! -e "$d/packages/dodo-x/b-old" ] && [ ! -e "$d/packages/dodo-x/b-old.in" ] && [ -f "$d/packages/dodo-x/a.in" ] && [ -f "$d/packages/dodo-x/a" ] && r=0 || r=1
holds "--drop removes the target's output and template, and nothing of the others" "$r"
[ "$rc" = 0 ] && grep -qx "fg #202020 on #FFFFFF" "$d/packages/dodo-x/a" &&
	(cd "$d" && python3 brand/chamarel/tools/theme.py --consumer brand/theme-targets.json --check >/dev/null 2>&1) && r=0 || r=1
holds "after --drop the targets kept are written from the new palette and pass it" "$r"
grep -qF "dropped from brand/theme-targets.json, with their files: packages/dodo-x/b-old packages/dodo-x/b-old.in" "$work/out" && grep -qF "changed outputs of: dodo-x: raise" "$work/out" && r=0 || r=1
holds "--drop says what it dropped and names the package to raise" "$r"
grep -qF "packages/dodo-x/install" "$work/out" && grep -qF "still named in:" "$work/out" && r=0 || r=1
holds "--drop names a file of the package that still names a dropped file by its install line" "$r"
grep -qF "packages/kinds" "$work/out" && r=0 || r=1
holds "--drop names a file outside the package that still names a dropped file by its whole path" "$r"
BUMP_ARGS=''
reset '#101010' '' old
BUMP_ARGS="--drop packages/dodo-x/a"
refused "dropping a target while another still refuses the palette puts every file back" 0.4.2 1 "the targets of this repository refuse the palette of 0.4.2"
BUMP_ARGS="--drop packages/dodo-x/nothing"
refused "--drop of an output no target has is refused" 0.4.2 1 "--drop packages/dodo-x/nothing: 0 targets of brand/theme-targets.json have that output, not one"
BUMP_ARGS="--drop packages/dodo-x/a --drop packages/dodo-x/a"
refused "--drop of the same output twice is refused" 0.4.2 1 "--drop packages/dodo-x/a is given twice"
BUMP_ARGS="--drop"
refused "--drop with only the version after it is a usage error (the version taken for its output)" 0.4.2 2 "usage: tools/chamarel-bump.sh [--drop <output>]... <version>"
BUMP_ARGS="--frob x"
refused "an unknown option is a usage error" 0.4.2 2 "usage: tools/chamarel-bump.sh"
BUMP_ARGS=''
# A template that a target kept still uses stays; a target in the middle goes with its line alone.
reset '#101010' '' old
printf '%s\n' '{ "targets": [' \
	'  { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" },' \
	'  { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a2", "variant": "light", "comment": "#" },' \
	'  { "template": "packages/dodo-x/b-old.in", "output": "packages/dodo-x/b-old", "variant": "light", "comment": "#" }' \
	'] }' >"$d/brand/theme-targets.json"
(cd "$d" && python3 brand/chamarel/tools/theme.py --consumer brand/theme-targets.json >/dev/null) && git -C "$d" add -A && git -C "$d" commit -q -m "a second output of a.in"
BUMP_ARGS="--drop packages/dodo-x/a2 --drop packages/dodo-x/b-old"
bump 0.4.2
want=$(printf '%s\n' '{ "targets": [' \
	'  { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" }' '] }')
[ "$rc" = 0 ] && [ -f "$d/packages/dodo-x/a.in" ] && [ ! -e "$d/packages/dodo-x/a2" ] && [ "$(cat "$d/brand/theme-targets.json")" = "$want" ] && r=0 || r=1
holds "--drop keeps a template another target uses and takes a middle line out alone" "$r"
BUMP_ARGS=''
# Two targets on one line: taking the line out would drop the other too.
reset '#101010' '' old
printf '%s\n' '{ "targets": [ { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" }, { "template": "packages/dodo-x/b-old.in", "output": "packages/dodo-x/b-old", "variant": "light", "comment": "#" } ] }' \
	>"$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "one line"
BUMP_ARGS="--drop packages/dodo-x/b-old"
refused "--drop of a target sharing its line with another is refused" 0.4.2 1 "without the dropped lines is not the targets kept"
# A targets file --drop cannot read, and a target written in another form than the file's own.
reset '#101010' '' old
printf 'not json\n' >"$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "broken targets"
BUMP_ARGS="--drop packages/dodo-x/b-old"
refused "--drop with a targets file that cannot be read: could not" 0.4.2 2 "brand/theme-targets.json cannot be read"
reset '#101010' '' old
sed -i 's|"output": "packages/dodo-x/b-old"|"output":"packages/dodo-x/b-old"|' "$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "another form"
BUMP_ARGS="--drop packages/dodo-x/b-old"
refused "--drop of a target written in another form is refused, to be taken out by hand" 0.4.2 1 "holds 0 lines naming the output packages/dodo-x/b-old, not one"
# A kept target on the line of a dropped one, in a file of several lines: the line out would lose it.
reset '#101010' '' old
printf '%s\n' '{ "targets": [' \
	'  { "template": "packages/dodo-x/a.in", "output": "packages/dodo-x/a", "variant": "light", "comment": "#" }, { "template": "packages/dodo-x/b-old.in", "output": "packages/dodo-x/b-old", "variant": "light", "comment": "#" }' \
	'] }' >"$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "two on a line of several"
BUMP_ARGS="--drop packages/dodo-x/b-old"
refused "--drop of a target sharing a line with a kept one is refused, the kept one not lost" 0.4.2 1 "without the dropped lines is not the targets kept"
# A targets file with CRLF line ends keeps them.
reset '#101010' '' old
sed -i 's/$/\r/' "$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m crlf
BUMP_ARGS="--drop packages/dodo-x/b-old"
bump 0.4.2
[ "$rc" = 0 ] && [ "$(grep -c "$(printf '\r')\$" "$d/brand/theme-targets.json")" = 3 ] && r=0 || r=1
holds "--drop keeps the line ends of a CRLF targets file" "$r"
BUMP_ARGS=''
# A target whose output is not ASCII.
reset '#101010' '' old
git -C "$d" mv packages/dodo-x/b-old.in packages/dodo-x/b-é.in && git -C "$d" mv packages/dodo-x/b-old packages/dodo-x/b-é
sed -i 's|packages/dodo-x/b-old|packages/dodo-x/b-é|g' "$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "not ascii"
BUMP_ARGS="--drop packages/dodo-x/b-é"
bump 0.4.2
[ "$rc" = 0 ] && [ ! -e "$d/packages/dodo-x/b-é" ] && r=0 || r=1
holds "--drop finds a target whose output is not ASCII" "$r"
BUMP_ARGS=''
# A template with a line break in its name, and a target without a template.
reset '#101010' '' old
python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["targets"][1]["template"]="packages/dodo-x/b\nold.in"; json.dump(d,open(p,"w"))' "$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "line break"
BUMP_ARGS="--drop packages/dodo-x/b-old"
refused "--drop with a template named with a line break is refused" 0.4.2 1 "names a template with a line break"
reset '#101010' '' old
python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); del d["targets"][1]["template"]; json.dump(d,open(p,"w"))' "$d/brand/theme-targets.json"
git -C "$d" commit -q -a -m "no template"
BUMP_ARGS="--drop packages/dodo-x/b-old"
refused "--drop with a target without a template: could not read" 0.4.2 2 "cannot be read"
# The hint: the bare name inside the package (an install path), and no kept file by a prefix.
reset '#101010' '' old
printf '%s\n' 'chmod 0755 debian/tmp/usr/share/dodo-x/b-old' >"$d/packages/dodo-x/rules"
printf '%s\n' 'packages/dodo-x/b-older keep' >"$d/packages/other-kinds"
git -C "$d" add -A && git -C "$d" commit -q -m "more names"
BUMP_ARGS="--drop packages/dodo-x/b-old"
bump 0.4.2
grep -q "still named in:.*packages/dodo-x/rules" "$work/out" && r=0 || r=1
holds "--drop names a file of the package that names a dropped file by its bare name" "$r"
! grep -q "still named in:.*packages/other-kinds" "$work/out" && [ "$rc" = 0 ] && r=0 || r=1
holds "--drop names no file that names only a longer path the dropped one begins" "$r"
BUMP_ARGS=''
# A dropped target's template edited while the release is fetched: nothing written.
reset '#101010' '' old
BUMP_ARGS="--drop packages/dodo-x/b-old"
STUB_CURL_DURING='echo kept >>packages/dodo-x/b-old.in'
export STUB_CURL_DURING
refused "a dropped template changed while the release was fetched: nothing written" 0.4.2 1 "changed while the release was fetched" " M packages/dodo-x/b-old.in"
BUMP_ARGS=''

echo "test-chamarel-bump: $failures failed"
[ "$failures" = 0 ]
