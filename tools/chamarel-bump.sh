#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Brings a release of Chamarel (github.com/dodotux/chamarel) into this repository, as one change for one
# commit made by hand:
#   - packages/chamarel-theme/upstream: the url and sha256 of the release file chamarel-<V>.tar.gz;
#   - packages/chamarel-icon-theme/components: the chamarel line, and the kora and tela lines the
#     release's icons/components names (the releases its icons are made for);
#   - a debian/changelog entry <V>-1 in both packages, the icon theme's naming every component release;
#   - brand/chamarel/palette.json and brand/chamarel/tools/theme.py, the release's own;
#   - the outputs of brand/theme-targets.json, written again by the new tool from the new palette.
# Then it names the packages whose outputs changed: each needs a new version, raised by hand.
# The release must be Chamarel's latest, published (no draft, no pre-release) with that file; the file's
# sha256 must be the one GitHub gives for it, and the archive must hold the commit of the tag v<V>.
# Nothing is written until all of that holds and every new file is made; a palette the targets do not
# pass leaves the tree as it was.
#
# Usage: tools/chamarel-bump.sh <version>
#   CHAMAREL_REPO  owner/name on GitHub (default dodotux/chamarel), for gh and the release url
#   CHAMAREL_GIT   the git url of its tags (default https://github.com/<CHAMAREL_REPO>.git)
# Exit:  0 brought (or said what to raise); 1 refused, nothing written; 2 could not ask or fetch,
#        nothing written
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
repo=${CHAMAREL_REPO:-dodotux/chamarel}
giturl=${CHAMAREL_GIT:-https://github.com/$repo.git}
die() { echo "chamarel-bump: $*" >&2; exit 1; }
cannot() { echo "chamarel-bump: $*: nothing written" >&2; exit 2; }
[ $# = 1 ] || { echo "usage: tools/chamarel-bump.sh <version>" >&2; exit 2; }
ver=$1
case $ver in '' | [!0-9]* | *[!0-9a-z.~+]*) die "'$ver' is not a version" ;; esac
for t in gh curl sha256sum tar gzip git python3 sort; do
	command -v "$t" >/dev/null || cannot "$t is missing"
done
cd "$root"

up=packages/chamarel-theme/upstream
comp=packages/chamarel-icon-theme/components
logs="packages/chamarel-theme/debian/changelog packages/chamarel-icon-theme/debian/changelog"
# shellcheck disable=SC2086 # $logs: two paths without spaces, split on purpose
for f in $up $comp $logs brand/chamarel/tools/theme.py brand/theme-targets.json; do
	[ -f "$f" ] || die "$f is missing"
done
# What this writes must be as committed: the change is to be the release alone, and a palette the
# targets refuse puts the tree back by git.
rc=0; dirty=$(git status --porcelain -- packages brand) || rc=$?
[ "$rc" = 0 ] || cannot "git status failed"
[ -z "$dirty" ] || die "packages/ or brand/ has changes not committed: commit or put them away first: $(printf '%s' "$dirty" | head -n 3 | tr '\n' ' ')"

cur=$(sed -n 's|^url .*/chamarel-\(.*\)\.tar\.gz$|\1|p' "$up")
[ -n "$cur" ] || die "$up names no release of Chamarel"
[ "$cur" != "$ver" ] || die "$ver is the release taken now"
newest=$(printf '%s\n%s\n' "$cur" "$ver" | sort -V | tail -n 1)
[ "$newest" = "$ver" ] || die "$ver is older than $cur, the release taken now"

# The release, as GitHub has it.
rc=0; latest=$(gh release view -R "$repo" --json tagName -q .tagName) || rc=$?
[ "$rc" = 0 ] || cannot "gh could not read the latest release of $repo"
[ "$latest" = "v$ver" ] || die "the latest release of $repo is '$latest', not v$ver"
file=chamarel-$ver.tar.gz
rc=0; info=$(gh release view "v$ver" -R "$repo" --json isDraft,isPrerelease,assets \
	-q "[.isDraft, .isPrerelease, ([.assets[] | select(.name == \"$file\") | (.digest // \"no-digest\")] | first // \"none\")] | map(tostring) | join(\" \")") || rc=$?
[ "$rc" = 0 ] || cannot "gh could not read the release v$ver of $repo"
case $info in
"false false sha256:"*) digest=${info#false false sha256:} ;;
"true "*) die "v$ver is a draft" ;;
"false true "*) die "v$ver is a pre-release" ;;
*" none") die "v$ver has no file $file" ;;
*) die "GitHub gives no sha256 for $file of v$ver: '$info'" ;;
esac
case $digest in *[!0-9a-f]* | '') die "GitHub's sha256 of $file is not hex: '$digest'" ;; esac
[ ${#digest} = 64 ] || die "GitHub's sha256 of $file is not 64 hex digits"
rc=0; refs=$(git ls-remote "$giturl" "refs/tags/v$ver^{}") || rc=$?
[ "$rc" = 0 ] || cannot "could not ask $giturl for the tag v$ver"
# ls-remote matches the end of a name, a/refs/tags/v<V> too: only the tag's own name counts, once.
commit=$(printf '%s\n' "$refs" | awk -v r="refs/tags/v$ver^{}" '$2 == r { print $1 }')
case $commit in
'') die "$giturl has no annotated tag v$ver" ;;
*[!0-9a-f]*) die "$giturl names the tag v$ver more than once, or not as a commit: '$commit'" ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/chamarel-bump.XXXXXX") || cannot "cannot make a temporary directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
url=https://github.com/$repo/releases/download/v$ver/$file
rc=0
curl -fsSL --proto '=https' --connect-timeout 60 --speed-limit 1024 --speed-time 60 --max-time 600 \
	-o "$work/$file" "$url" || rc=$?
[ "$rc" = 0 ] || cannot "could not download $url (curl $rc)"
sum=$(sha256sum "$work/$file") sum=${sum%% *}
[ "$sum" = "$digest" ] || die "$file: sha256 $sum is not the one GitHub gives, $digest"
rc=0; held=$(gzip -dc "$work/$file" | git get-tar-commit-id) || rc=$?
[ "$rc" = 0 ] && [ "$held" = "$commit" ] || die "$file holds the commit '${held:-none}', not $commit of the tag v$ver"

mkdir "$work/src" "$work/new" "$work/tree"
tar -xzf "$work/$file" -C "$work/src" || die "could not unpack $file"
top="$work/src/chamarel-$ver"
# The commit id above is a header anyone packing a file can write: the files themselves must be the
# tree of the tag, as git gives it (the tag fetched, archived and compared, file by file).
git init -q --bare "$work/tag.git" || cannot "could not make a repository to fetch the tag into"
rc=0; git -C "$work/tag.git" fetch -q --depth 1 "$giturl" "refs/tags/v$ver:refs/tags/v$ver" || rc=$?
[ "$rc" = 0 ] || cannot "could not fetch the tag v$ver from $giturl"
got=$(git -C "$work/tag.git" rev-parse -q --verify "refs/tags/v$ver^{commit}") || got=
[ "$got" = "$commit" ] || die "the tag v$ver fetched is '${got:-none}', not $commit as asked a moment ago: it moved"
git -C "$work/tag.git" archive --format=tar -o "$work/tree.tar" "$commit" || cannot "could not archive the tag v$ver"
tar -xf "$work/tree.tar" -C "$work/tree" || cannot "could not unpack the archive of the tag v$ver"
diff -r --no-dereference "$work/tree" "$top" >"$work/differ" 2>&1 ||
	die "$file is not the tree of the tag v$ver: its files differ ($(head -n 2 "$work/differ" | tr '\n' ' '))"

# Every new file, made here first.
for f in palette.json tools/theme.py icons/components; do
	[ -f "$top/$f" ] || die "the release $ver holds no chamarel-$ver/$f"
done
sed -e "s|^url .*|url $url|" -e "s|^sha256 .*|sha256 $sum|" "$up" >"$work/new/upstream"
# The releases the icons are made for: one kora line and one tela line, nothing else.
rel=$(grep -v -e '^#' -e '^$' "$top/icons/components") || rel=
for n in kora tela; do
	c=$(printf '%s\n' "$rel" | grep -c "^$n ") || c=0
	[ "$c" = 1 ] || die "the release's icons/components names $c $n releases, not one"
done
other=$(printf '%s\n' "$rel" | grep -v -e '^kora ' -e '^tela ') || other=
[ -z "$other" ] || die "the release's icons/components names other releases than kora and tela: $(printf '%s' "$other" | head -n 1)"
# The header of ours, the component lines of the release (kora, tela), then chamarel.
{ grep '^#' "$comp" || :; printf '%s\n' "$rel"; echo "chamarel $ver $url $sum"; } >"$work/new/components"
parts=$(printf '%s\n' "$rel" | while read -r n v _; do printf '%s %s, ' "$n" "$v"; done)
sign=$(grep -m 1 '^ -- ' packages/chamarel-theme/debian/changelog) sign=${sign%%>*}
when=$(date -R)
entry() { # <package> <text, lines of up to 74 characters>: a new entry on top of the package's changelog
	{ printf '%s (%s-1) unstable; urgency=medium\n\n  * %s\n\n%s>  %s\n\n' "$1" "$ver" "$2" "$sign" "$when"
		cat "packages/$1/debian/changelog"; } >"$work/new/$1.changelog"
}
entry chamarel-theme "Chamarel $ver: https://github.com/$repo/releases/tag/v$ver"
entry chamarel-icon-theme "Chamarel $ver: https://github.com/$repo/releases/tag/v$ver
    built with ${parts}chamarel $ver."

# The files this writes: its own and the outputs of the targets. Each must still be as committed (the
# download took a while, and a change made meanwhile is someone's work), and a palette the targets
# refuse puts back these, and nothing else.
{ printf '%s\n' "$up" "$comp" packages/chamarel-theme/debian/changelog packages/chamarel-icon-theme/debian/changelog \
	brand/chamarel/palette.json brand/chamarel/tools/theme.py
	python3 -I -c 'import json, sys
for t in json.load(open(sys.argv[1]))["targets"]: print(t["output"])' brand/theme-targets.json; } >"$work/paths" ||
	die "could not read the outputs of brand/theme-targets.json"
# git status takes no list from a file: one path a word, none split or globbed (xargs -0).
rc=0; tr '\n' '\0' <"$work/paths" | GIT_LITERAL_PATHSPECS=1 xargs -0 git status --porcelain -- >"$work/dirty" || rc=$?
[ "$rc" = 0 ] || cannot "git status failed"
dirty=$(cat "$work/dirty")
[ -z "$dirty" ] || die "a file this writes changed while the release was fetched: nothing written: $(printf '%s' "$dirty" | head -n 3 | tr '\n' ' ')"

# In place, then the targets written again.
cp "$work/new/upstream" "$up"
cp "$work/new/components" "$comp"
cp "$work/new/chamarel-theme.changelog" packages/chamarel-theme/debian/changelog
cp "$work/new/chamarel-icon-theme.changelog" packages/chamarel-icon-theme/debian/changelog
cp "$top/palette.json" brand/chamarel/palette.json
cp "$top/tools/theme.py" brand/chamarel/tools/theme.py
rc=0; python3 brand/chamarel/tools/theme.py --consumer brand/theme-targets.json >"$work/theme" 2>&1 || rc=$?
if [ "$rc" != 0 ]; then
	cat "$work/theme" >&2
	GIT_LITERAL_PATHSPECS=1 git checkout -q HEAD --pathspec-from-file="$work/paths" ||
		cannot "the targets refuse the palette of $ver (above) and git could not put back the files it wrote (listed in brand/theme-targets.json and above): git checkout HEAD -- them"
	die "the targets of this repository refuse the palette of $ver (above): nothing written; fix them, or the palette in Chamarel"
fi
rc=0; changed=$(git status --porcelain -- packages) || rc=$?
[ "$rc" = 0 ] || cannot "git status failed after writing"
raise=$(printf '%s\n' "$changed" | sed -n 's|^.. packages/\([^/]*\)/.*|\1|p' | grep -v '^chamarel-' | sort -u | tr '\n' ' ') || :
echo "chamarel-bump: Chamarel $ver brought: $up, $comp, both changelogs, brand/chamarel/"
if [ -n "$raise" ]; then
	echo "chamarel-bump: the palette changed outputs of: ${raise% }: raise their versions, then commit it all as one change"
else
	echo "chamarel-bump: no output of brand/theme-targets.json changed; commit it as one change"
fi
