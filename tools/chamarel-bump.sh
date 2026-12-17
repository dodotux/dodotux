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
rc=0; peeled=$(git ls-remote "$giturl" "refs/tags/v$ver^{}") || rc=$?
[ "$rc" = 0 ] || cannot "could not ask $giturl for the tag v$ver"
commit=${peeled%%"	"*}
[ -n "$commit" ] || die "$giturl has no annotated tag v$ver"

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

# Every new file, made here first.
mkdir "$work/src" "$work/new"
tar -xzf "$work/$file" -C "$work/src" || die "could not unpack $file"
top="$work/src/chamarel-$ver"
for f in palette.json tools/theme.py icons/components; do
	[ -f "$top/$f" ] || die "the release $ver holds no chamarel-$ver/$f"
done
sed -e "s|^url .*|url $url|" -e "s|^sha256 .*|sha256 $sum|" "$up" >"$work/new/upstream"
# The header of ours, the component lines of the release (kora, tela), then chamarel.
{ grep '^#' "$comp" || :; grep -v -e '^#' -e '^$' "$top/icons/components"; echo "chamarel $ver $url $sum"; } >"$work/new/components"
parts=$(grep -v -e '^#' -e '^$' "$top/icons/components" | while read -r n v _; do printf '%s %s, ' "$n" "$v"; done)
for n in kora tela; do
	case " $parts" in *" $n "*) ;; *) die "the release's icons/components names no $n release" ;; esac
done
sign=$(grep -m 1 '^ -- ' packages/chamarel-theme/debian/changelog) sign=${sign%%>*}
when=$(date -R)
entry() { # <package> <text, lines of up to 74 characters>: a new entry on top of the package's changelog
	{ printf '%s (%s-1) unstable; urgency=medium\n\n  * %s\n\n%s>  %s\n\n' "$1" "$ver" "$2" "$sign" "$when"
		cat "packages/$1/debian/changelog"; } >"$work/new/$1.changelog"
}
entry chamarel-theme "Chamarel $ver: https://github.com/$repo/releases/tag/v$ver"
entry chamarel-icon-theme "Chamarel $ver: https://github.com/$repo/releases/tag/v$ver
    built with ${parts}chamarel $ver."

# In place, then the targets written again; a palette they refuse puts every file back.
cp "$work/new/upstream" "$up"
cp "$work/new/components" "$comp"
cp "$work/new/chamarel-theme.changelog" packages/chamarel-theme/debian/changelog
cp "$work/new/chamarel-icon-theme.changelog" packages/chamarel-icon-theme/debian/changelog
cp "$top/palette.json" brand/chamarel/palette.json
cp "$top/tools/theme.py" brand/chamarel/tools/theme.py
rc=0; python3 brand/chamarel/tools/theme.py --consumer brand/theme-targets.json >"$work/theme" 2>&1 || rc=$?
if [ "$rc" != 0 ]; then
	cat "$work/theme" >&2
	git checkout -q HEAD -- packages brand || cannot "the targets refuse the palette of $ver (above) and git could not put the tree back: git checkout HEAD -- packages brand"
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
