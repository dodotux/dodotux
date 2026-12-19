#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests tools/check-chamarel.sh on a throwaway tree of its own: a copy of the script, the pin
# (packages/chamarel-theme/upstream), the terminal themes' pin, the chamarel line of the icon theme's
# components, the three changelogs and brand/chamarel/. curl is a stub that hands over a release archive made here (or fails), so nothing
# is downloaded. Each case breaks one thing and wants the script's exit and the text it must say.
#
# Usage: tools/test-check-chamarel.sh   exit 0 when every case behaves, 1 otherwise, 2 could not test
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
for t in sha256sum tar; do
	command -v "$t" >/dev/null || { echo "test-check-chamarel: $t is missing: tested nothing" >&2; exit 2; }
done
work=$(mktemp -d "${TMPDIR:-/tmp}/test-check-chamarel.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
url=https://github.com/dodotux/chamarel/releases/download/v0.4.1/chamarel-0.4.1.tar.gz

# The stub curl: the archive named by $STUB_ARCHIVE goes to the file after -o; STUB_FAIL makes it fail
# as curl does when the server refuses (22).
mkdir -p "$work/bin"
cat >"$work/bin/curl" <<'EOF'
#!/bin/sh
[ -z "${STUB_FAIL:-}" ] || exit 22
out=
while [ $# -gt 0 ]; do
	case $1 in -o) out=$2; shift ;; esac
	shift
done
cp "$STUB_ARCHIVE" "$out"
EOF
chmod +x "$work/bin/curl"

# <dir>: a release archive of the files in <dir>/chamarel-0.4.1/, its sum in $sum.
archive() {
	tar -czf "$work/release.tar.gz" -C "$1" chamarel-0.4.1
	sum=$(sha256sum "$work/release.tar.gz") sum=${sum%% *}
}

# A clean tree: the release's two files in brand/chamarel/, both pins and the chamarel line naming the
# archive and its sum, the three changelogs at 0.4.1-1.
reset() {
	rm -rf "$work/t" "$work/r"
	mkdir -p "$work/r/chamarel-0.4.1/tools" "$work/t/tools" "$work/t/brand/chamarel/tools" \
		"$work/t/packages/chamarel-theme/debian" "$work/t/packages/chamarel-icon-theme/debian" \
		"$work/t/packages/chamarel-terminal-theme/debian"
	printf '{ "brand": {} }\n' >"$work/r/chamarel-0.4.1/palette.json"
	printf 'print("theme")\n' >"$work/r/chamarel-0.4.1/tools/theme.py"
	printf 'not taken\n' >"$work/r/chamarel-0.4.1/README.md"
	archive "$work/r"
	cp "$root/tools/check-chamarel.sh" "$work/t/tools/"
	cp "$work/r/chamarel-0.4.1/palette.json" "$work/t/brand/chamarel/"
	cp "$work/r/chamarel-0.4.1/tools/theme.py" "$work/t/brand/chamarel/tools/"
	printf '# the release\nurl %s\nsha256 %s\n' "$url" "$sum" >"$work/t/packages/chamarel-theme/upstream"
	printf '# the same release\nurl %s\nsha256 %s\n' "$url" "$sum" >"$work/t/packages/chamarel-terminal-theme/upstream"
	printf '# the releases\nkora 2.0.6 https://example.org/v2.0.6.tar.gz %s\nchamarel 0.4.1 %s %s\n' "$sum" "$url" "$sum" \
		>"$work/t/packages/chamarel-icon-theme/components"
	for p in chamarel-theme chamarel-terminal-theme chamarel-icon-theme; do
		printf '%s (0.4.1-1) unstable; urgency=medium\n\n  * New release.\n' "$p" >"$work/t/packages/$p/debian/changelog"
	done
	unset STUB_FAIL
}

fail() {
	echo "FAIL $1"
	failures=$((failures + 1))
}

# <label> <want exit> <text the output must hold>
check() {
	STUB_ARCHIVE="$work/release.tar.gz" PATH="$work/bin:$PATH" sh "$work/t/tools/check-chamarel.sh" >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = "$2" ] && grep -qF -- "$3" "$work/out"; then
		echo "PASS $1"
	else
		fail "$1 (exit $rc, wanted $2 with \"$3\"): $(tail -n 2 "$work/out" | tr '\n' ' ')"
	fi
	reset
}

# <file> <sed expression>: edit a file of the tree in place.
ed_() { sed "$2" "$work/t/$1" >"$work/x" && mv "$work/x" "$work/t/$1"; }

reset
check "one release, whole, passes" 0 "take Chamarel 0.4.1, whole"
ed_ packages/chamarel-theme/upstream 's|^url .*|url https://example.org/chamarel-0.4.1.tar.gz|'
check "a pin that is no release file of Chamarel is refused" 1 "url is not a release file of Chamarel"
ed_ packages/chamarel-theme/upstream 's|^sha256 .*|sha256 abc|'
check "a pin whose sum is not 64 hex digits is refused" 1 "sha256 is not 64 hex digits"
ed_ packages/chamarel-theme/upstream "s|^sha256 .*|sha256 $(printf 'g%.0s' $(seq 64))|"
check "a pin whose sum is 64 characters, not all hex, is refused" 1 "sha256 is not 64 hex digits"
ed_ packages/chamarel-icon-theme/components 's|^chamarel 0.4.1 https://github.com/dodotux/chamarel/releases/download/v0.4.1|chamarel 0.4.1 https://github.com/dodotux/chamarel/releases/download/v0.4.0|'
check "a chamarel line with another url is refused" 1 "the chamarel line is not 'chamarel 0.4.1'"
ed_ packages/chamarel-icon-theme/components 's|^\(chamarel .* \)[0-9a-f]*$|\10000000000000000000000000000000000000000000000000000000000000000|'
check "a chamarel line with another sum is refused" 1 "the chamarel line is not 'chamarel 0.4.1'"
ed_ packages/chamarel-icon-theme/components 's|^chamarel 0.4.1 |chamarel 0.4.0 |'
check "a chamarel line with another version is refused" 1 "the chamarel line is not 'chamarel 0.4.1'"
ed_ packages/chamarel-icon-theme/components '/^chamarel /d'
check "components without a chamarel line is refused" 1 "needs exactly one 'chamarel' line, has 0"
ed_ packages/chamarel-icon-theme/components 'p'
check "components with two chamarel lines is refused" 1 "needs exactly one 'chamarel' line, has 2"
ed_ packages/chamarel-theme/debian/changelog '1s/(0.4.1-1)/(0.4.0-1)/'
check "the theme's changelog at another version is refused" 1 "packages/chamarel-theme/debian/changelog: the latest entry is '0.4.0-1'"
ed_ packages/chamarel-icon-theme/debian/changelog '1s/(0.4.1-1)/(0.4.1-2)/'
check "the icon theme's changelog at another version is refused" 1 "packages/chamarel-icon-theme/debian/changelog: the latest entry is '0.4.1-2'"
ed_ packages/chamarel-terminal-theme/debian/changelog '1s/(0.4.1-1)/(0.4.0-1)/'
check "the terminal themes' changelog at another version is refused" 1 "packages/chamarel-terminal-theme/debian/changelog: the latest entry is '0.4.0-1'"
ed_ packages/chamarel-terminal-theme/upstream 's|/v0.4.1/chamarel-0.4.1|/v0.4.0/chamarel-0.4.0|'
check "a terminal themes' pin with another url is refused" 1 "packages/chamarel-terminal-theme/upstream: url and sha256 are not those of packages/chamarel-theme/upstream"
ed_ packages/chamarel-terminal-theme/upstream 's|^sha256 .*|sha256 0000000000000000000000000000000000000000000000000000000000000000|'
check "a terminal themes' pin with another sum is refused" 1 "packages/chamarel-terminal-theme/upstream: url and sha256 are not those of packages/chamarel-theme/upstream"
ed_ packages/chamarel-terminal-theme/upstream 'p'
check "a terminal themes' pin naming the release twice is refused" 1 "packages/chamarel-terminal-theme/upstream: url and sha256 are not those of packages/chamarel-theme/upstream"
rm "$work/t/packages/chamarel-terminal-theme/upstream"
check "no terminal themes' pin is refused" 1 "packages/chamarel-terminal-theme/upstream is missing"
printf 'x\n' >"$work/t/brand/chamarel/notes.txt"
check "a file beside the copy is refused" 1 "must hold palette.json and tools/theme.py alone"
rm "$work/t/brand/chamarel/tools/theme.py"
check "a copy without theme.py is refused" 1 "must hold palette.json and tools/theme.py alone"
printf ' ' >>"$work/t/brand/chamarel/palette.json"
check "a copy of palette.json that is not the release's is refused" 1 "brand/chamarel/palette.json is not the file of release 0.4.1"
printf '# edited\n' >>"$work/t/brand/chamarel/tools/theme.py"
check "a copy of theme.py that is not the release's is refused" 1 "brand/chamarel/tools/theme.py is not the file of release 0.4.1"
# A download of other bytes than the pin's: the archive changes after the pin was written.
printf 'other\n' >>"$work/r/chamarel-0.4.1/README.md"
archive "$work/r"
check "a download whose sum is not the pin's is refused" 1 "sha256 differs from packages/chamarel-theme/upstream"
STUB_FAIL=1
export STUB_FAIL
check "a download that fails: could not check" 2 "could not download"
# A release without theme.py, pinned as it is.
rm "$work/r/chamarel-0.4.1/tools/theme.py"
archive "$work/r"
ed_ packages/chamarel-theme/upstream "s|^sha256 .*|sha256 $sum|"
ed_ packages/chamarel-terminal-theme/upstream "s|^sha256 .*|sha256 $sum|"
ed_ packages/chamarel-icon-theme/components "s|^\(chamarel .* \)[0-9a-f]*\$|\1$sum|"
check "a release without the file is refused by its name" 1 "the release 0.4.1 holds no chamarel-0.4.1/tools/theme.py"

echo "test-check-chamarel: $failures failed"
[ "$failures" = 0 ]
