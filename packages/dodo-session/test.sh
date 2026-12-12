# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container).
# The whole session runs once, headless, with two outputs and a user session.conf:
#   - every script passes dash -n, and no monitor name ships in the package;
#   - dodo-session starts labwc (the archive's: pixman, no GPU) with our layers, and labwc
#     reports no error from its config, menu or actions, apart from what only our build has
#     (AddDesktop, RemoveDesktop, GoToDesktop add=: patch 0004; ToggleDesktopOverview: 0006;
#     SetKeyboardLayout: 0008), which the archive's labwc drops;
#   - the login-time files are valid: the xfdesktop wallpaper defaults (XML, one entry per output);
#     the panel layout is valid XML, gives the primary (primary= in session.conf, a list with a
#     missing name first) a top and a bottom panel and lists them first, the other output one
#     bottom panel with the clock at its right edge; the sound plugin, one per panel process,
#     only on the primary; every plugin a panel lists is defined, and none is left over;
#   - the session log says labwc exited cleanly, warns that this labwc is not our build, and
#     ignores the old pinned= key.
#   - the Whisker menu settings are in its defaults.rc, show only the buttons we run, and none of
#     them is in the panel layout, where Whisker would read past them;
#   - the gschema override compiles and is in effect (the theme, the three title bar buttons), and
#     the GTK theme, icon theme, cursor, labwc theme and menu
#     icon it names, and the icon theme labwc and fuzzel name,
#     are installed;
#   - the lock screen: gtklock locks the headless session with our config (found through
#     XDG_CONFIG_DIRS, as at login) and reports no failed module, style or layout; the files the
#     config names exist, the layout keeps every id gtklock looks up, dodo-idle.service is in the
#     session target, runs the lock script and spares a running gtklock, and Super+L and the Lock
#     button lock the session through power lock;
#   - the keyboard layout (one line per check, ok or FAIL): Alt+Space goes back to the layout before,
#     on the lock screen too; Super+Alt+Space opens the layout menu, a pipe menu of dodo-keyboard
#     (a dependency); the lock screen starts on layout 0; the indicator is on the primary's top panel
#     between the tray and the sound and defined once (that labwc and the panel act on it is checked
#     by labwc's and dodo-keyboard's own tests and by hand);
#   - the sound and media keys (one line per check): each bound once after <default/>, so ours
#     replace labwc's, on the lock screen too, to libexec/sound or playerctl; what libexec/sound
#     asks of wpctl (volume keys turn the sound back on, up stops at 100 %, the microphone key on
#     the lock screen only turns it off); the session depends on wireplumber and playerctl;
#   - the keys that open programs: home page, mail, search, calculator, media player, each bound
#     once after <default/>, not on the lock screen, to its one command, the session depending on
#     what brings them (but galculator and mpv, which dodotux recommends); libexec/browser starts
#     the browser xdg-settings names and x-www-browser when it names none, fails or that one cannot start (through stand-ins);
#   - the polkit agent (one line per check): the session target starts dodo-polkit.service, which
#     runs lxpolkit's agent, and the session depends on lxpolkit 0.5.7 with no alternative in that
#     Depends entry, which would leave the unit without its program (lxpolkit's own autostart is for
#     LXDE and Openbox; the password asked: T4, O6);
#   - Super+Shift+number and Super+Shift+arrow send a window to another desktop and follow it;
#   - programs the session starts see XFCE_SPAWN_SCOPE=1 (our libxfce4ui then gives each program
#     started from the panel a systemd scope of its own), the session hands it to the systemd
#     units and takes it back at the end, and warns when Debian's libxfce4ui replaces ours (seen
#     through stand-ins for systemctl, dbus-update-activation-environment and dpkg-query), but not
#     about our builds under either suffix: +dodotux (xfce4-panel as installed) and +dodobian
#     (xfdesktop4, through the dpkg-query stand-in);
#   - the login screen offers the session as Dodotux;
#   - Midnight Commander: at the first login the session writes skin=chamarel (dodo-theme's skin)
#     into the user's mc ini, in its [Midnight-Commander] section, when that names no skin or mc's
#     own default, keeping every other line; it keeps a skin the user chose, edits a linked ini in
#     place, never touches the ini again once its marker is there, and leaves an ini it cannot read
#     (or a link to nothing) alone without the marker, to try again; the session run gets the skin;
#   - Herdr: with /usr/bin/herdr installed, the session writes once a config that turns Herdr's own
#     update check off, only where the user has none (anything at that path is theirs), honouring
#     XDG_CONFIG_HOME, XDG_STATE_HOME and HERDR_CONFIG_PATH; it marks it done, and tries again when
#     it could not write;
#   - the lock script: it leaves an existing lock alone, locks over a stale marker, waits for a
#     gtklock that has not locked yet,
#     returns only once gtklock has locked, and
#     gives the password field to the primary monitor and the picture of lock-background= as one
#     argument; alone, with a fake gtklock: it skips a lock-background= that is a folder, missing
#     or holds a quote, with a line in the log, and an empty one in the user's file overrides the
#     machine's.
apt-get install -y -qq --no-install-recommends libxml2-utils libglib2.0-bin >/dev/null

echo "scripts"
for f in /usr/bin/dodo-session /usr/libexec/dodo-session/* /usr/share/dodo-session/common.sh; do dash -n "$f"; done
echo "mc skin"
cases=$(mktemp -d)
chmod 755 "$cases" # the cases run as nobody must reach their home in it
trap 'rm -rf "$cases"' EXIT
# <label> <wanted state> <shell set-up>: mc_skin_once in a subshell of its own, without set -e, as
# the session runs it (set -u only); the state is "skin=<the [Midnight-Commander] skin, none
# without an ini, unread when unreadable> mark=<yes|no>" and, when the set-up made them, "keep=<yes|
# no>" for the line auto_save_setup=true and "link=<yes|no>" for the ini still being a link.
mc_case() {
	got=$(
		set +e
		h=$(mktemp -d -p "$cases"); HOME=$h; unset XDG_CONFIG_HOME XDG_STATE_HOME MC_PROFILE_ROOT
		as_nobody=
		eval "$3"
		if [ -n "$as_nobody" ]; then
			# root reads and writes anything: a file the user cannot read or write needs a user
			chown -R nobody "$h"
			setpriv --reuid=nobody --regid=nogroup --clear-groups env HOME="$h" \
				sh -c '. /usr/share/dodo-session/common.sh; mc_skin_once' >/dev/null 2>&1
		else
			. /usr/share/dodo-session/common.sh
			mc_skin_once >/dev/null
		fi
		ini=${XDG_CONFIG_HOME:-$HOME/.config}/mc/ini
		if [ ! -e "$ini" ]; then skin=none
		elif [ ! -f "$ini" ]; then skin=unread
		else skin=$(tr -d '\r' < "$ini" | awk '/^\[/ { h = $0; sub(/ +$/, "", h); in_mc = (h == "[Midnight-Commander]") } in_mc && /^skin=/ { sub(/^skin=/, ""); print; exit }')
		fi
		state="skin=${skin:-none} mark=$([ -e "$HOME/.local/state/dodo/mc-skin" ] && echo yes || echo no)"
		[ ! -e "$HOME/keep" ] || state="$state keep=$(grep -qx 'auto_save_setup=true' "$ini" && echo yes || echo no)"
		[ ! -e "$HOME/link" ] || state="$state link=$([ -L "$ini" ] && echo yes || echo no)"
		[ ! -e "$HOME/mode" ] || state="$state mode=$(stat -L -c %a "$ini")"
		[ ! -e "$HOME/count" ] || state="$state sections=$(tr -d '\r' < "$ini" | grep -c '^\[Midnight-Commander\] *$')"
		echo "$state"
	)
	[ "$got" = "$2" ] || { echo "mc skin: $1: got '$got', wanted '$2'"; exit 1; }
}
mc_case "no mc config" 'skin=chamarel mark=yes' ':'
# shellcheck disable=SC2016 # the set-ups are evaluated in the case; $HOME must stay literal
{
mc_case "mc config without a skin" 'skin=chamarel mark=yes keep=yes' 'touch "$HOME/keep"; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\nauto_save_setup=true\n[Layout]\nmessage_visible=true\n" > "$HOME/.config/mc/ini"'
mc_case "skin=default, which mc writes itself" 'skin=chamarel mark=yes keep=yes' 'touch "$HOME/keep"; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\nauto_save_setup=true\nskin=default \n" > "$HOME/.config/mc/ini"'
mc_case "a skin chosen in mc" 'skin=dark mark=yes' 'mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\nskin=dark\n" > "$HOME/.config/mc/ini"'
mc_case "a section header with a space and CR line ends" 'skin=chamarel mark=yes sections=1' 'touch "$HOME/count"; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander] \r\nskin=default\r\n[Layout]\r\n" > "$HOME/.config/mc/ini"'
mc_case "MC_PROFILE_ROOT: mc reads another ini" 'skin=none mark=no' 'export MC_PROFILE_ROOT="$HOME/m"'
mc_case "a skin in another section only" 'skin=chamarel mark=yes' 'mkdir -p "$HOME/.config/mc"; printf "[Other]\nskin=dark\n" > "$HOME/.config/mc/ini"'
mc_case "XDG_CONFIG_HOME elsewhere" 'skin=dark mark=yes' 'export XDG_CONFIG_HOME="$HOME/cfg"; mkdir -p "$HOME/cfg/mc"; printf "[Midnight-Commander]\nskin=dark\n" > "$HOME/cfg/mc/ini"'
mc_case "the marker is there: never again" 'skin=none mark=yes' 'mkdir -p "$HOME/.local/state/dodo"; touch "$HOME/.local/state/dodo/mc-skin"'
mc_case "an ini that cannot be read" 'skin=unread mark=no' 'mkdir -p "$HOME/.config/mc/ini"'
mc_case "run as another user, as the next two" 'skin=chamarel mark=yes' 'as_nobody=1; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\n" > "$HOME/.config/mc/ini"'
mc_case "an ini the user cannot read: kept whole" 'skin=none mark=no keep=yes' 'as_nobody=1; touch "$HOME/keep"; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\nauto_save_setup=true\n" > "$HOME/.config/mc/ini"; chmod 200 "$HOME/.config/mc/ini"'
mc_case "an ini in a folder the user cannot write: kept whole" 'skin=none mark=no keep=yes' 'as_nobody=1; touch "$HOME/keep"; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\nauto_save_setup=true\n" > "$HOME/.config/mc/ini"; chmod 666 "$HOME/.config/mc/ini"; chmod 555 "$HOME/.config/mc"'
mc_case "an ini the user cannot write" 'skin=none mark=no' 'as_nobody=1; mkdir -p "$HOME/.config/mc"; printf "[Midnight-Commander]\n" > "$HOME/.config/mc/ini"; chmod 400 "$HOME/.config/mc/ini"'
mc_case "an ini that links to nothing" 'skin=none mark=no link=yes' 'touch "$HOME/link"; mkdir -p "$HOME/.config/mc"; ln -s "$HOME/gone" "$HOME/.config/mc/ini"'
mc_case "an ini that is a link, its mode kept" 'skin=chamarel mark=yes link=yes mode=644' 'touch "$HOME/link" "$HOME/mode"; mkdir -p "$HOME/.config/mc" "$HOME/dots"; printf "[Midnight-Commander]\n" > "$HOME/dots/ini"; chmod 644 "$HOME/dots/ini"; ln -s "$HOME/dots/ini" "$HOME/.config/mc/ini"'
}

echo "herdr config"
# <label> <wanted state> <shell set-up>: herdr_config_once as the session runs it, with a stand-in
# /usr/bin/herdr unless the set-up says herdr=no; the state is "config=<written: exactly the
# session's two lines | completed: Herdr's first-run line and the session's two | none | other:
# anything else at that path> mark=<yes|no>" and, when the set-up made them, "files=<entries in the
# folder of the config>" for $HOME/files (no temporary file left), "mode=<the config's mode>" for
# $HOME/mode, and "said=<yes|no>" for $HOME/said (it printed that it could not write). A case that fails
# stops the test (FAIL, exit 1), as every check of this test does.
herdr_case() {
	got=$(
		set +e
		h=$(mktemp -d -p "$cases"); HOME=$h; unset XDG_CONFIG_HOME XDG_STATE_HOME HERDR_CONFIG_PATH
		herdr=yes as_nobody=
		eval "$3"
		rm -f /usr/bin/herdr
		[ "$herdr" != yes ] || { printf '#!/bin/sh\n' > /usr/bin/herdr && chmod 755 /usr/bin/herdr; }
		if [ -n "$as_nobody" ]; then
			chown -R nobody "$h"
			setpriv --reuid=nobody --regid=nogroup --clear-groups env HOME="$h" \
				sh -c '. /usr/share/dodo-session/common.sh; herdr_config_once' >"$h.out" 2>/dev/null
		else
			. /usr/share/dodo-session/common.sh
			herdr_config_once >"$h.out" 2>/dev/null
		fi
		rm -f /usr/bin/herdr
		cfg=${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml
		if [ -L "$cfg" ]; then c=other
		elif [ ! -e "$cfg" ]; then c=none
		elif [ -f "$cfg" ] && [ "$(cat "$cfg")" = "$(printf '[update]\nversion_check = false')" ]; then c=written
		elif [ -f "$cfg" ] && [ "$(cat "$cfg")" = "$(printf 'onboarding = false\n[update]\nversion_check = false')" ]; then c=completed
		else c=other
		fi
		state="config=$c mark=$([ -e "${XDG_STATE_HOME:-$HOME/.local/state}/dodo/herdr-config" ] && echo yes || echo no)"
		[ ! -e "$HOME/files" ] || state="$state files=$(find "${cfg%/*}" -mindepth 1 -maxdepth 1 | wc -l)"
		[ ! -e "$HOME/mode" ] || state="$state mode=$(stat -c %a "$cfg")"
		[ ! -e "$HOME/said" ] || state="$state said=$(grep -q '^herdr: cannot write ' "$h.out" && echo yes || echo no)"
		echo "$state"
	)
	if [ "$got" = "$2" ]; then echo "PASS herdr config: $1"
	else echo "FAIL herdr config: $1: got '$got', wanted '$2'"; exit 1; fi
}
herdr_case "no Herdr installed: nothing written" 'config=none mark=no' 'herdr=no'
# shellcheck disable=SC2016 # the set-ups are evaluated in the case; $HOME must stay literal
{
herdr_case "Herdr and no config: the check turned off, marked" 'config=written mark=yes files=1' 'touch "$HOME/files"'
herdr_case "a config of the user's: untouched, marked" 'config=other mark=yes' 'mkdir -p "$HOME/.config/herdr"; printf "[ui]\n" > "$HOME/.config/herdr/config.toml"'
herdr_case "Herdr's first run left only its onboarding line: completed, mode kept, marked" 'config=completed mark=yes files=1 mode=640' 'touch "$HOME/files" "$HOME/mode"; mkdir -p "$HOME/.config/herdr"; printf "onboarding = false\n" > "$HOME/.config/herdr/config.toml"; chmod 640 "$HOME/.config/herdr/config.toml"'
herdr_case "the onboarding line and more: the user's" 'config=other mark=yes' 'mkdir -p "$HOME/.config/herdr"; printf "onboarding = false\ntheme = \"x\"\n" > "$HOME/.config/herdr/config.toml"'
herdr_case "a link to a file of the onboarding line alone: the user's, still a link" 'config=other mark=yes' 'mkdir -p "$HOME/.config/herdr" "$HOME/dots"; printf "onboarding = false\n" > "$HOME/dots/c"; ln -s "$HOME/dots/c" "$HOME/.config/herdr/config.toml"'
herdr_case "a config that links to nothing: the user's" 'config=other mark=yes' 'mkdir -p "$HOME/.config/herdr"; ln -s "$HOME/gone" "$HOME/.config/herdr/config.toml"'
herdr_case "the marker is there: never again" 'config=none mark=yes' 'mkdir -p "$HOME/.local/state/dodo"; touch "$HOME/.local/state/dodo/herdr-config"'
herdr_case "the marker under XDG_STATE_HOME: never again" 'config=none mark=yes' 'export XDG_STATE_HOME="$HOME/st"; mkdir -p "$HOME/st/dodo"; touch "$HOME/st/dodo/herdr-config"'
herdr_case "XDG_CONFIG_HOME elsewhere: written there" 'config=written mark=yes' 'export XDG_CONFIG_HOME="$HOME/cfg"'
herdr_case "HERDR_CONFIG_PATH: Herdr reads another file, left alone" 'config=none mark=no' 'export HERDR_CONFIG_PATH="$HOME/elsewhere.toml"'
herdr_case "a folder the user cannot write: tried again later" 'config=none mark=no' 'as_nobody=1; mkdir -p "$HOME/.config"; chmod 555 "$HOME/.config"'
}
herdr_case "run as the user: written, marked" 'config=written mark=yes' 'as_nobody=1'
# After the case above: a write that works only for root fails this one too, and it must fail first there.
# shellcheck disable=SC2016 # the set-up is evaluated in the case; $HOME must stay literal
herdr_case "a marker that cannot be written: said so" 'config=written mark=no said=yes' 'as_nobody=1; touch "$HOME/said"; mkdir -p "$HOME/.local/state/dodo"; chmod 555 "$HOME/.local/state/dodo"'

names=$(dpkg -L dodo-session | while read -r f; do [ -f "$f" ] && grep -lE "Virtual-[0-9]|DP-[0-9]|HDMI-[A-Z]-[0-9]" "$f"; done || true)
[ -z "$names" ] || { echo "monitor names in: $names"; exit 1; }

run=$(mktemp -d)
mkdir -p "$run/xdg" "$run/home/.config/dodo" "$run/home/.config/labwc" "$run/snap"
chmod 700 "$run/xdg"
mkdir -p "$run/home/My Pictures"
cp /usr/share/backgrounds/dodo/wallpaper-lagoon-dodo-mouse.png "$run/home/My Pictures/lock picture.png"
# primary = HEADLESS-1, after a name that is not there, empty names and a space: without
# primary= the session takes HEADLESS-2 here (a needle showed it), so the panel and lock checks
# below fail unless primary= is followed.
printf 'primary = ,NOPE-9,, HEADLESS-1\npinned = HEADLESS-2\nlock-background = %s\n' "$run/home/My Pictures/lock picture.png" \
	> "$run/home/.config/dodo/session.conf"
# The user's autostart (read after ours): keep the login-time layer, leave.
# Then lock the screen as the session does (the lock script, our config through XDG_CONFIG_DIRS):
# once, which returns only when locked, and again, which must leave that lock alone. Keep a picture
# of the lock screen for a human, and leave.
cat > "$run/home/.config/labwc/autostart" <<EOF
printf '%s' "\${XFCE_SPAWN_SCOPE-unset}" > $run/spawn-scope
sleep 2
cp -r "\$XDG_RUNTIME_DIR/dodo" $run/snap/
touch "\$XDG_RUNTIME_DIR/dodo-locked"
/usr/libexec/dodo-session/lock > $run/stale.log 2>&1 && [ -e "\$XDG_RUNTIME_DIR/dodo-locked" ] && pgrep -x gtklock > $run/stale-pids && touch $run/stale-ok
pkill -x gtklock; sleep 1; rm -f "\$XDG_RUNTIME_DIR/dodo-locked"
mkdir -p $run/fake && cp /usr/bin/sleep $run/fake/gtklock
$run/fake/gtklock 30 &
fake=\$!
(sleep 1; touch "\$XDG_RUNTIME_DIR/dodo-locked") &
sleep 0.3
/usr/libexec/dodo-session/lock && [ -e "\$XDG_RUNTIME_DIR/dodo-locked" ] && touch $run/slow-ok
kill \$fake; wait \$fake; rm -f "\$XDG_RUNTIME_DIR/dodo-locked"
/usr/libexec/dodo-session/lock > $run/gtklock.log 2>&1 && touch $run/lock1
[ -e "\$XDG_RUNTIME_DIR/dodo-locked" ] && touch $run/held1
pgrep -x gtklock > $run/pids1
tr '\\0' '\\n' < /proc/\$(pgrep -x gtklock)/cmdline > $run/gtklock-args
/usr/libexec/dodo-session/lock >> $run/gtklock.log 2>&1 && touch $run/lock2
pgrep -x gtklock > $run/pids2
sleep 1; [ -d /test-out ] && grim /test-out/lock-screen.png
pkill -x gtklock
labwc --exit
EOF

# Stand-ins first on PATH: each records its arguments and runs the real command, except that
# dpkg-query reports Debian's version of libxfce4ui, to see the session warn about it, and a
# +dodobian version of xfdesktop4 (our builds before the rename), to see it taken for ours.
mkdir -p "$run/stub"
printf '#!/bin/sh\necho "systemctl $*" >> %s/calls\nexec /usr/bin/systemctl "$@"\n' "$run" > "$run/stub/systemctl"
printf '#!/bin/sh\necho "activation $*" >> %s/calls\nexec /usr/bin/dbus-update-activation-environment "$@"\n' "$run" \
	> "$run/stub/dbus-update-activation-environment"
printf '#!/bin/sh\ncase " $* " in *" libxfce4ui-2-0 "*) echo 4.20.2-2 ;; *" xfdesktop4 "*) echo 4.20.2-2+dodobian2 ;; *) exec /usr/bin/dpkg-query "$@" ;; esac\n' \
	> "$run/stub/dpkg-query"
chmod +x "$run/stub/"*

echo "session"
# Herdr installed (a stand-in) for the session run, so the run is seen to turn its update check off.
printf '#!/bin/sh\n' > /usr/bin/herdr && chmod 755 /usr/bin/herdr
rc=0
env -i HOME="$run/home" PATH="$run/stub:/usr/bin:/bin" XDG_RUNTIME_DIR="$run/xdg" LANG=C.UTF-8 \
	WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=2 WLR_RENDERER=pixman WLR_NO_HARDWARE_CURSORS=1 \
	timeout 60 dodo-session || rc=$?
log="$run/home/.local/state/dodo-session.log"
cat "$log"
[ "$rc" = 0 ] || { echo "dodo-session exited with $rc"; exit 1; }
grep -q "labwc exited with 0" "$log"
grep -q "warning: labwc .* is not a Dodotux build" "$log" \
	|| { echo "no warning that this labwc is not our build"; exit 1; }
# Programs the session starts see XFCE_SPAWN_SCOPE=1, so our libxfce4ui puts them in scopes of their
# own; the session hands it to the systemd units and takes it back when it ends; and it warns when
# Debian's libxfce4ui replaces ours. That systemd then moves the programs is checked by hand.
[ "$(cat "$run/spawn-scope")" = 1 ] || { echo "the session does not set XFCE_SPAWN_SCOPE=1"; exit 1; }
grep -q '^activation --systemd .*XFCE_SPAWN_SCOPE' "$run/calls" \
	|| { echo "the systemd units do not get XFCE_SPAWN_SCOPE"; exit 1; }
# taken back after it was handed over (the session also clears it before it starts)
awk '/^activation --systemd .*XFCE_SPAWN_SCOPE/ { given = NR } /^systemctl .*unset-environment .*XFCE_SPAWN_SCOPE/ { taken = NR }
	END { exit !(given && taken > given) }' "$run/calls" \
	|| { echo "XFCE_SPAWN_SCOPE outlives the session in systemd"; exit 1; }
# The session run (no mc config in this home) gives mc its skin and says so.
grep -qx 'skin=chamarel' "$run/home/.config/mc/ini" 2>/dev/null \
	|| { echo "the session did not give mc the chamarel skin"; exit 1; }
grep -q "mc skin: chamarel in " "$log" || { echo "the session log does not say it set mc's skin"; exit 1; }
# The session run (Herdr installed, no Herdr config in this home) turns Herdr's update check off and says so.
rm -f /usr/bin/herdr
if grep -qx 'version_check = false' "$run/home/.config/herdr/config.toml" 2>/dev/null &&
	grep -q "herdr: its update check turned off in " "$log"; then echo "PASS herdr config: the session run turns the check off"
else echo "FAIL herdr config: the session run turns the check off"; exit 1; fi
grep -q "warning: libxfce4ui-2-0 4.20.2-2 is not a Dodotux build" "$log" \
	|| { echo "no warning when Debian's libxfce4ui replaces ours"; exit 1; }
# our builds carry +dodotux, and +dodobian before the rename: neither is warned about
case $(dpkg-query -W -f='${Version}' xfce4-panel) in
*+dodotux*) ;;
*) echo "the installed xfce4-panel is not our +dodotux build, so the check below sees nothing"; exit 1 ;;
esac
! grep -q "warning: xfce4-panel " "$log" || { echo "the session warns about our +dodotux build of xfce4-panel"; exit 1; }
! grep -q "warning: xfdesktop4 " "$log" || { echo "the session warns about a +dodobian build of xfdesktop4"; exit 1; }
grep -qx 'Name=Dodotux' /usr/share/wayland-sessions/dodo.desktop \
	|| { echo "the login screen does not offer the session as Dodotux"; exit 1; }
grep -q "ignoring pinned=" "$log"
if grep -E '\[ERROR\] \[[^]]*src/(config|menu|action)' "$log" \
		| grep -vE "Invalid action: (AddDesktop|RemoveDesktop|ToggleDesktopOverview|SetKeyboardLayout)$|Invalid argument for action (GoToDesktop: 'add'|INVALID: 'to')$"; then
	echo "labwc found errors in the Dodo config"; exit 1
fi
[ ! -e "$run/xdg/dodo" ] || { echo "runtime layer left behind"; exit 1; }

echo "login-time files"
s="$run/snap/dodo"
[ ! -e "$s/xdg/labwc" ] || { echo "a login-time labwc layer is back"; exit 1; }
x="$s/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml"
xmllint --noout "$x"
[ "$(grep -c 'name="monitorHEADLESS-[12]"' "$x")" = 2 ]
grep -q 'name="single-workspace-mode" type="bool" value="true"' "$x"  # desktops come and go
p="$s/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
xmllint --noout "$p"
# Its own lines, ok or FAIL, before the other checks of the layout: a broken layout ends the test
# early, and the checks of the keyboard layout are still seen.
echo "keyboard layout"
kfail=0
kcheck() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; kfail=1; fi; }
r=/usr/share/dodo/xdg/labwc/rc.xml
m=/usr/share/dodo/xdg/labwc/menu.xml
kcheck "Alt+Space goes back to the layout before, on the lock screen too" 1 \
	"$(grep -c '<keybind key="A-Space" allowWhenLocked="yes"><action name="SetKeyboardLayout" to="last"/></keybind>' "$r")"
kcheck "Super+Alt+Space opens the layout menu" 1 \
	"$(grep -c '<keybind key="W-A-Space"><action name="ShowMenu" menu="dodo-layout-menu"/></keybind>' "$r")"
# labwc takes a menu for a pipe menu only when it has a label and a program
kcheck "the layout menu is a pipe menu of dodo-keyboard" "Keyboard layout|dodo-keyboard menu" \
	"$(xmllint --xpath 'string(//menu[@id="dodo-layout-menu"]/@label)' "$m")|$(xmllint --xpath 'string(//menu[@id="dodo-layout-menu"]/@execute)' "$m")"
# dodo-keyboard is installed here anyway (test-with): the dependency is what users get
kcheck "the session depends on dodo-keyboard" 1 \
	"$(dpkg-query -W -f='${Depends}' dodo-session | tr ',' '\n' | grep -c '^ *dodo-keyboard\( \|$\)')"
kcheck "the lock screen starts on the first layout" 0 "$(xmllint --xpath 'string(//keyboard/layoutOnLock)' "$r")"
top=$(xmllint --xpath '/channel/property[@name="panels"]/property[property[@name="output-name"]/@value="Primary"]/property[@name="plugin-ids"]/value/@value' "$p" \
	| tr ' ' '\n' | sed -n 's/^value="\([0-9]*\)"$/\1/p' | while read -r id; do
		# xmllint ends the string with a newline of its own
		xmllint --xpath "string(/channel/property[@name=\"plugins\"]/property[@name=\"plugin-$id\"]/@value)" "$p"
	done | tr '\n' ' ')
kcheck "the layout indicator is on the primary's top panel, between the tray and the sound" \
	"whiskermenu directorymenu separator launcher systray dodo-keyboard pulseaudio clock " "$top"
# defined once; a panel listing it twice is caught by plugin ids against definitions below
kcheck "the layout indicator is defined once" 1 "$(grep -c 'type="string" value="dodo-keyboard"' "$p")"
# Sound and media keys: ours replace labwc's (which call pactl) only when they come after
# <default/>, as labwc keeps the last binding of a key; asked of the XML itself (attribute order and
# comments do not matter), each key bound once inside <keyboard>, after its one <default/>.
echo "sound and media keys"
kx() { xmllint --xpath "$1" "$r"; }
snd=/usr/libexec/dodo-session/sound
# key|command
for kc in "XF86AudioRaiseVolume|$snd up" "XF86AudioLowerVolume|$snd down" "XF86AudioMute|$snd mute" \
	"XF86AudioMicMute|$snd mic" 'XF86AudioPlay|playerctl play-pause' 'XF86AudioPause|playerctl pause' \
	'XF86AudioStop|playerctl stop' 'XF86AudioNext|playerctl next' 'XF86AudioPrev|playerctl previous'; do
	k=${kc%%|*}
	kcheck "$k: bound once, after the one <default/>, on the lock screen too, to its one command" "1|1|1|1|yes|${kc#*|}" \
		"$(kx 'count(//keyboard/default)')|$(kx "count(//keyboard/keybind[@key=\"$k\"])")|$(kx "count(//keyboard/default/following-sibling::keybind[@key=\"$k\"])")|$(kx "count(//keyboard/keybind[@key=\"$k\"]/action)")|$(kx "string(//keyboard/keybind[@key=\"$k\"]/@allowWhenLocked)")|$(kx "string(//keyboard/keybind[@key=\"$k\"]/action[@name=\"Execute\"]/@command)")"
done
# What the sound script asks of WirePlumber: a stand-in wpctl writes its arguments down, each in
# brackets, so "-l 1.0" passed as one argument shows.
sw=$(mktemp -d)
mkdir "$sw/bin" "$sw/rt"
printf '#!/bin/sh\n{ printf "[%%s]" "$@"; echo; } >>"%s/log"\n' "$sw" >"$sw/bin/wpctl"
chmod +x "$sw/bin/wpctl"
said() {
	rm -f "$sw/log"
	rc=0
	PATH="$sw/bin:$PATH" XDG_RUNTIME_DIR="$sw/rt" "$snd" "$@" || rc=$?
	echo "exit $rc|$(tr '\n' ';' <"$sw/log" 2>/dev/null)"
}
kcheck "sound up: the sound back on, then 5 % up to 100 %" \
	"exit 0|[set-mute][@DEFAULT_AUDIO_SINK@][0];[set-volume][-l][1.0][@DEFAULT_AUDIO_SINK@][5%+];" "$(said up)"
kcheck "sound down: the sound back on, then 5 % down" \
	"exit 0|[set-mute][@DEFAULT_AUDIO_SINK@][0];[set-volume][@DEFAULT_AUDIO_SINK@][5%-];" "$(said down)"
kcheck "sound mute: the sound off or back on" "exit 0|[set-mute][@DEFAULT_AUDIO_SINK@][toggle];" "$(said mute)"
kcheck "sound mic: the microphone off or back on" "exit 0|[set-mute][@DEFAULT_AUDIO_SOURCE@][toggle];" "$(said mic)"
rm -f "$sw/log"
kcheck "sound mic with no XDG_RUNTIME_DIR: the microphone off only" "[set-mute][@DEFAULT_AUDIO_SOURCE@][1]" \
	"$(env -u XDG_RUNTIME_DIR PATH="$sw/bin:$PATH" "$snd" mic; cat "$sw/log")"
touch "$sw/rt/dodo-locked"
kcheck "sound mic on the lock screen: the microphone off only" "exit 0|[set-mute][@DEFAULT_AUDIO_SOURCE@][1];" "$(said mic)"
kcheck "sound with another word: refused" "exit 2|" "$(said loud 2>/dev/null)"
rm -rf "$sw"
echo "keys that open programs"
for kc in 'XF86HomePage|/usr/libexec/dodo-session/browser' 'XF86Mail|xdg-email' \
	'XF86Search|xfce4-popup-whiskermenu' 'XF86Calculator|galculator' \
	'XF86Tools|mpv --player-operation-mode=pseudo-gui'; do
	k=${kc%%|*}
	kcheck "$k: bound once, after <default/>, not on the lock screen, to its one command" "1|1|1||${kc#*|}" \
		"$(kx "count(//keyboard/keybind[@key=\"$k\"])")|$(kx "count(//keyboard/default/following-sibling::keybind[@key=\"$k\"])")|$(kx "count(//keyboard/keybind[@key=\"$k\"]/action)")|$(kx "string(//keyboard/keybind[@key=\"$k\"]/@allowWhenLocked)")|$(kx "string(//keyboard/keybind[@key=\"$k\"]/action[@name=\"Execute\"]/@command)")"
done
# galculator and mpv are dodotux's to recommend; the others come with the session's own dependencies
# (named in its Depends, not only installed: other packages pull some of them too).
for pc in xdg-utils:xdg-email xdg-utils:xdg-settings libgtk-3-bin:gtk-launch \
	xfce4-whiskermenu-plugin:xfce4-popup-whiskermenu; do
	kcheck "the session depends on ${pc%%:*}, which brings ${pc#*:}" "1 yes" \
		"$(dpkg-query -W -f='${Depends}' dodo-session | tr ',' '\n' | grep -c "^ *${pc%%:*}\( \|$\)") $(command -v "${pc#*:}" >/dev/null && echo yes || echo no)"
done
# The browser script: stand-ins write down what was started. BR_XS = what xdg-settings prints,
# BR_XS_RC its exit code, BR_GL_RC gtk-launch's.
bw=$(mktemp -d)
# shellcheck disable=SC2016 # the stand-in is text; its variables must stay literal
printf '#!/bin/sh\nprintf "%%s\\n" "${BR_XS:-}"; exit "${BR_XS_RC:-0}"\n' >"$bw/xdg-settings"
# shellcheck disable=SC2016 # the stand-in is text; its variables must stay literal
printf '#!/bin/sh\necho "gtk-launch[$*]" >>"%s/log"; exit "${BR_GL_RC:-0}"\n' "$bw" >"$bw/gtk-launch"
printf '#!/bin/sh\necho "x-www-browser[$*]" >>"%s/log"\n' "$bw" >"$bw/x-www-browser"
chmod +x "$bw/xdg-settings" "$bw/gtk-launch" "$bw/x-www-browser"
started() { # VAR=value... : run the browser script with them, print what it started and its code
	rm -f "$bw/log"
	rc=0
	env PATH="$bw:$PATH" "$@" /usr/libexec/dodo-session/browser || rc=$?
	echo "exit $rc|$(tr '\n' ';' <"$bw/log" 2>/dev/null)"
}
kcheck "browser: the default browser xdg-settings names" "exit 0|gtk-launch[lw.desktop];" "$(started BR_XS=lw.desktop)"
kcheck "browser: x-www-browser when the default one cannot start" "exit 0|gtk-launch[lw.desktop];x-www-browser[];" \
	"$(started BR_XS=lw.desktop BR_GL_RC=1)"
kcheck "browser: x-www-browser when xdg-settings fails" "exit 0|x-www-browser[];" "$(started BR_XS_RC=1)"
kcheck "browser: x-www-browser when xdg-settings names no desktop file" "exit 0|x-www-browser[];" "$(started BR_XS=firefox)"
rm -rf "$bw"
for pc in wireplumber:wpctl playerctl:playerctl; do
	kcheck "the session depends on ${pc%%:*}, which brings ${pc#*:}" "1 yes" \
		"$(dpkg-query -W -f='${Depends}' dodo-session | tr ',' '\n' | grep -c "^ *${pc%%:*}\( \|$\)") $(command -v "${pc#*:}" >/dev/null && echo yes || echo no)"
done
# The polkit agent (one line per check): lxpolkit's own autostart entry is for LXDE and Openbox alone
# since 0.5.7, so the session starts it, from the package the session depends on alone (an
# alternative in that Depends would leave the unit without its program).
kcheck "the session target starts the polkit agent" 1 \
	"$(grep -c '^Wants=.* dodo-polkit.service' /usr/lib/systemd/user/dodo-session.target)"
agent=$(sed -n 's/^ExecStart=//p' /usr/lib/systemd/user/dodo-polkit.service)
kcheck "dodo-polkit.service runs lxpolkit's agent" lxpolkit "$(dpkg-query -S "$agent" 2>/dev/null | cut -d: -f1)"
kcheck "the session depends on lxpolkit 0.5.7, with no alternative in that Depends entry" 1 \
	"$(dpkg-query -W -f='${Depends}' dodo-session | tr ',' '\n' | grep -c '^ *lxpolkit (>= 0\.5\.7)$')"
[ "$kfail" = 0 ] || exit 1
[ "$(grep -c 'name="output-name" type="string" value="HEADLESS-1"' "$p")" = 1 ]
[ "$(grep -c 'name="output-name" type="string" value="HEADLESS-2"' "$p")" = 1 ]
# The top panel follows the main monitor, whichever it is at the moment; the bottom ones stay by name
[ "$(grep -c 'name="output-name" type="string" value="Primary"' "$p")" = 1 ] \
	|| { echo "the top panel is not on the primary monitor, whichever it is"; exit 1; }
panel_output() {
	n=$(xmllint --xpath "string(/channel/property[@name=\"panels\"]/value[$1]/@value)" "$p")
	xmllint --xpath "string(/channel/property[@name=\"panels\"]/property[@name=\"panel-$n\"]/property[@name=\"output-name\"]/@value)" "$p"
}
[ "$(panel_output 1)" = Primary ] && [ "$(panel_output 2)" = HEADLESS-1 ] \
	|| { echo "the primary's panels are not first"; exit 1; }
[ "$(grep -c 'type="string" value="pulseaudio"' "$p")" = 1 ] || { echo "not one sound plugin"; exit 1; }
[ "$(grep -c 'type="string" value="clock"' "$p")" = 2 ] || { echo "not one clock per output"; exit 1; }
# Every plugin a panel lists is defined and every one defined is listed: xfce4-panel asks at login
# what to do with a listed plugin it cannot find.
used=$(xmllint --xpath '//property[@name="plugin-ids"]/value/@value' "$p" | tr ' ' '\n' | sed -n 's/^value="\([0-9]*\)"$/\1/p' | sort -n)
defined=$(xmllint --xpath '/channel/property[@name="plugins"]/property/@name' "$p" | tr ' ' '\n' | sed -n 's/^name="plugin-\([0-9]*\)"$/\1/p' | sort -n)
[ -n "$used" ] && [ "$used" = "$defined" ] || { echo "panel plugin ids and plugin definitions differ"; exit 1; }
# The other monitor's clock is the last plugin of its panel, at the right edge.
last=$(xmllint --xpath '/channel/property[@name="panels"]/property[property[@name="output-name"]/@value="HEADLESS-2"]/property[@name="plugin-ids"]/value[last()]/@value' "$p" | sed -n 's/.*value="\([0-9]*\)".*/\1/p')
[ "$(xmllint --xpath "string(/channel/property[@name=\"plugins\"]/property[@name=\"plugin-$last\"]/@value)" "$p")" = clock ] \
	|| { echo "the other monitor's clock is not at the right edge of its panel"; exit 1; }
grep -q 'value="/usr/share/dodo/panel/dodo-screenshot.desktop"' "$p"
[ -r /usr/share/dodo/panel/dodo-screenshot.desktop ]

# Whisker falls back to its built-in defaults past the empty nodes the panel keeps in the user's
# channel, so its settings belong in defaults.rc, and none may come back to the xfconf layout.
echo "whisker"
! grep -q -e show-command- -e button-title "$p" || { echo "Whisker settings in the panel layout"; exit 1; }
w=/usr/share/dodo/xdg/xfce4/whiskermenu/defaults.rc
for c in logout switchuser hibernate settings menueditor profile; do
	grep -qx "show-command-$c=false" "$w" || { echo "Whisker shows $c"; exit 1; }
done
for c in lockscreen logoutuser restart shutdown suspend; do
	grep -qx "show-command-$c=true" "$w" || { echo "Whisker hides $c"; exit 1; }
	cmd=$(sed -n "s/^command-$c=//p" "$w")
	[ -x "${cmd%% *}" ] || { echo "Whisker $c runs a missing program: $cmd"; exit 1; }
done
# The look the session names must be there: an unknown key makes glib-compile-schemas drop the
# whole override with only a warning, and a missing theme falls back without a word.
echo "look"
glib-compile-schemas --strict --dry-run /usr/share/glib-2.0/schemas || { echo "the gschema override does not compile"; exit 1; }
# The defaults as programs read them (compiled by the dpkg trigger): the theme shows the override was
# taken whole, the button layout gives self-drawn title bars the buttons labwc draws.
default_is() {
	got=$(GSETTINGS_BACKEND=memory gsettings get "$1" "$2") || { echo "gsettings cannot read $1 $2"; exit 1; }
	[ "$got" = "$3" ] || { echo "default $1 $2 is $got, not $3"; exit 1; }
}
default_is org.gnome.desktop.interface gtk-theme "'Chamarel'"
default_is org.gnome.desktop.wm.preferences button-layout "':minimize,maximize,close'"
for v in gtk-theme icon-theme cursor-theme; do
	t=$(sed -n "s/^$v='\\(.*\\)'$/\\1/p" /usr/share/glib-2.0/schemas/20_dodo-session.gschema.override)
	d=/usr/share/themes; [ "$v" = gtk-theme ] || d=/usr/share/icons
	[ -n "$t" ] && [ -d "$d/$t" ] || { echo "$v '$t' is not installed in $d"; exit 1; }
done
# The icon theme is named in three places: GTK (above), labwc's window and menu icons, fuzzel.
for t in "$(sed -n 's#.*<icon>\(.*\)</icon>.*#\1#p' /usr/share/dodo/xdg/labwc/rc.xml)" \
		"$(sed -n 's/^icon-theme=//p' /usr/share/dodo/xdg/fuzzel/fuzzel.ini)"; do
	[ -n "$t" ] && [ -s "/usr/share/icons/$t/index.theme" ] || { echo "labwc or fuzzel names icon theme '$t', not installed"; exit 1; }
done
c=$(sed -n 's/^XCURSOR_THEME=//p' /usr/share/dodo/xdg/labwc/environment)
[ -d "/usr/share/icons/$c" ] || { echo "XCURSOR_THEME '$c' is not installed"; exit 1; }
l=$(sed -n 's#.*<name>\(.*\)</name>.*#\1#p' /usr/share/dodo/xdg/labwc/rc.xml | head -n 1)
[ -s "/usr/share/themes/$l/labwc/themerc" ] || { echo "the labwc theme '$l' is not installed"; exit 1; }
i=$(sed -n 's/^button-icon=//p' "$w")
[ -s "$i" ] || { echo "the Applications button icon $i is missing"; exit 1; }
echo "lock"
cat "$run/gtklock.log"
# A marker left with no gtklock (one that died) is not a lock: the script locks.
[ -e "$run/stale-ok" ] && [ "$(wc -l < "$run/stale-pids")" = 1 ] \
	|| { echo "the lock script took a stale marker for a lock"; cat "$run/stale.log"; exit 1; }
# A gtklock that runs but has not locked yet (a fake that locks a second later) is waited for.
[ -e "$run/slow-ok" ] || { echo "the lock script returned while a running gtklock had not locked yet"; exit 1; }
[ -e "$run/lock1" ] || { echo "the lock script did not lock the session"; exit 1; }
[ -e "$run/held1" ] || { echo "the lock script returned before the screen was locked"; exit 1; }
[ "$(wc -l < "$run/pids1")" = 1 ] || { echo "the lock script left $(wc -l < "$run/pids1") gtklock running"; exit 1; }
[ -e "$run/lock2" ] || { echo "the lock script fails when the screen is already locked"; exit 1; }
cmp -s "$run/pids1" "$run/pids2" || { echo "the lock script started a second gtklock over a lock"; exit 1; }
# follows FLAG VALUE FILE: a line VALUE right after a line FLAG (one argument a line), so a value
# with spaces reached gtklock as one argument.
follows() { awk -v f="$1" -v v="$2" 'p == f && $0 == v { ok = 1 } { p = $0 } END { exit !ok }' "$3"; }
# The password field on the primary monitor: primary = ..., HEADLESS-1 in the session.conf above.
follows --monitor-priority HEADLESS-1 "$run/gtklock-args" \
	|| { echo "gtklock does not put the password field on the primary monitor: $(cat "$run/gtklock-args")"; exit 1; }
! follows --monitor-priority "" "$run/gtklock-args" || { echo "gtklock gets an empty monitor name"; exit 1; }
# lock-background= of session.conf, a path with spaces, is handed to gtklock whole.
pic="$run/home/My Pictures/lock picture.png"
follows --background "$pic" "$run/gtklock-args" \
	|| { echo "gtklock does not get lock-background=: $(cat "$run/gtklock-args")"; exit 1; }
# Without AccountsService (as here) the userinfo module only warns; these are the real failures.
if grep -i -E "(module|style|config) loading failed|failed to lock|executing .* failed" "$run/gtklock.log"; then
	echo "gtklock reported a failure"; exit 1
fi
# Only our config loads the modules, so a line of the userinfo module proves gtklock read it.
grep -q "userinfo-module" "$run/gtklock.log" || { echo "gtklock did not load our config (no userinfo module)"; exit 1; }
g=/usr/share/dodo/xdg/gtklock
for k in style layout background; do
	f=$(sed -n "s/^$k=//p" "$g/config.ini")
	[ -s "$f" ] || { echo "gtklock $k '$f' is missing"; exit 1; }
done
xmllint --noout "$g/layout.ui"
for id in window-box info-box time-box clock-label date-label body-revealer body-grid input-label \
		input-field message-revealer message-scrolled-window message-box warning-label error-label \
		unlock-button; do
	grep -q "id=\"$id\"" "$g/layout.ui" || { echo "the gtklock layout lacks $id"; exit 1; }
done
grep -q "^Wants=.* dodo-idle.service" /usr/lib/systemd/user/dodo-session.target \
	|| { echo "dodo-idle.service is not in dodo-session.target"; exit 1; }
u=/usr/lib/systemd/user/dodo-idle.service
grep -qx "WorkingDirectory=/" "$u" || { echo "dodo-idle.service runs gtklock outside /"; exit 1; }
# Killed with swayidle, gtklock would leave a locked screen with no password field.
grep -qx "KillMode=process" "$u" || { echo "dodo-idle.service would kill a running gtklock"; exit 1; }
sed -n 's/^ExecStart=//p' "$u" > "$run/idle-exec"
LC_ALL=C grep -o '/usr/[a-z/-]*' "$run/idle-exec" > "$run/idle-bins" || true
[ -s "$run/idle-bins" ] || { echo "dodo-idle.service runs nothing by an absolute path"; exit 1; }
while IFS= read -r b; do
	[ -x "$b" ] || { echo "dodo-idle.service runs a missing $b"; exit 1; }
done < "$run/idle-bins"
grep -q "lock /usr/libexec/dodo-session/lock before-sleep /usr/libexec/dodo-session/lock" "$run/idle-exec" \
	|| { echo "swayidle does not run the lock script on lock and before sleep"; exit 1; }
grep -q '<keybind key="W-l"><action name="Execute" command="/usr/libexec/dodo-session/power lock"/>' \
	/usr/share/dodo/xdg/labwc/rc.xml || { echo "Super+L does not lock"; exit 1; }
# Sending a window to another desktop takes you along with it, by number as by arrow: each binding
# is there, and no SendToDesktop says follow= at all (labwc follows by default; that it does is
# checked by hand).
for k in 1 2 3 4 Left:left Right:right; do
	key=${k%%:*}; to=${k#*:}
	grep -qF "<keybind key=\"W-S-$key\"><action name=\"SendToDesktop\" to=\"$to\"/></keybind>" \
		/usr/share/dodo/xdg/labwc/rc.xml || { echo "Super+Shift+$key does not send the window and follow it"; exit 1; }
done
! grep -q 'SendToDesktop[^>]*follow=' /usr/share/dodo/xdg/labwc/rc.xml \
	|| { echo "a SendToDesktop binding sets follow="; exit 1; }
grep -qx "command-lockscreen=/usr/libexec/dodo-session/power lock" "$w" \
	|| { echo "the Lock button does not run power lock"; exit 1; }
grep -q "^lock) exec loginctl lock-session ;;" /usr/libexec/dodo-session/power \
	|| { echo "power lock does not lock the session"; exit 1; }
echo "lock-background"
# The lock script alone, with a fake gtklock that writes its arguments one a line and locks.
f="$run/fakebin"
mkdir -p "$f" "$run/xdg3" "$run/cfg/dodo"
chmod 700 "$run/xdg3"
cat > "$f/gtklock" <<'FAKE'
#!/bin/sh
echo $$ > "$FAKE_ARGS.pid"
printf '%s\n' "$@" > "$FAKE_ARGS"
while [ $# -gt 1 ]; do
	[ "$1" = -L ] && sh -c "$2"
	shift
done
sleep 30
FAKE
chmod +x "$f/gtklock"
lockrun() { # LINE [FORMAT]: the user's session.conf (FORMAT %s: no final newline); leaves
	# gtklock's arguments in args, the log in lock.log
	# shellcheck disable=SC2059 # the format is ours
	printf "${2:-%s\n}" "$1" > "$run/cfg/dodo/session.conf"
	rm -f "$run/xdg3/dodo-locked" "$run/args" "$run/args.pid"
	env -i PATH="$f:/usr/bin:/bin" HOME="$run/home" XDG_CONFIG_HOME="$run/cfg" XDG_RUNTIME_DIR="$run/xdg3" \
		FAKE_ARGS="$run/args" /usr/libexec/dodo-session/lock > "$run/lock.log" 2>&1 \
		|| { echo "the lock script failed: $(cat "$run/lock.log")"; exit 1; }
	kill "$(cat "$run/args.pid")"
}
lockrun "lock-background = $pic"
follows --background "$pic" "$run/args" || { echo "the lock script splits lock-background=: $(cat "$run/args")"; exit 1; }
: > "$run/q\"uote.png"
for bad in "$run/home/My Pictures" "$run/no such.png" "$run/q\"uote.png"; do
	lockrun "lock-background = $bad"
	! grep -qx -- --background "$run/args" || { echo "gtklock gets lock-background=$bad"; exit 1; }
	grep -q "lock-background=.*the default picture is used" "$run/lock.log" \
		|| { echo "no journal line for lock-background=$bad: $(cat "$run/lock.log")"; exit 1; }
done
# An empty value in the user's file takes the machine's back to the default, with neither file
# ending in a newline (as some editors save them).
cp /etc/dodo/session.conf "$run/etc-session.conf"
printf 'lock-background = %s' "$pic" >> /etc/dodo/session.conf
lockrun "lock-background =" %s
cp "$run/etc-session.conf" /etc/dodo/session.conf
! grep -qx -- --background "$run/args" || { echo "an empty lock-background= of the user's does not override the machine's"; exit 1; }
echo "terminal"
t=$(env -i HOME="$run/home" PATH=/usr/bin:/bin XDG_CONFIG_DIRS=/usr/share/dodo/xdg:/etc/xdg xdg-terminal-exec --print-id)
[ "$t" = xfce4-terminal.desktop ] || { echo "default terminal is $t"; exit 1; }
echo "session test: ok"
