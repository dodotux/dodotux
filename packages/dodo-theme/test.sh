# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container):
#   - Ghostty's stylesheet and starship's prompt at the paths they had here, which users' configs and
#     shells started before an upgrade name, are Chamarel's (chamarel-terminal-theme, test-with),
#     through links;
#   - the xfconf defaults of xfce4-terminal are well-formed and hold no colour: the colours are
#     Chamarel's layer, after this one in the session's XDG_CONFIG_DIRS, and a colour here would win
#     over it;
#   - the opacity of notification cards (xfce4-notifyd) is set in its xfconf defaults, as the palette has it.
# The checks of the terminal themes themselves (Ghostty, mc, starship) are Chamarel's, in its release.
# One line per check, PASS or FAIL; a failed check ends the test.
apt-get install -y -qq --no-install-recommends libxml2-utils >/dev/null
pf() { l=$1; shift; if "$@"; then echo "PASS $l"; else echo "FAIL $l"; exit 1; fi; }
x=/usr/share/dodo/xdg/xfce4/xfconf/xfce-perchannel-xml

echo "Ghostty"
css=/usr/share/dodo/ghostty/chamarel-night.css
# <old path> <Chamarel's path>: the old one is a link that leads to a file at the new one.
leads() { [ -L "$1" ] && [ "$(readlink -f "$1")" = "$2" ] && [ -s "$1" ]; }
pf "the old path of Ghostty's stylesheet leads to Chamarel's" leads "$css" /usr/share/chamarel/ghostty/chamarel-night.css
echo "starship"
pf "the old path of starship's prompt leads to Chamarel's" \
	leads /usr/share/dodo/starship/chamarel-night.toml /usr/share/chamarel/starship/chamarel-night.toml

echo "xfce4-terminal"
pf "its xfconf defaults are well-formed" xmllint --noout "$x/xfce4-terminal.xml"
colourless() { ! grep -qE 'name="(color|background)-' "$x/xfce4-terminal.xml"; }
pf "its xfconf defaults hold no colour" colourless
pf "its xfconf defaults set the font" grep -q 'name="font-name"' "$x/xfce4-terminal.xml"

echo "notifications"
# The card's opacity is ours (the palette's pairs judge the text over it): xfconf finds the channel's
# defaults in /usr/share/dodo/xdg; its value is the one theme.py wrote from the palette.
pf "the card's opacity is set" grep -qx '  <property name="initial-opacity" type="double" value="0.90"/>' "$x/xfce4-notifyd.xml"

echo "dodo-theme test: ok"
