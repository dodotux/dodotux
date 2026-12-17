#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests what lets a packages run build only what changed, on trees of its own:
#   - packages/ci-plan.sh in a throwaway git repository with packages aa (test-with bb, a comment
#     naming mm, no newline at the end), bb (test-with "cc" and a tab), cc, mm, dd (brand.list
#     names svg/x.svg) and ll (a link packages/ll/patches to ll-src/patches, written with ., .. and
#     an empty part) - test-with leads against the order of the names, so a package two steps away
#     takes a second pass - and a copy of Chamarel's palette whose own targets name only a file outside
#     packages/, its targets file here outputs in aa, bb and cc (the theme writes into aa, bb and cc), against a stand-in gh that answers runs from a file through jq, as gh -q
#     does;
#   - packages/ci-check-taken.sh on a directory like the one packages/build.sh leaves.
#
# Usage: packages/test-ci-plan.sh   exit 0 when every case behaves, 1 otherwise; 2 when git, jq or
#        sha256sum is missing (the stand-in gh needs jq).
set -eu
export LC_ALL=C
# The scripts read these: the cases set them, never the caller's environment.
unset GITHUB_REPOSITORY GITHUB_OUTPUT GITHUB_ACTIONS DODOTUX_GH_TIMEOUT GH_FAIL GH_SLEEP GH_RAW
for t in git jq sha256sum; do
	command -v "$t" >/dev/null 2>&1 || { echo "test-ci-plan: $t is missing: nothing tested" >&2; exit 2; }
done
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/test-ci-plan.XXXXXX")
trap 'chmod -R u+rwX "$work" 2>/dev/null; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }
sh=$(command -v sh)

# The stand-in gh: records its arguments, answers the runs in $GH_RUNS through the -q query (GH_RAW:
# the lines of that file as they are); with GH_FAIL it answers them and fails all the same.
mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$GH_LOG"
[ -z "${GH_SLEEP:-}" ] || sleep "$GH_SLEEP"
q=.
while [ "$#" -gt 0 ]; do case $1 in -q) q=$2; shift 2 ;; *) shift ;; esac; done
if [ -n "${GH_RAW:-}" ]; then cat "$GH_RAW"; else jq -r "$q" "$GH_RUNS" || exit 1; fi
[ -z "${GH_FAIL:-}" ] || { echo "gh: HTTP 502" >&2; exit 1; }
EOF
chmod +x "$work/bin/gh"
# <dir> <tool>...: a directory of links to these tools only, for a PATH without the others.
only() { d=$1; shift; mkdir -p "$d"; for t in "$@"; do ln -sf "$(command -v "$t")" "$d/$t"; done; }

r=$work/r
g() { git -C "$r" "$@"; }
put() { mkdir -p "$(dirname "$r/$1")" && printf 'x\n' >"$r/$1"; }
# A fresh repository with one commit, $base0; no runs.
fresh() {
	rm -rf "$r" && mkdir -p "$r/packages"
	g init -q -b dev
	g config user.name test && g config user.email test@example.invalid && g config commit.gpgsign false
	cp "$root/packages/ci-plan.sh" "$root/packages/ci-check-taken.sh" "$root/packages/brand-list.sh" "$r/packages/"
	for f in packages/build.sh packages/ci-take-artifacts.sh packages/README.md packages/file-kinds \
		packages/watch.sh packages/watch-build.sh packages/test-zz.sh \
		packages/aa/f packages/bb/f packages/cc/f packages/mm/f packages/dd/f packages/ll/f \
		ll-src/patches/0001.patch labwc/tools/probe.c labwc/README \
		brand/svg/x.svg brand/png/y.png brand/chamarel/palette.json brand/theme-targets.json brand/chamarel/tools/theme.py \
		site/index.html docs/d.md apt/release.sh tools/t.sh .githooks/pre-commit \
		.github/workflows/packages.yml .github/workflows/lint.yml \
		README.md CONTRIBUTING.md AUTHORS LICENSE .gitignore .shellcheckrc checks.conf; do
		put "$f"
	done
	printf '# mm is not one of them\nbb' >"$r/packages/aa/test-with"
	printf 'cc\t\n' >"$r/packages/bb/test-with"
	printf 'svg/x.svg\n' >"$r/packages/dd/brand.list"
	printf '%s\n' '{ "targets": [ { "output": "theme/frames-light" } ] }' >"$r/brand/chamarel/palette.json"
	printf '%s\n' '{ "targets": [ { "output": "packages/aa/f" }, { "output": "packages/bb/f" }, { "output": "packages/cc/f" } ] }' >"$r/brand/theme-targets.json"
	ln -s ./..//../ll-src/patches "$r/packages/ll/patches"
	g add -A && g commit -q -m base
	base0=$(g rev-parse HEAD)
	printf '[]\n' >"$work/runs"
}
# <path of a JSON object>: change it and keep it JSON (a key added at its start), commit.
jchange() { sed 's/^{/{ "n": 1,/' "$r/$1" >"$r/$1.new" && mv "$r/$1.new" "$r/$1" && g add -A && g commit -q -m change; }
# <path> <text>: put the text in place of the file, commit.
rewrite() { printf '%s\n' "$2" >"$r/$1" && g add -A && g commit -q -m change; }
# <path>...: change each (a new line), commit; HEAD is the new commit.
change() {
	for c in "$@"; do mkdir -p "$(dirname "$r/$c")" && echo y >>"$r/$c"; done
	g add -A && g commit -q -m change
}
# <id> <commit> <event> <age in days> <success|failure|cancelled|in_progress>...: the runs gh answers,
# in the order given.
runs() {
	printf '[]\n' >"$work/runs"
	while [ "$#" -ge 5 ]; do
		jq --argjson id "$1" --arg sha "$2" --arg ev "$3" --argjson age "$4" --arg st "$5" \
			'. + [{databaseId: $id, headSha: $sha, event: $ev, createdAt: (now - $age * 86400 | floor | todate),
			status: (if $st == "in_progress" then $st else "completed" end),
			conclusion: (if $st == "in_progress" then "" else $st end)}]' \
			"$work/runs" >"$work/runs.new" && mv "$work/runs.new" "$work/runs"
		shift 5
	done
}
# <label> <event> <want base> <want build: packages between spaces, or "all"> <want retest>
# [<pattern of the output>]. Runs ci-plan.sh on HEAD as CI does and compares base=, build= and retest=
# of its output file.
all=" aa bb cc dd ll mm "
plan() {
	label=$1 ev=$2 wbase=$3 wbuild=$4 wretest=$5 pat=${6:-}
	[ "$wbuild" != all ] || wbuild=$all
	: >"$work/ghout" && : >"$work/ghlog"
	(cd "$r" && env GITHUB_REPOSITORY=owner/name GITHUB_OUTPUT="$work/ghout" GH_LOG="$work/ghlog" \
		GH_RUNS="$work/runs" PATH="$work/bin:$PATH" sh packages/ci-plan.sh "$ev" "$(git rev-parse HEAD)") \
		>"$work/out" 2>&1 && rc=0 || rc=$?
	gbase=$(sed -n 's/^base=//p' "$work/ghout")
	gbuild=$(sed -n 's/^build=//p' "$work/ghout")
	gretest=$(sed -n 's/^retest=//p' "$work/ghout")
	if [ "$rc" = 0 ] && [ "$gbase" = "$wbase" ] && [ "$gbuild" = "$wbuild" ] && [ "$gretest" = "$wretest" ] &&
		{ [ -z "$pat" ] || grep -qF -- "$pat" "$work/out"; }; then ok "$label"
	else bad "$label: exit $rc, base '$gbase' build '$gbuild' retest '$gretest', want '$wbase' '$wbuild' '$wretest'${pat:+ and [$pat]}; $(tail -n 1 "$work/out")"; fi
}
# <label> <want exit> <pattern or empty> <args...>: ci-plan.sh as called, without GITHUB_OUTPUT.
raw() {
	label=$1 want=$2 pat=$3; shift 3
	(cd "$r" && env GITHUB_REPOSITORY="${repo-owner/name}" GH_LOG="$work/ghlog" GH_RUNS="$work/runs" \
		PATH="$work/bin:$PATH" sh packages/ci-plan.sh "$@") >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = "$want" ] && { [ -z "$pat" ] || grep -qF -- "$pat" "$work/out"; }; then ok "$label"
	else bad "$label: exit $rc, want $want${pat:+ and [$pat]}; $(tail -n 1 "$work/out")"; fi
}
ago() { jq -nr --argjson d "$1" 'now - $d * 86400 | floor | todate'; }

echo "== what changed builds; the rest is taken from the base run"
fresh
change packages/mm/f
runs 7 "$base0" push 1 success
plan "a change in a package nothing depends on builds it alone" push 7 " mm " " "
plan "... and says where the rest come from" push 7 " mm " " " "take from run 7: aa bb cc dd ll"
if grep -qF -- "--workflow packages.yml" "$work/ghlog" && grep -qF -- "--branch dev" "$work/ghlog" &&
	grep -qF -- "-R owner/name" "$work/ghlog"; then
	ok "... asking for the packages runs on dev of this repository"
else bad "... asking for the packages runs on dev of this repository: $(cat "$work/ghlog")"; fi
fresh
change packages/cc/f
runs 7 "$base0" push 1 success
plan "a change in a package builds it and tests again every package whose test-with leads to it, however deep" push 7 " cc " " aa bb "
plan "... and says which are tested again" push 7 " cc " " aa bb " "of those, test again: aa bb"
fresh
change packages/cc/f packages/aa/f
runs 7 "$base0" push 1 success
plan "a package that builds is not tested again besides" push 7 " aa cc " " bb "
fresh
change packages/bb/f
runs 7 "$base0" push 1 success
plan "a test-with whose last line has no newline is read to the end" push 7 " bb " " aa "
fresh
change packages/bb/test-with
runs 7 "$base0" push 1 success
plan "a change of a test-with list is a change of its package" push 7 " bb " " aa "
fresh
change ll-src/patches/0001.patch
runs 7 "$base0" push 1 success
plan "a change where a link of a package leads builds that package" push 7 " ll " " "
# <link> <target>: a link in the base commit; base0 is that commit.
linkbase() { ln -s "$2" "$r/$1" && g add -A && g commit -q -m link && base0=$(g rev-parse HEAD); }
fresh
linkbase packages/mm/cc ../cc
change packages/cc/f
runs 7 "$base0" push 1 success
plan "a link to another package: a change there builds both" push 7 " cc mm " " aa bb "
fresh
linkbase packages/mm/x.svg ../../brand/svg/x.svg
change brand/svg/x.svg
runs 7 "$base0" push 1 success
plan "a link to a brand file another package lists: a change there builds both" push 7 " dd mm " " "
fresh
linkbase packages/mm/p.json ../../brand/chamarel/palette.json
jchange brand/chamarel/palette.json
runs 7 "$base0" push 1 success
plan "a link to the palette: a change of it builds that package and those the theme writes into" push 7 " aa bb cc mm " " "
fresh
linkbase packages/mm/root ../..
change site/index.html
runs 7 "$base0" push 1 success
plan "a link to the top of the repository: every package builds, and says why" push "" all " " "leads to the top of the repository"
fresh
printf 'svg/x.svg \n' >"$r/packages/dd/brand.list" && g add -A && g commit -q -m list && base0=$(g rev-parse HEAD)
change brand/svg/x.svg
runs 7 "$base0" push 1 success
plan "a brand.list brand-list.sh refuses: every package builds, and says why" push "" all " " "refused by packages/brand-list.sh"
fresh
g rm -q brand/svg/x.svg && g commit -q -m gone
runs 7 "$base0" push 1 success
plan "a listed brand file that is gone: every package builds" push "" all " "
fresh
change brand/svg/x.svg
runs 7 "$base0" push 1 success
plan "a brand file a brand.list names builds that package" push 7 " dd " " "
fresh
change brand/png/y.png
runs 7 "$base0" push 1 success
plan "a brand file no brand.list names builds nothing" push 7 " " " "
fresh
change site/index.html docs/d.md apt/release.sh tools/t.sh .githooks/pre-commit labwc/tools/probe.c \
	.github/workflows/lint.yml README.md CONTRIBUTING.md AUTHORS LICENSE .gitignore .shellcheckrc checks.conf \
	packages/README.md packages/file-kinds packages/watch.sh packages/watch-build.sh packages/test-zz.sh
runs 7 "$base0" push 1 success
plan "paths that reach no package build nothing: every package from the base run" push 7 " " " " "build: nothing"
fresh
runs 7 "$base0" push 1 success
plan "no change since the base run builds nothing" push 7 " " " "
fresh
g mv packages/aa/f packages/mm/g && g commit -q -m move
runs 7 "$base0" push 1 success
plan "a file moved from one package to another builds both" push 7 " aa mm " " "
fresh
change packages/cc/f
change packages/dd/f
runs 7 "$base0" push 1 success
plan "every commit since the base run counts, not only the last" push 7 " cc dd " " aa bb "

echo "== which run is the base"
fresh
change packages/aa/f
mid=$(g rev-parse HEAD)
change packages/mm/f
runs 5 "$base0" push 2 success 8 "$mid" workflow_dispatch 1 success
plan "the newest green run in the history is the base, in whatever order GitHub lists them" push 8 " mm " " "
fresh
g checkout -q -b side && change packages/dd/f && side=$(g rev-parse HEAD) && g checkout -q dev
change packages/mm/f
runs 9 "$side" push 0 success 5 "$base0" push 2 success
plan "a newer green run whose commit is not in the history is passed over" push 5 " mm " " "
fresh
change packages/mm/f
runs 9 0123456789abcdef0123456789abcdef01234567 push 0 success 5 "$base0" push 2 success
plan "a run of a commit this repository does not have is passed over" push 5 " mm " " "
fresh
change packages/mm/f
runs 9 "$base0" pull_request 0 success 6 "$base0" schedule 0 success 5 "$base0" push 2 success
plan "only push and manual runs can be the base" push 5 " mm " " "
fresh
change packages/mm/f
runs 9 "$base0" push 0 failure 8 "$base0" push 0.1 in_progress 5 "$base0" push 2 success
plan "a red or running run is never the base" push 5 " mm " " "
for st in failure cancelled in_progress; do
	fresh
	change packages/aa/f
	mid=$(g rev-parse HEAD)
	change packages/mm/f
	runs 8 "$mid" workflow_dispatch 0.5 "$st" 7 "$base0" push 1 success
	plan "a manual run after the base that is $st: every package builds, and says why" push "" all " " "manual run 8, after the base run 7, is $st"
done
fresh
change packages/mm/f
runs 7 "$base0" push 1 success 6 "$base0" workflow_dispatch 2 failure
plan "a red manual run before the base does not count" push 7 " mm " " "
fresh
change packages/aa/f
mid=$(g rev-parse HEAD)
change packages/mm/f
runs 8 "$mid" push 0.5 failure 7 "$base0" push 1 success
plan "a red push run after the base does not count" push 7 " aa mm " " "
fresh
change packages/aa/f
mid=$(g rev-parse HEAD)
change packages/mm/f
runs 9 "$mid" workflow_dispatch 0.2 success 8 "$mid" workflow_dispatch 0.5 failure 7 "$base0" push 1 success
plan "a green manual run after a red one is the base again" push 9 " mm " " "
fresh
g checkout -q -b side && change packages/dd/f && side=$(g rev-parse HEAD) && g checkout -q dev
change packages/mm/f
runs 5 "$side" push 6 success 9 "$base0" push 8 success
plan "a run older than 7 days cannot be the base, even the only one in the history: every package builds, and says why" push "" all " " "no green push or manual packages run of the last 7 days"

echo "== every package builds"
# fresh and change use f and c: the loop has a name of its own.
for into in packages/build.sh packages/ci-take-artifacts.sh packages/ci-plan.sh .github/workflows/packages.yml \
	brand/tools/export.py; do
	fresh
	change "$into"
	runs 7 "$base0" push 1 success
	plan "$into changed: every package builds, as a path that goes into every build" push "" all " " "$into changed: it goes into every build"
done

echo "== the theme: the packages it writes into"
for into in brand/chamarel/palette.json brand/theme-targets.json; do
	fresh
	jchange "$into"
	runs 7 "$base0" push 1 success
	plan "$into changed: the packages the theme writes into build, no other" push 7 " aa bb cc " " " "it writes into aa bb cc"
done
fresh
change brand/chamarel/tools/theme.py
runs 7 "$base0" push 1 success
plan "brand/chamarel/tools/theme.py changed: the packages the theme writes into build, no other" push 7 " aa bb cc " " "
fresh
rewrite brand/chamarel/palette.json '{ "targets": [ { "output": "site/theme.css" } ] }'
runs 7 "$base0" push 1 success
plan "the palette's own targets are Chamarel's: not read, only the packages of brand/theme-targets.json build" push 7 " aa bb cc " " "
fresh
printf 'chamarel/palette.json\n' >"$r/packages/dd/brand.list" && g add -A && g commit -q -m list && base0=$(g rev-parse HEAD)
jchange brand/chamarel/palette.json
runs 7 "$base0" push 1 success
plan "a palette a brand.list names builds that package too" push 7 " aa bb cc dd " " "
fresh
printf 'raise SystemExit(3)\n' >"$r/json.py" && g add -A && g commit -q -m json && base0=$(g rev-parse HEAD)
jchange brand/chamarel/palette.json
runs 7 "$base0" push 1 success
plan "a json.py at the top of the repository is not what reads the theme" push 7 " aa bb cc " " "
fresh
change brand/theme-targets.json
runs 7 "$base0" push 1 success
plan "a targets file that is no JSON: every package builds, and says why" push "" all " " "the outputs of the theme cannot be read"
fresh
rewrite brand/theme-targets.json '{ "list": [] }'
runs 7 "$base0" push 1 success
plan "a targets file without targets: every package builds" push "" all " " "the outputs of the theme cannot be read"
fresh
rewrite brand/theme-targets.json '{ "targets": [ { "output": 7 } ] }'
runs 7 "$base0" push 1 success
plan "an output that is no path: every package builds" push "" all " " "the outputs of the theme cannot be read"
fresh
rewrite brand/theme-targets.json '{ "targets": [ { "output": "site/theme.css" } ] }'
runs 7 "$base0" push 1 success
plan "an output outside packages/: every package builds, and names it" push "" all " " "the theme writes site/theme.css, outside packages/"
fresh
rewrite brand/theme-targets.json '{ "targets": [ { "output": "packages/zz/f" } ] }'
runs 7 "$base0" push 1 success
plan "an output in no package: every package builds, and names it" push "" all " " "packages/zz is no package"
fresh
rewrite brand/theme-targets.json '{ "targets": [] }'
runs 7 "$base0" push 1 success
plan "a theme without outputs: every package builds" push "" all " " "the theme lists no output"
fresh
jchange brand/chamarel/palette.json
runs 7 "$base0" push 1 success
only "$work/nopy" git basename dirname tr head timeout jq sh sed
ln -sf "$work/bin/gh" "$work/nopy/gh"
: >"$work/ghout"
(cd "$r" && env GITHUB_REPOSITORY=owner/name GITHUB_OUTPUT="$work/ghout" GH_LOG="$work/ghlog" GH_RUNS="$work/runs" \
	PATH="$work/nopy" "$sh" packages/ci-plan.sh push HEAD) >"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 0 ] && grep -qx "build=$all" "$work/ghout" && grep -qF "python3 is missing" "$work/out"; then
	ok "python3 missing when the theme changed: every package builds, and says so"
else bad "python3 missing when the theme changed: every package builds, and says so: exit $rc; $(tail -n 1 "$work/out")"; fi

fresh
change newdir/f
runs 7 "$base0" push 1 success
plan "a path this script does not know: every package builds, and it is named" push "" all " " "newdir/f changed, and this script does not know"
fresh
change NEWS
runs 7 "$base0" push 1 success
plan "a file at the top it does not know: every package builds" push "" all " "
fresh
change labwc/README
runs 7 "$base0" push 1 success
plan "a file of labwc/ outside its tools: every package builds" push "" all " "
fresh
change packages/newscript.sh
runs 7 "$base0" push 1 success
plan "a new file at the top of packages/: every package builds" push "" all " "
fresh
g rm -q -r packages/dd && g commit -q -m gone
runs 7 "$base0" push 1 success
plan "a package that is gone: every package there is builds" push "" " aa bb cc ll mm " " "
fresh
printf 'x\n' >"$r/packages/mm/a
b" && g add -A && g commit -q -m odd
runs 7 "$base0" push 1 success
plan "a changed path git quotes: every package builds, and says why" push "" all " " "git had to quote"
fresh
g config core.quotePath false
printf 'x\n' >"$r/packages/mm/$(printf 'n\303\251')" && g add -A && g commit -q -m accent
runs 7 "$base0" push 1 success
plan "a changed path with bytes beyond ASCII: every package builds, whatever core.quotePath says" push "" all " "
fresh
ln -s /etc "$r/packages/mm/out" && g add -A && g commit -q -m out
runs 7 "$base0" push 1 success
plan "a link of a package to an absolute path: every package builds" push "" all " "
fresh
ln -s ../../../elsewhere "$r/packages/mm/up" && g add -A && g commit -q -m up
runs 7 "$base0" push 1 success
plan "a link of a package that climbs out of the repository: every package builds" push "" all " "
# The link is there before the base run, so only its name, not a changed path, can say so.
fresh
ln -s ../../ll-src "$r/packages/mm/a
b" && g add -A && g commit -q -m oddlink
base1=$(g rev-parse HEAD)
change packages/mm/f
runs 7 "$base1" push 1 success
plan "a link whose name git quotes: every package builds" push "" all " "
fresh
change packages/mm/f
runs 7 "$base0" push 1 success
plan "a manual start (the watch's rebuilds): every package builds" workflow_dispatch "" all " "
plan "a pull request: every package builds" pull_request "" all " "
fresh
change packages/mm/f
plan "no green run at all: every package builds, and says why" push "" all " " "no green push or manual packages run"
runs 7 "$base0" push 1 success
GH_FAIL=1 plan "gh fails after an answer: every package builds, and says gh failed" push "" all " " "cannot read the runs"
GH_SLEEP=3 DODOTUX_GH_TIMEOUT=1 plan "gh does not answer in time: every package builds, and says so" push "" all " " "did not answer"
only "$work/nogh" git basename dirname tr head timeout
: >"$work/ghout"
(cd "$r" && env GITHUB_REPOSITORY=owner/name GITHUB_OUTPUT="$work/ghout" PATH="$work/nogh" "$sh" packages/ci-plan.sh push HEAD) \
	>"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 0 ] && grep -qx "build=$all" "$work/ghout" && grep -qF "gh is missing" "$work/out"; then
	ok "gh missing: every package builds, and says so"
else bad "gh missing: every package builds, and says so: exit $rc; $(tail -n 1 "$work/out")"; fi
# A bad run first, a good older run after it: the whole answer is refused, not only that line.
badrun() { # <databaseId as JSON> <headSha>
	jq -n --argjson id "$1" --arg sha "$2" --arg good "$base0" --arg t0 "$(ago 0)" --arg t1 "$(ago 1)" \
		'[{databaseId: $id, headSha: $sha, event: "push", createdAt: $t0, status: "completed", conclusion: "success"},
		  {databaseId: 5, headSha: $good, event: "push", createdAt: $t1, status: "completed", conclusion: "success"}]' >"$work/runs"
}
badrun '"7x"' "$base0"
plan "a run id that is not a number: every package builds" push "" all " "
badrun 7 "zz$(printf %s "$base0" | cut -c3-)"
plan "a commit that is not hexadecimal: every package builds" push "" all " "
badrun 7 "$(printf %s "$base0" | cut -c2-)"
plan "a commit of 39 digits: every package builds" push "" all " "
badrun 7 "$(printf '\033[31m')$base0"
plan "an answer with control characters: every package builds" push "" all " "
if grep -q "$(printf '\033')" "$work/out"; then bad "... and none of them is printed"; else ok "... and none of them is printed"; fi
# Lines as they are, a good run after each bad one: the whole answer is refused, not only that line.
good="B 5 $base0 $(jq -nr 'now - 86400 | floor')"
answer() { printf '%s\n%s\n' "$1" "$good" >"$work/raw"; }
answer "B 7 $base0 12x"
GH_RAW="$work/raw" plan "a run time that is not a number: every package builds" push "" all " "
answer "W 8 1 Failure"
GH_RAW="$work/raw" plan "a run state that is not a word: every package builds" push "" all " "
answer "W 8 1x failure"
GH_RAW="$work/raw" plan "a manual run time that is not a number: every package builds" push "" all " "
answer "W 8x 1 failure"
GH_RAW="$work/raw" plan "a manual run id that is not a number: every package builds" push "" all " "
answer "X 7 $base0 1"
GH_RAW="$work/raw" plan "a line of another kind: every package builds" push "" all " "
answer "B 7 $base0 1 more"
GH_RAW="$work/raw" plan "a line of five words: every package builds" push "" all " "
answer ""
GH_RAW="$work/raw" plan "the raw answer of a good run is read" push 5 " mm " " "
fresh
change packages/aa/f packages/bb/f packages/cc/f packages/dd/f packages/ll/f packages/mm/f
runs 7 "$base0" push 1 success
plan "every package changed: every package builds, no base" push "" all " "

echo "== bad calls"
fresh
runs 7 "$base0" push 1 success
raw "a wrong call: could not" 2 "usage:" push HEAD more
raw "not a commit: could not" 2 "is not a commit" push nosuchcommit
repo='' raw "GITHUB_REPOSITORY empty: could not" 2 "GITHUB_REPOSITORY is empty" push HEAD
raw "without GITHUB_OUTPUT base= and build= are printed" 0 "build= " push HEAD
if grep -qx 'base=7' "$work/out"; then ok "... base= too"; else bad "... base= too: $(tail -n 2 "$work/out")"; fi
if grep -qx 'retest= ' "$work/out"; then ok "... retest= too"; else bad "... retest= too: $(tail -n 2 "$work/out")"; fi
(cd "$r" && env GITHUB_REPOSITORY=owner/name GITHUB_OUTPUT="$work/nowhere/out" GH_LOG="$work/ghlog" GH_RUNS="$work/runs" \
	PATH="$work/bin:$PATH" sh packages/ci-plan.sh push HEAD) >"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 2 ] && grep -qF "cannot write to" "$work/out"; then ok "an output file that cannot be written: could not"
else bad "an output file that cannot be written: could not: exit $rc; $(tail -n 1 "$work/out")"; fi
GITHUB_ACTIONS=true raw "in GitHub Actions a refusal is an annotation" 2 "::error::ci-plan:" push nosuchcommit
mkdir "$r/packages/Bad"
raw "a directory under packages/ not named like a package: could not" 2 "not a package name" push HEAD
rm -r "$r/packages/Bad" "$r/packages/aa" "$r/packages/bb" "$r/packages/cc" "$r/packages/dd" "$r/packages/ll" "$r/packages/mm"
raw "no packages at all: could not" 2 "no packages under packages/" push HEAD

echo "== brand-list.sh"
fresh
bl() { (cd "$r" && sh packages/brand-list.sh "$@") >"$work/out" 2>&1 && rc=0 || rc=$?; }
printf '# a comment\n\nsvg/x.svg\npng/y.png' >"$r/packages/dd/brand.list"
bl dd
if [ "$rc" = 0 ] && [ "$(cat "$work/out")" = "$(printf 'brand/svg/x.svg\nbrand/png/y.png')" ]; then
	ok "the files a brand.list names, from the top of the repository, comments and empty lines left out, the last line read"
else bad "the files a brand.list names, from the top of the repository, comments and empty lines left out, the last line read: exit $rc; $(tr '\n' '|' <"$work/out")"; fi
(cd "$r/packages" && sh ./brand-list.sh dd) >"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 0 ] && grep -qx brand/svg/x.svg "$work/out"; then ok "... from any directory"; else bad "... from any directory: exit $rc; $(tail -n 1 "$work/out")"; fi
bl aa
if [ "$rc" = 0 ] && [ ! -s "$work/out" ]; then ok "no brand.list: nothing"; else bad "no brand.list: nothing: exit $rc"; fi
mkdir -p "$r/brand/svg/sub" && put brand/svg/sub/z.svg && put brand/a+b_c-1.0.png
printf 'svg/sub/z.svg\na+b_c-1.0.png\n' >"$r/packages/dd/brand.list"
bl dd
if [ "$rc" = 0 ] && grep -qx brand/svg/sub/z.svg "$work/out" && grep -qx brand/a+b_c-1.0.png "$work/out"; then ok "deeper paths and every character a plain path has"
else bad "deeper paths and every character a plain path has: exit $rc; $(tail -n 1 "$work/out")"; fi
for e in ./svg/x.svg svg/./x.svg svg/. svg//x.svg ../brand/svg/x.svg svg/../svg/x.svg svg/.. /svg/x.svg svg/ "svg/x.svg " " svg/x.svg" "$(printf 'svg/x.svg\t')" "$(printf 'svg/x.svg\r')" "svg/x y.svg"; do
	printf '%s\n' "$e" >"$r/packages/dd/brand.list"
	bl dd
	if [ "$rc" = 1 ] && grep -qF "is not a plain path" "$work/out"; then ok "'$e' is not a plain path: refused"
	else bad "'$e' is not a plain path: refused: exit $rc; $(tail -n 1 "$work/out")"; fi
done
printf 'svg/none.svg\n' >"$r/packages/dd/brand.list"
bl dd
if [ "$rc" = 1 ] && grep -qF "names no file" "$work/out"; then ok "a path that names no file: refused"; else bad "a path that names no file: refused: exit $rc"; fi
printf 'svg\n' >"$r/packages/dd/brand.list"
bl dd
if [ "$rc" = 1 ] && grep -qF "names no file" "$work/out"; then ok "a path that names a directory: refused"; else bad "a path that names a directory: refused: exit $rc"; fi
rm "$r/packages/dd/brand.list" && mkdir "$r/packages/dd/brand.list"
bl dd
if [ "$rc" = 2 ] && grep -qF "cannot read" "$work/out"; then ok "a brand.list that cannot be read: could not"; else bad "a brand.list that cannot be read: could not: exit $rc"; fi
bl
if [ "$rc" = 2 ] && grep -qF "usage:" "$work/out"; then ok "a wrong call of brand-list.sh: could not"; else bad "a wrong call of brand-list.sh: could not: exit $rc"; fi
bl Dd
if [ "$rc" = 2 ] && grep -qF "is not a package name" "$work/out"; then ok "brand-list.sh of a name that is not a package's: could not"; else bad "brand-list.sh of a name that is not a package's: could not: exit $rc"; fi

echo "== ci-check-taken.sh"
t=$work/t
# A directory as packages/build.sh leaves it for package aa: a .changes naming its files.
taken() { # <architectures of the .changes>
	rm -rf "$t" && mkdir -p "$t/test"
	echo deb >"$t/aa_1_all.deb" && echo dsc >"$t/aa_1.dsc" && echo log >"$t/lintian.txt"
	{
		printf 'Format: 1.8\nSource: aa\nArchitecture: %s\nVersion: 1\nChecksums-Sha256:\n' "$1"
		for f in aa_1_all.deb aa_1.dsc; do
			printf ' %s %s %s\n' "$(sha256sum <"$t/$f" | cut -d' ' -f1)" "$(wc -c <"$t/$f" | tr -d ' ')" "$f"
		done
		printf 'Files:\n 0 0 misc optional aa_1_all.deb\n'
	} >"$t/aa_1_amd64.changes"
}
# <sed script>: the .changes edited, as sed -i would on any system.
edit() { sed "$1" "$t/aa_1_amd64.changes" >"$t/c.new" && mv "$t/c.new" "$t/aa_1_amd64.changes"; }
# <old> <new>: the file renamed, and its name in the .changes.
rename() { mv "$t/$1" "$t/$2" && edit "s| $1\$| $2|"; }
check() { # <label> <want exit> <pattern or empty> <args...>
	label=$1 want=$2 pat=$3; shift 3
	"$sh" "$root/packages/ci-check-taken.sh" "$@" >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = "$want" ] && { [ -z "$pat" ] || grep -qF -- "$pat" "$work/out"; }; then ok "$label"
	else bad "$label: exit $rc, want $want${pat:+ and [$pat]}; $(tail -n 1 "$work/out")"; fi
}
taken "source all"
check "a whole artifact is taken" 0 "took aa (all)" aa all "$t"
taken "source amd64"
check "the architecture of the job must be in the .changes" 1 "not for arm64" aa arm64 "$t"
taken "source all"
check "a .changes of another package: refused" 1 "of aa, not of bb" bb all "$t"
taken "source all"
rm "$t/aa_1.dsc"
check "a file the .changes names is missing: refused" 1 "aa_1.dsc, named in" aa all "$t"
taken "source all"
echo other >"$t/aa_1_all.deb"
check "a file whose bytes are not those the .changes names: refused" 1 "aa_1_all.deb: sha256" aa all "$t"
taken "source all"
rm "$t"/*.changes
check "no .changes: refused" 1 "no .changes in" aa all "$t"
taken "source all"
cp "$t/aa_1_amd64.changes" "$t/aa_1_arm64.changes"
check "two .changes: refused" 1 "2 .changes in" aa all "$t"
taken "source all"
edit '/_all.deb$/d'
check "no .deb among the files: refused" 1 "no .deb in" aa all "$t"
taken "source all"
rename aa_1.dsc .aa_1.dsc
check "a file name that begins with a dot: refused" 1 "not a file name of a package" aa all "$t"
taken "source all"
rename aa_1.dsc 'aa_1%.dsc'
check "a file name with a character no package file has: refused" 1 "not a file name of a package" aa all "$t"
taken "source all"
edit 's| aa_1.dsc$||'
check "a line with no file name: refused" 1 "not a file name of a package" aa all "$t"
taken "source all"
edit 's|^ [0-9a-f][0-9a-f]\([0-9a-f]* [0-9]* aa_1.dsc\)$| zz\1|'
check "a sum that is not hexadecimal: refused" 1 "not a sha256" aa all "$t"
taken "source all"
edit 's|^ [0-9a-f]\([0-9a-f]* [0-9]* aa_1.dsc\)$| \1|'
check "a sum of 63 digits: refused" 1 "not a sha256" aa all "$t"
taken "source all"
rm "$t/aa_1.dsc" && edit '/ aa_1.dsc$/d'
check "an artifact with no .dsc: taken" 0 "took aa (all)" aa all "$t"
taken "source all"
echo extra >"$t/zz_9_all.deb"
check "a .deb the .changes does not name: refused" 1 "zz_9_all.deb is in" aa all "$t"
taken "source all"
echo extra >"$t/zz_9.dsc"
check "a .dsc the .changes does not name: refused" 1 "zz_9.dsc is in" aa all "$t"
taken "source all"
edit '/^Checksums-Sha256:/,/^Files:/{/^ /d;}'
check "a .changes naming no files: refused" 1 "no files in" aa all "$t"
taken "source all"
chmod 000 "$t/aa_1_amd64.changes"
if [ -r "$t/aa_1_amd64.changes" ]; then ok "a .changes that cannot be read: could not (not testable as root: skipped)"
else check "a .changes that cannot be read: could not" 2 "cannot read" aa all "$t"; fi
chmod 644 "$t/aa_1_amd64.changes"
chmod 000 "$t/aa_1.dsc"
if [ -r "$t/aa_1.dsc" ]; then ok "a file that cannot be read: could not (not testable as root: skipped)"
else check "a file that cannot be read: could not" 2 "cannot read $t/aa_1.dsc" aa all "$t"; fi
chmod 644 "$t/aa_1.dsc"
check "an architecture no job has: could not" 2 "usage:" aa i386 "$t"
check "a wrong call of the check: could not" 2 "usage:" aa all "$t" more
check "a package name that is not one: could not" 2 "is not a package name" Aa all "$t"
GITHUB_ACTIONS=true check "in GitHub Actions a refusal of the check is an annotation" 1 "::error::ci-check-taken:" bb all "$t"
only "$work/nosha" awk basename
taken "source all"
env PATH="$work/nosha" "$sh" "$root/packages/ci-check-taken.sh" aa all "$t" >"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 2 ] && grep -qF "sha256sum is missing" "$work/out"; then ok "sha256sum missing: could not"
else bad "sha256sum missing: could not: exit $rc; $(tail -n 1 "$work/out")"; fi
rm -rf "$t"
check "nothing taken at all: could not" 2 "nothing was taken" aa all "$t"

echo "== $failures failed"
[ "$failures" = 0 ]
