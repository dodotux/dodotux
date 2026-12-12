# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container):
#   - the Midnight Commander skin is installed where mc looks for a skin by name;
#   - every colour pair it sets is one the palette checks (brand/palette.json, night): an ANSI
#     colour on the terminal background ("default"; bright black, "gray", only where nothing has to
#     be read: a graphic, 3.0), black on a colour, the light ones and the terminal's text on black;
#     so no pair of mc's own blue panels comes back;
#   - mc loads it: run in a pseudo-terminal it draws its panels. A skin mc cannot load puts an
#     error dialog over them, so the panels are not drawn: a skin that does not exist shows that the
#     check can see it;
#   - starship reads our prompt with no warning (an unknown key or a broken value is one), drawn in
#     a git repository with a stash and an untracked file, so git_status's formats are parsed too;
#     a key that does not exist shows that the check can see a warning; the stash shows as $1;
#   - the opacity of notification cards (xfce4-notifyd) is set in its xfconf defaults, as the palette has it.
apt-get install -y -qq --no-install-recommends mc starship git >/dev/null

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
skin=/usr/share/mc/skins/chamarel.ini
echo "mc skin"
[ -s "$skin" ] || { echo "no mc skin at $skin"; exit 1; }

# Every "key = fg;bg[;attributes]" line of the colour sections (not [skin], [Lines] or a widget's
# characters), whatever the colour names: a name outside the list below, colorNNN or a capital, is
# refused with its pair. An empty fg or bg is the terminal's default, a value without ";" a colour
# on the default background; an empty value is mc's own colour for it and is skipped.
awk '/^\[/ { sec = $0; next }
	sec == "[skin]" || sec == "[Lines]" || sec ~ /^\[widget-/ { next }
	/^[[:space:]]*[A-Za-z_]+[[:space:]]*=/ {
		v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
		if (v == "") next
		if (v !~ /;/) v = v ";"
		print v
	}' "$skin" > "$work/lines"
n=$(grep -c . "$work/lines") || true
[ "$n" -gt 40 ] || { echo "mc skin: only $n colour lines read: the check below would see too little"; exit 2; }
bad=$(sort -u "$work/lines" | while IFS=';' read -r fg bg _; do
	fg=${fg:-default}; bg=${bg:-default}
	case "$fg;$bg" in
	default\;default) ;;
	red\;default | green\;default | brown\;default | blue\;default | magenta\;default | cyan\;default) ;;
	lightgray\;default | brightred\;default | brightgreen\;default | yellow\;default) ;;
	brightblue\;default | brightmagenta\;default | brightcyan\;default | white\;default | gray\;default) ;;
	black\;red | black\;green | black\;brown | black\;blue | black\;magenta | black\;cyan) ;;
	black\;lightgray | black\;white) ;;
	default\;black | lightgray\;black | white\;black) ;;
	*) echo "$fg;$bg" ;;
	esac
done)
[ -z "$bad" ] || { echo "mc skin: pairs the palette does not check: $(echo "$bad" | tr '\n' ' ')"; exit 1; }

# <skin name or path> <output file>: mc for three seconds in a pseudo-terminal, then killed; the
# screen it drew, without the terminal's control sequences, which split its words.
esc=$(printf '\033')
mc_run() {
	HOME=$(mktemp -d -p "$work") TERM=xterm-256color timeout 3 script -qec "mc --nosubshell -S $1" /dev/null > "$2.raw" 2>&1 || true
	sed "s/${esc}\[[0-9;?]*[A-Za-z]//g; s/${esc}[()][0-9A-Za-z]//g" "$2.raw" > "$2"
}
mc_run /nonexistent/skin "$work/mc-missing"
! grep -aq 'Left' "$work/mc-missing" || { echo "mc draws its panels over a skin it cannot load: the check is blind"; exit 2; }
grep -aq 'Unable to' "$work/mc-missing" || { echo "mc ran without its error for a missing skin: the check is blind"; exit 2; }
mc_run chamarel "$work/mc-ours"
grep -aq 'Left' "$work/mc-ours" || { echo "mc did not draw its panels with the chamarel skin: $(grep -a 'Unable to' "$work/mc-ours")"; exit 1; }
echo "starship"
# One line per check, PASS or FAIL; a failed check ends the test.
# <label> <command…>: the check passes when the command does.
pf() { l=$1; shift; if "$@"; then echo "PASS starship: $l"; else echo "FAIL starship: $l"; exit 1; fi; }
toml=/usr/share/dodo/starship/chamarel-night.toml
pf "our config is installed" [ -s "$toml" ]
# starship warns (an unknown key) or errs (a file it cannot parse) on stderr and still draws: its
# silence is the check, and a copy with an unknown key proves it speaks. It says a warning once per
# session log (~/.cache/starship), and the copy holds our whole config, so each run gets a home of
# its own.
# A crash counts too: starship's exit code, and a Rust panic, which says neither word. Run in a
# repository with a stash and an untracked file: starship parses git_status's formats only where it
# draws them, so outside one a broken format says nothing.
repo=$work/repo
if ! { git init -q "$repo" && git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m t &&
	echo x > "$repo/f" && git -C "$repo" add f && git -C "$repo" -c user.name=t -c user.email=t@t stash -q &&
	true > "$repo/new"; }; then
	echo "FAIL starship: could not make the test repository"; exit 1
fi
warned() {
	wh=$(mktemp -d -p "$work") || return 1
	rc=0
	(cd "$repo" && env -i HOME="$wh" PATH=/usr/bin:/bin TERM=xterm-256color STARSHIP_CONFIG="$1" \
		starship prompt) >/dev/null 2>"$wh.err" || rc=$?
	n=$(grep -cE 'WARN|ERROR|panicked' "$wh.err") || true
	[ "$rc" = 0 ] || n=$((n + 1))
	echo "$n"
}
# starship also warns when git takes longer than command_timeout (500 ms), which a busy CI runner
# can: the copies the checks read wait 10 s, so a warning speaks of the config.
{ echo 'command_timeout = 10000'; cat "$toml"; } > "$work/ours.toml"
{ echo 'command_timeout = 10000'; echo 'no_such_key = 1'; cat "$toml"; } > "$work/bad.toml"
pf "the check sees a warning" [ "$(warned "$work/bad.toml")" -gt 0 ]
n=$(warned "$work/ours.toml")
[ "$n" = 0 ] || cat "$work"/*.err
pf "our config draws with no warning" [ "$n" = 0 ]
# git_status of that repository: one stash, shown as $1.
shows_stash() {
	st=$(cd "$repo" && env -i HOME="$(mktemp -d -p "$work")" PATH=/usr/bin:/bin TERM=xterm-256color STARSHIP_CONFIG="$work/ours.toml" \
		starship module git_status 2>/dev/null) || return 1
	case $st in *"\$1"*) return 0 ;; esac
	return 1
}
pf "a stash shows as \$1" shows_stash

echo "notifications"
# The card's opacity is ours (the palette's pairs judge the text over it): xfconf finds the channel's
# defaults in /usr/share/dodo/xdg; its value is the one theme.py wrote from the palette.
nd=/usr/share/dodo/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-notifyd.xml
if grep -qx '  <property name="initial-opacity" type="double" value="0.90"/>' "$nd" 2>/dev/null; then
	echo "PASS notifications: the card's opacity is set"
else echo "FAIL notifications: the card's opacity is set: not in $nd"; exit 1; fi

echo "dodo-theme test: ok"
