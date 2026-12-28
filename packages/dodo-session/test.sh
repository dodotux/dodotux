# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container).
# The whole session runs once, headless, with two outputs and a user session.conf:
#   - every script passes dash -n, and no monitor name ships in the package;
#   - dodo-session starts Atoll (software GLES2, no GPU) with our layers, and Atoll reports no error
#     from its config, menu or actions; the package holds no layer for labwc and depends on dodo-atoll,
#     not on labwc. Without /dev/udmabuf Atoll cannot draw: the test ends before the session and says
#     so; in CI that fails the run (exit 2);
#   - the session and what it starts are called Dodotux (XDG_CURRENT_DESKTOP), the login screen gives
#     the same name, and xdg-desktop-portal, run under it, takes dodotux-portals.conf: as it reads the
#     file, each interface a program needs goes to a portal that is installed and has it, Inhibit to
#     none;
#   - "power logout" ends the session, cleanly;
#   - the login-time files are valid: the xfdesktop wallpaper defaults (XML, one entry per output);
#     the panel layout is valid XML, gives the primary (primary= in session.conf, a list with a
#     missing name first) a top and a bottom panel and lists them first, the other output one
#     bottom panel with the clock at its right edge; the sound plugin, one per panel process,
#     only on the primary; every plugin a panel lists is defined, and none is left over;
#   - the session log says Atoll exited cleanly and ignores the old pinned= key.
#   - the pointer starts on the primary monitor: the session writes <startOutput> for Atoll from
#     primary= (a list, without its empty names) into its own layer, nothing else for Atoll there, and
#     no file without primary= or with one that is no output name; when it cannot write, it says so,
#     leaves no piece of the file and goes on (all through a stand-in for atoll); in the session run
#     the pointer is in the middle of the primary monitor, Dodo's own rc.xml still counts (a key only
#     it binds works), and a startOutput in the user's rc.xml wins;
#   - after a crash of Atoll the session takes the variables Atoll gave systemd back (seen through
#     stand-ins for atoll and systemctl), and ends with Atoll's exit code;
#   - the Whisker menu settings are in its defaults.rc, show only the buttons we run, and none of
#     them is in the panel layout, where Whisker would read past them;
#   - the gschema override compiles and is in effect (the theme, the three title bar buttons), and
#     the GTK theme, icon theme, cursor, window theme and menu
#     icon it names, and the icon theme Atoll and fuzzel name,
#     are installed;
#   - the lock screen: gtklock locks the headless session with our config (found through
#     XDG_CONFIG_DIRS, as at login) and reports no failed module, style or layout; the files the
#     config names exist, the layout keeps every id gtklock looks up, dodo-idle.service is in the
#     session target, runs the lock script and spares a running gtklock, and Super+L and the Lock
#     button lock the session through power lock;
#   - the keyboard layout (one line per check, ok or FAIL): Alt+Space goes back to the layout before,
#     on the lock screen too; Super+Alt+Space opens the layout menu, a pipe menu of dodo-keyboard
#     (a dependency); the lock screen starts on layout 0; the indicator is on the primary's top panel
#     between the tray and the sound and defined once (that Atoll and the panel act on it is checked
#     by Atoll's and dodo-keyboard's own tests and by hand);
#   - the sound and media keys (one line per check): each bound once after <default/>, so ours
#     replace Atoll's, on the lock screen too, to libexec/sound or playerctl; what libexec/sound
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
#   - xfce4-terminal through the layers the session puts in XDG_CONFIG_DIRS: its colours are
#     Chamarel's (chamarel-terminal-theme), its font Dodo's (dodo-theme), xfconf merging the two;
#   - Midnight Commander: at the first login the session writes skin=chamarel (chamarel-terminal-theme's)
#     into the user's mc ini, in its [Midnight-Commander] section, when that names no skin or mc's
#     own default, keeping every other line; it keeps a skin the user chose, edits a linked ini in
#     place, never touches the ini again once its marker is there, and leaves an ini it cannot read
#     (or a link to nothing) alone without the marker, to try again; the session run gets the skin;
#   - Herdr: with /usr/bin/herdr installed, the session writes once the config Dodotux recommends
#     (the package's file, which turns Herdr's own update check off, then an empty line and Chamarel's
#     theme for Herdr without theme.py's do-not-edit line; ours alone, said so, when that cannot be
#     read), only where the user has none (anything at that path is theirs) or completes the one
#     line Herdr's first run leaves, honouring XDG_CONFIG_HOME, XDG_STATE_HOME and HERDR_CONFIG_PATH;
#     it marks it done, and tries again when it could not write or the package's file is missing;
#   - zsh: with /usr/bin/zsh installed, the session puts the package's stub ~/.zshrc once, only in a
#     home with none of zsh's start files (.zshenv, .zprofile, .zshrc, .zlogin; a link counts, even
#     to nothing), honouring XDG_STATE_HOME and ZDOTDIR; it marks it done, and tries again when it
#     could not write; the shared zshrc, read through the stub by an interactive zsh: no first-run
#     menu, nothing on stderr with zsh alone or with every program it uses, 10 000 commands of
#     shared history, completion, each program's functions and aliases only when it is installed
#     (through stand-ins, and the real fzf, zoxide, starship and the two zsh plugins), starship with
#     our colours unless the user has a config or STARSHIP_CONFIG, none on the Linux console, and
#     one empty line above every prompt but the first;
#   - zsh ask (through stand-ins for notify-send and busctl that answer only the exact calls the
#     script must make, as a user of its own): with zsh installed and in /etc/shells, an account of
#     /etc/passwd whose shell AccountsService gives as bash is asked once by a notification with
#     buttons that stays until answered; "Keep bash" is kept; "Use zsh" calls SetShell on the
#     account's own object (polkit may ask, no timeout) and is kept, a failure too, with a
#     notification of what happened; no answer, a failing notify-send or the end of the session
#     keep nothing; no zsh, no server with buttons, no account or an odd answer from AccountsService
#     ask nothing and keep nothing; another shell (an empty one too) or an account that is not in
#     /etc/passwd asks nothing and is kept; XDG_STATE_HOME is honoured, and a marker that cannot be
#     written is said; the unit is in the session target, runs the script, stops with the session
#     and is no oneshot;
#   - the lock script: it leaves an existing lock alone, locks over a stale marker, waits for a
#     gtklock that has not locked yet,
#     returns only once gtklock has locked, and
#     gives the password field to the primary monitor and the picture of lock-background= as one
#     argument; alone, with a fake gtklock: it skips a lock-background= that is a folder, missing
#     or holds a quote, with a line in the log, and an empty one in the user's file overrides the
#     machine's.
apt-get install -y -qq --no-install-recommends libxml2-utils libglib2.0-bin xfconf dbus-daemon >/dev/null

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
# What a user's copy of the recommended config holds: the package's file, an empty line, then
# Chamarel's theme for Herdr without theme.py's do-not-edit line, which must be there to be dropped;
# and without Chamarel's file, the package's alone.
herdr_part=/usr/share/chamarel/herdr/chamarel-night.toml
herdr_want=$cases/herdr-want.toml herdr_ours=$cases/herdr-ours.toml
grep -q '^# Generated by brand/tools/theme.py ' "$herdr_part" \
	|| { echo "FAIL herdr config: Chamarel's theme for Herdr has no theme.py line to drop"; exit 1; }
cp /usr/share/dodo/herdr/config.toml "$herdr_ours"
{ cat "$herdr_ours"; echo; grep -v '^# Generated by brand/tools/theme.py ' "$herdr_part"; } > "$herdr_want"
grep -q '^version_check = false$' "$herdr_want" \
	|| { echo "FAIL herdr config: the recommended config does not turn the update check off"; exit 1; }
grep -q '^\[theme\.custom\]$' "$herdr_want" \
	|| { echo "FAIL herdr config: the recommended config holds no theme of Chamarel's"; exit 1; }
# <label> <wanted state> <shell set-up>: herdr_config_once as the session runs it, with a stand-in
# /usr/bin/herdr unless the set-up says herdr=no; the state is "config=<written: exactly the
# recommended config, ours and Chamarel's | completed: Herdr's first-run line and that | ours: the
# package's file alone | completed-ours: the first-run line and that | none | other: anything else at
# that path> mark=<yes|no>" and, when the set-up made them, "files=<entries in the
# folder of the config>" for $HOME/files (no temporary file left), "mode=<the config's mode>" for
# $HOME/mode, "said=<yes|no>" for $HOME/said (it printed that it could not write), "unread=<yes|no>"
# for $HOME/unread (it printed that it could not read the package's config) and "without=<yes|no>" for
# $HOME/without (it printed that it wrote without Chamarel's theme), "notemp=<yes|no>" for $HOME/notemp
# (it printed that it could not make its temporary file); src_dir=1 puts a folder where the
# package's config is, part_gone=1 takes Chamarel's theme away. A case that fails
# stops the test (FAIL, exit 1), as every check of this test does.
herdr_case() {
	got=$(
		set +e
		h=$(mktemp -d -p "$cases")
		# shellcheck disable=SC2030 # each case has a home of its own, in its own subshell
		HOME=$h; unset XDG_CONFIG_HOME XDG_STATE_HOME HERDR_CONFIG_PATH
		herdr=yes as_nobody='' src_gone='' src_dir='' part_gone=''
		eval "$3"
		[ -z "$part_gone" ] || mv "$herdr_part" "$herdr_part.away"
		[ -z "$src_gone" ] || mv /usr/share/dodo/herdr/config.toml /usr/share/dodo/herdr/config.toml.away
		[ -z "$src_dir" ] || { mv /usr/share/dodo/herdr/config.toml /usr/share/dodo/herdr/config.toml.away && mkdir /usr/share/dodo/herdr/config.toml; }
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
		[ -z "$part_gone" ] || mv "$herdr_part.away" "$herdr_part"
		[ -z "$src_gone" ] || mv /usr/share/dodo/herdr/config.toml.away /usr/share/dodo/herdr/config.toml
		[ -z "$src_dir" ] || { rmdir /usr/share/dodo/herdr/config.toml && mv /usr/share/dodo/herdr/config.toml.away /usr/share/dodo/herdr/config.toml; }
		cfg=${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml
		if [ -L "$cfg" ]; then c=other
		elif [ ! -e "$cfg" ]; then c=none
		elif [ -f "$cfg" ] && cmp -s "$cfg" "$herdr_want"; then c=written
		elif [ -f "$cfg" ] && { echo 'onboarding = false'; cat "$herdr_want"; } | cmp -s "$cfg" -; then c=completed
		elif [ -f "$cfg" ] && cmp -s "$cfg" "$herdr_ours"; then c=ours
		elif [ -f "$cfg" ] && { echo 'onboarding = false'; cat "$herdr_ours"; } | cmp -s "$cfg" -; then c=completed-ours
		else c=other
		fi
		state="config=$c mark=$([ -e "${XDG_STATE_HOME:-$HOME/.local/state}/dodo/herdr-config" ] && echo yes || echo no)"
		[ ! -e "$HOME/files" ] || state="$state files=$(find "${cfg%/*}" -mindepth 1 -maxdepth 1 | wc -l)"
		[ ! -e "$HOME/mode" ] || state="$state mode=$(stat -c %a "$cfg")"
		[ ! -e "$HOME/said" ] || state="$state said=$(grep -q '^herdr: cannot write ' "$h.out" && echo yes || echo no)"
		[ ! -e "$HOME/unread" ] || state="$state unread=$(grep -q '^herdr: cannot read ' "$h.out" && echo yes || echo no)"
		[ ! -e "$HOME/without" ] || state="$state without=$(grep -q "without Chamarel's theme" "$h.out" && echo yes || echo no)"
		[ ! -e "$HOME/notemp" ] || state="$state notemp=$(grep -q '^herdr: cannot make a temporary file ' "$h.out" && echo yes || echo no)"
		echo "$state"
	)
	if [ "$got" = "$2" ]; then echo "PASS herdr config: $1"
	else echo "FAIL herdr config: $1: got '$got', wanted '$2'"; exit 1; fi
}
herdr_case "no Herdr installed: nothing written" 'config=none mark=no' 'herdr=no'
# shellcheck disable=SC2016 # the set-ups are evaluated in the case; $HOME must stay literal
{
herdr_case "Herdr and no config: the check turned off, marked" 'config=written mark=yes files=1' 'touch "$HOME/files"'
herdr_case "a new config is the user's alone: mode 600" 'config=written mark=yes mode=600' 'touch "$HOME/mode"'
herdr_case "the package's config cannot be read (a folder): nothing written, said so" 'config=none mark=no unread=yes' 'src_dir=1; touch "$HOME/unread"'
herdr_case "no temporary file can be made (TMPDIR is gone): nothing written, said so, tried again" 'config=none mark=no notemp=yes' 'export TMPDIR="$HOME/gone"; touch "$HOME/notemp"'
herdr_case "Herdr and no config, a new one says nothing of a missing theme" 'config=written mark=yes without=no' 'touch "$HOME/without"'
herdr_case "Chamarel's theme cannot be read: ours alone, said so, marked" 'config=ours mark=yes files=1 without=yes' 'part_gone=1; touch "$HOME/without" "$HOME/files"'
herdr_case "Herdr's first run and no Chamarel's theme: completed with ours alone" 'config=completed-ours mark=yes without=yes' 'part_gone=1; touch "$HOME/without"; mkdir -p "$HOME/.config/herdr"; printf "onboarding = false\n" > "$HOME/.config/herdr/config.toml"'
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
# shellcheck disable=SC2016 # the set-up is evaluated in the case; $HOME must stay literal
herdr_case "the package's config missing: nothing written, tried again" 'config=none mark=no unread=yes' 'src_gone=1; touch "$HOME/unread"'

echo "put_new"
# put_new links its file into place: never over a file or into a folder already there (one that came
# after the caller looked), and it says so. Run as the session runs it, in a subshell of its own.
pn=$(mktemp -d -p "$cases")
printf 'ours\n' > "$pn/src"; printf 'mine\n' > "$pn/file"; mkdir "$pn/dir"
pn_try() { ( set +e; . /usr/share/dodo-session/common.sh; put_new "$1" "$pn/src" ) 2>/dev/null && echo written || echo refused; }
if [ "$(pn_try "$pn/file")" = refused ] && [ "$(cat "$pn/file")" = mine ]; then echo "PASS put_new: never over a file"
else echo "FAIL put_new: never over a file"; exit 1; fi
if [ "$(pn_try "$pn/dir")" = refused ] && [ -z "$(find "$pn/dir" -mindepth 1)" ]; then echo "PASS put_new: never into a folder"
else echo "FAIL put_new: never into a folder"; exit 1; fi
if [ "$(pn_try "$pn/new")" = written ] && [ "$(cat "$pn/new")" = ours ] && [ "$(find "$pn" -mindepth 1 -maxdepth 1 | wc -l)" = 4 ]; then echo "PASS put_new: a new file, nothing left beside it"
else echo "FAIL put_new: a new file, nothing left beside it"; exit 1; fi

echo "zsh stub"
# <label> <wanted state> <shell set-up>: zsh_stub_once as the session runs it, with a stand-in
# /usr/bin/zsh unless the set-up says zsh=no; the state is "zshrc=<stub: exactly the package's stub |
# none | link: a link, left a link | other: anything else> mark=<yes|no>" and, when the set-up made
# them, "files=<entries in the home but the case's own markers>" for $HOME/files (no temporary file
# left), "kept=<yes|no>" for $HOME/kept (the start file the set-up wrote still holds "mine" and no
# stub was put beside it), "said=<yes|no>" for $HOME/said (it printed that it could not write) and
# "unread=<yes|no>" for $HOME/unread (it printed that it could not read the package's stub) and
# "mode=<the stub's mode>" for $HOME/mode; src_dir=1 puts a folder where the package's stub is. The
# stand-in zsh is put back as the package test found it.
had_zsh=$([ -e /usr/bin/zsh ] && echo yes || echo no)
[ "$had_zsh" = no ] || mv /usr/bin/zsh /usr/bin/zsh.test-away
zsh_case() {
	got=$(
		set +e
		h=$(mktemp -d -p "$cases"); HOME=$h; unset XDG_STATE_HOME ZDOTDIR
		zsh=yes as_nobody='' src_gone='' src_dir='' start=''
		eval "$3"
		rm -f /usr/bin/zsh
		[ "$zsh" != yes ] || { printf '#!/bin/sh\n' > /usr/bin/zsh && chmod 755 /usr/bin/zsh; }
		[ -z "$src_gone" ] || mv /usr/share/dodo/zsh/zshrc-stub /usr/share/dodo/zsh/zshrc-stub.away
		[ -z "$src_dir" ] || { mv /usr/share/dodo/zsh/zshrc-stub /usr/share/dodo/zsh/zshrc-stub.away && mkdir /usr/share/dodo/zsh/zshrc-stub; }
		if [ -n "$as_nobody" ]; then
			chown -R nobody "$h"
			setpriv --reuid=nobody --regid=nogroup --clear-groups env HOME="$h" \
				sh -c '. /usr/share/dodo-session/common.sh; zsh_stub_once' >"$h.out" 2>/dev/null
		else
			. /usr/share/dodo-session/common.sh
			zsh_stub_once >"$h.out" 2>/dev/null
		fi
		rm -f /usr/bin/zsh
		[ -z "$src_gone" ] || mv /usr/share/dodo/zsh/zshrc-stub.away /usr/share/dodo/zsh/zshrc-stub
		[ -z "$src_dir" ] || { rmdir /usr/share/dodo/zsh/zshrc-stub && mv /usr/share/dodo/zsh/zshrc-stub.away /usr/share/dodo/zsh/zshrc-stub; }
		rc=$HOME/.zshrc
		if [ -L "$rc" ]; then z='link'
		elif [ ! -e "$rc" ]; then z=none
		elif [ -f "$rc" ] && cmp -s "$rc" /usr/share/dodo/zsh/zshrc-stub; then z=stub
		else z=other
		fi
		state="zshrc=$z mark=$([ -e "${XDG_STATE_HOME:-$HOME/.local/state}/dodo/zsh-stub" ] && echo yes || echo no)"
		[ ! -e "$HOME/files" ] || state="$state files=$(find "$HOME" -mindepth 1 -maxdepth 1 ! -name files ! -name .local | wc -l)"
		[ ! -e "$HOME/kept" ] || state="$state kept=$([ "$(cat "$HOME/$start")" = mine ] && ! cmp -s "$rc" /usr/share/dodo/zsh/zshrc-stub && echo yes || echo no)"
		[ ! -e "$HOME/said" ] || state="$state said=$(grep -q '^zsh: cannot write ' "$h.out" && echo yes || echo no)"
		[ ! -e "$HOME/unread" ] || state="$state unread=$(grep -q '^zsh: cannot read ' "$h.out" && echo yes || echo no)"
		[ ! -e "$HOME/mode" ] || state="$state mode=$(stat -c %a "$rc")"
		echo "$state"
	)
	if [ "$got" = "$2" ]; then echo "PASS zsh stub: $1"
	else echo "FAIL zsh stub: $1: got '$got', wanted '$2'"; exit 1; fi
}
zsh_case "no zsh installed: nothing written" 'zshrc=none mark=no' 'zsh=no'
# shellcheck disable=SC2016 # the set-ups are evaluated in the case; $HOME must stay literal
{
zsh_case "zsh and no start file: the stub, marked, nothing else left" 'zshrc=stub mark=yes files=1' 'touch "$HOME/files"'
zsh_case "the stub is the user's alone: mode 600" 'zshrc=stub mark=yes mode=600' 'touch "$HOME/mode"'
zsh_case "the package's stub cannot be read (a folder): nothing written, said so" 'zshrc=none mark=no said=yes' 'src_dir=1; touch "$HOME/said"'
zsh_case "a .zshrc of the user's: untouched, marked" 'zshrc=other mark=yes kept=yes' 'touch "$HOME/kept"; start=.zshrc; echo mine > "$HOME/.zshrc"'
zsh_case "only a .zshenv: no .zshrc beside it, marked" 'zshrc=none mark=yes kept=yes' 'touch "$HOME/kept"; start=.zshenv; echo mine > "$HOME/.zshenv"'
zsh_case "only a .zprofile: no .zshrc beside it, marked" 'zshrc=none mark=yes kept=yes' 'touch "$HOME/kept"; start=.zprofile; echo mine > "$HOME/.zprofile"'
zsh_case "only a .zlogin: no .zshrc beside it, marked" 'zshrc=none mark=yes kept=yes' 'touch "$HOME/kept"; start=.zlogin; echo mine > "$HOME/.zlogin"'
zsh_case "a .zshrc that links to a file: still a link, the file untouched" 'zshrc=link mark=yes kept=yes' 'touch "$HOME/kept"; mkdir "$HOME/dots"; echo mine > "$HOME/dots/zshrc"; ln -s "$HOME/dots/zshrc" "$HOME/.zshrc"; start=dots/zshrc'
zsh_case "a .zshrc that links to nothing: still a link" 'zshrc=link mark=yes' 'ln -s "$HOME/gone" "$HOME/.zshrc"'
zsh_case "ZDOTDIR: zsh reads another folder, left alone" 'zshrc=none mark=no' 'export ZDOTDIR="$HOME/z"'
zsh_case "the marker is there: never again" 'zshrc=none mark=yes' 'mkdir -p "$HOME/.local/state/dodo"; touch "$HOME/.local/state/dodo/zsh-stub"'
zsh_case "the marker under XDG_STATE_HOME: never again" 'zshrc=none mark=yes' 'export XDG_STATE_HOME="$HOME/st"; mkdir -p "$HOME/st/dodo"; touch "$HOME/st/dodo/zsh-stub"'
zsh_case "the package's stub missing: nothing written, said so" 'zshrc=none mark=no unread=yes' 'src_gone=1; touch "$HOME/unread"'
zsh_case "a home the user cannot write: tried again later" 'zshrc=none mark=no said=yes' 'as_nobody=1; touch "$HOME/said"; mkdir "$HOME/st"; export XDG_STATE_HOME="$HOME/st"; chmod 555 "$HOME"'
}
zsh_case "run as the user: the stub, marked" 'zshrc=stub mark=yes' 'as_nobody=1'
# After the case above: a write that works only for root fails this one too, and it must fail first there.
# shellcheck disable=SC2016 # the set-up is evaluated in the case; $HOME must stay literal
zsh_case "a marker that cannot be written: said so" 'zshrc=stub mark=no said=yes' 'as_nobody=1; touch "$HOME/said"; mkdir -p "$HOME/.local/state/dodo"; chmod 555 "$HOME/.local/state/dodo"'
[ "$had_zsh" = no ] || mv /usr/bin/zsh.test-away /usr/bin/zsh

echo "zsh ask"
# zsh-ask as the service runs it, as a user of its own (dodoask), with stand-ins first on PATH that
# answer only the calls in the exact form the script must make and refuse anything else (exit 3, a
# line in $HOME/unexpected, which fails the case), each writing its arguments to $HOME/calls:
# - notify-send: the question must carry --expire-time=0, --action=zsh=Use zsh and --action=bash=Keep
#   bash; it prints ASK_NOTIFY when the question offers that key (nothing when empty), exits 1 on
#   "fail", waits on "hang"; a notification without actions just succeeds;
# - busctl: GetCapabilities on the session bus (with actions on ASK_CAPS=yes, without on "no", fails
#   otherwise); FindUserByName s dodoask on the system bus (a path on ASK_FIND=ok, a path with a space
#   on "odd", one outside AccountsService on "other", fails otherwise; any other name fails); Shell
#   (s "ASK_SHELL", fails on "fail", "odd" is not a string) on that path only; SetShell s
#   /usr/bin/zsh on that path, with no timeout and polkit allowed to ask, succeeds on ASK_SET=ok.
# <label> <wanted state> <shell set-up>: the state is "asked=<a question with buttons> set=<SetShell
# called> mark=<the marker> note=<changed | unchanged | none: the notification after the answer>",
# and "said=<yes|no>" when the set-up names said_re, a pattern of the log (stderr). The set-up may set
# zsh=no, shells=no (zsh not in /etc/shells), who= (the user it runs as: dodonet, known through
# libnss-extrausers and not in /etc/passwd, or a number the system does not know), hang=1 (the
# session ends while it asks), pre= (a command run as the user first), and the ASK_ variables.
ask_bin=$(mktemp -d -p "$cases")
chmod 755 "$ask_bin"
cat > "$ask_bin/notify-send" <<'EOF'
#!/bin/sh
printf 'notify-send %s\n' "$*" >> "$HOME/calls"
unexpected() { echo "notify-send: $*" >> "$HOME/unexpected"; exit 3; }
case $* in *--action=*) ;; *) exit 0 ;; esac
for want in --expire-time=0 '--action=zsh=Use zsh' '--action=bash=Keep bash'; do
	seen=
	for a in "$@"; do [ "$a" != "$want" ] || seen=1; done
	[ -n "$seen" ] || unexpected "no $want"
done
case $ASK_NOTIFY in
fail) exit 1 ;;
hang) echo $$ > "$HOME/asking.tmp" && mv "$HOME/asking.tmp" "$HOME/asking"; exec sleep 600 ;;
'') ;;
*) case " $* " in *" --action=$ASK_NOTIFY="*) echo "$ASK_NOTIFY" ;; esac ;;
esac
EOF
cat > "$ask_bin/busctl" <<'EOF'
#!/bin/sh
printf 'busctl %s\n' "$*" >> "$HOME/calls"
unexpected() { echo "busctl: $*" >> "$HOME/unexpected"; exit 3; }
p=/org/freedesktop/Accounts/User4243
u="org.freedesktop.Accounts $p org.freedesktop.Accounts.User"
case $* in
'--user call org.freedesktop.Notifications /org/freedesktop/Notifications org.freedesktop.Notifications GetCapabilities')
	case $ASK_CAPS in
	yes) echo 'as 3 "actions" "body" "body-markup"' ;;
	no) echo 'as 2 "body" "body-markup"' ;;
	*) echo 'Call failed: The name is not activatable' >&2; exit 1 ;;
	esac ;;
'--system call org.freedesktop.Accounts /org/freedesktop/Accounts org.freedesktop.Accounts FindUserByName s dodoask')
	case $ASK_FIND in
	ok) echo "o \"$p\"" ;;
	odd) echo 'o "/org/freedesktop/Accounts/User 4243"' ;;
	other) echo 'o "/org/freedesktop/Other"' ;;
	*) echo 'Call failed: Failed to look up user with name dodoask.' >&2; exit 1 ;;
	esac ;;
"--system get-property $u Shell")
	case $ASK_SHELL in
	fail) echo 'Failed to get property Shell' >&2; exit 1 ;;
	odd) echo 'b true' ;;
	*) echo "s \"$ASK_SHELL\"" ;;
	esac ;;
"--system --timeout=infinity --allow-interactive-authorization=yes call $u SetShell s /usr/bin/zsh")
	[ "$ASK_SET" = ok ] || { echo 'Call failed: Not authorized' >&2; exit 1; } ;;
*) unexpected "$*" ;;
esac
EOF
chmod 755 "$ask_bin/notify-send" "$ask_bin/busctl"
useradd -M -d /nonexistent -s /bin/bash dodoask
# dodonet: an account the system knows that is not in /etc/passwd, as one of LDAP or SSSD would be.
apt-get install -y -qq --no-install-recommends libnss-extrausers >/dev/null
cp /etc/nsswitch.conf "$cases/nsswitch.orig"
sed -i 's/^\(passwd:.*\)$/\1 extrausers/; s/^\(group:.*\)$/\1 extrausers/' /etc/nsswitch.conf
mkdir -p /var/lib/extrausers
echo 'dodonet:x:4300:65534::/nonexistent:/bin/bash' > /var/lib/extrausers/passwd
: > /var/lib/extrausers/group
cp /etc/shells "$cases/shells.orig"
had_zsh=$([ -e /usr/bin/zsh ] && echo yes || echo no)
[ "$had_zsh" = no ] || mv /usr/bin/zsh /usr/bin/zsh.test-away
ask_case() {
	got=$(
		set +e
		h=$(mktemp -d -p "$cases"); chown dodoask "$h"
		zsh=yes shells=yes hang='' said_re='' pre='' who=dodoask
		ASK_NOTIFY='' ASK_CAPS=yes ASK_FIND=ok ASK_SHELL=/bin/bash ASK_SET=ok
		XDG_STATE_HOME=
		eval "$3"
		rm -f /usr/bin/zsh
		[ "$zsh" != yes ] || { printf '#!/bin/sh\n' > /usr/bin/zsh && chmod 755 /usr/bin/zsh; }
		cp "$cases/shells.orig" /etc/shells
		grep -qx /usr/bin/zsh /etc/shells || echo /usr/bin/zsh >> /etc/shells
		[ "$shells" = yes ] || sed -i '\|^/usr/bin/zsh$|d' /etc/shells
		# Another user reaches its home and may write there (dodonet keeps its marker).
		[ "$who" = dodoask ] || chmod 777 "$h"
		if [ -n "$pre" ]; then setpriv --reuid=dodoask --regid=nogroup --clear-groups env HOME="$h" sh -c "$pre"; fi
		# Run in a subshell, ( run ): exec makes $! of a background run the script itself.
		run() {
			exec setpriv --reuid="$who" --regid=nogroup --clear-groups env HOME="$h" \
				${XDG_STATE_HOME:+XDG_STATE_HOME="$XDG_STATE_HOME"} PATH="$ask_bin:$PATH" \
				ASK_NOTIFY="$ASK_NOTIFY" ASK_CAPS="$ASK_CAPS" ASK_FIND="$ASK_FIND" ASK_SHELL="$ASK_SHELL" \
				ASK_SET="$ASK_SET" \
				/usr/libexec/dodo-session/zsh-ask
		}
		if [ -n "$hang" ]; then
			( run ) >"$h.out" 2>"$h.err" &
			pid=$!
			n=0
			while [ ! -e "$h/asking" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
			kill -TERM "$pid"
			[ ! -e "$h/asking" ] || kill -TERM "$(cat "$h/asking")"
			wait "$pid"
		else
			( run ) >"$h.out" 2>"$h.err"
		fi
		rm -f /usr/bin/zsh
		calls=$h/calls
		asked=$(grep -q '^notify-send .*--action=' "$calls" 2>/dev/null && echo yes || echo no)
		set=$(grep -q ' SetShell ' "$calls" 2>/dev/null && echo yes || echo no)
		m=${XDG_STATE_HOME:-$h/.local/state}/dodo/zsh-ask
		if grep -q '^notify-send .*zsh is your shell' "$calls" 2>/dev/null; then note=changed
		elif grep -q '^notify-send .*The shell was not changed' "$calls" 2>/dev/null; then note=unchanged
		else note=none
		fi
		state="asked=$asked set=$set mark=$([ -e "$m" ] && echo yes || echo no) note=$note"
		[ -z "$said_re" ] || state="$state said=$(grep -q -- "$said_re" "$h.err" && echo yes || echo no)"
		# A call in a form the script must not make fails the case whatever its state.
		[ ! -e "$h/unexpected" ] || state="$state unexpected=$(head -n 1 "$h/unexpected")"
		echo "$state"
	)
	if [ "$got" = "$2" ]; then echo "PASS zsh ask: $1"
	else echo "FAIL zsh ask: $1: got '$got', wanted '$2'"; exit 1; fi
}
# shellcheck disable=SC2016 # the set-ups are evaluated in the case; $HOME must stay literal
{
# First: a call in the wrong form here differs from the wanted state only by the guard of unexpected calls.
ask_case "AccountsService does not know the user: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_FIND=no; said_re="does not know"'
ask_case "bash, zsh, a server with buttons: asked; Keep bash is kept" 'asked=yes set=no mark=yes note=none' 'ASK_NOTIFY=bash'
ask_case "bash as /usr/bin/bash: asked too" 'asked=yes set=no mark=yes note=none' 'ASK_SHELL=/usr/bin/bash; ASK_NOTIFY=bash'
ask_case "Use zsh, SetShell works: changed, said so, marked" 'asked=yes set=yes mark=yes note=changed' 'ASK_NOTIFY=zsh'
ask_case "Use zsh, polkit refuses: not changed, said so, marked" 'asked=yes set=yes mark=yes note=unchanged said=yes' 'ASK_NOTIFY=zsh; ASK_SET=no; said_re="not changed: Call failed: Not authorized"'
ask_case "closed without an answer: asked again later" 'asked=yes set=no mark=no note=none said=yes' 'said_re="no answer"'
ask_case "notify-send exits with an error: asked again later" 'asked=yes set=no mark=no note=none' 'ASK_NOTIFY=fail'
ask_case "the session ends while it asks: asked again later" 'asked=yes set=no mark=no note=none' 'ASK_NOTIFY=hang; hang=1'
ask_case "the marker is there: never again" 'asked=no set=no mark=yes note=none' 'ASK_NOTIFY=bash; pre="mkdir -p \$HOME/.local/state/dodo && touch \$HOME/.local/state/dodo/zsh-ask"'
ask_case "the marker under XDG_STATE_HOME: never again" 'asked=no set=no mark=yes note=none' 'ASK_NOTIFY=bash; XDG_STATE_HOME="$h/st"; pre="mkdir -p $h/st/dodo && touch $h/st/dodo/zsh-ask"'
ask_case "an answer under XDG_STATE_HOME is kept there" 'asked=yes set=no mark=yes note=none' 'ASK_NOTIFY=bash; XDG_STATE_HOME="$h/st"'
ask_case "no zsh installed: nothing asked, nothing kept" 'asked=no set=no mark=no note=none' 'ASK_NOTIFY=bash; zsh=no'
ask_case "zsh not in /etc/shells: nothing asked, nothing kept" 'asked=no set=no mark=no note=none' 'ASK_NOTIFY=bash; shells=no'
ask_case "a shell that is not bash (dash): nothing asked, kept" 'asked=no set=no mark=yes note=none' 'ASK_NOTIFY=bash; ASK_SHELL=/bin/dash'
ask_case "zsh already: nothing asked, kept" 'asked=no set=no mark=yes note=none' 'ASK_NOTIFY=bash; ASK_SHELL=/usr/bin/zsh'
ask_case "an empty shell (that is /bin/sh): nothing asked, kept" 'asked=no set=no mark=yes note=none' 'ASK_NOTIFY=bash; ASK_SHELL='
ask_case "an account that is not in /etc/passwd: nothing asked, kept" 'asked=no set=no mark=yes note=none said=yes' 'ASK_NOTIFY=bash; who=dodonet; said_re="not in /etc/passwd"'
ask_case "AccountsService does not give the shell: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_SHELL=fail; said_re="does not give the shell"'
ask_case "AccountsService gives an odd shell: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_SHELL=odd; said_re="odd shell"'
ask_case "a server without buttons: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_CAPS=no; said_re="draws no buttons"'
ask_case "no notification server: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_CAPS=fail; said_re="no notification server"'
ask_case "AccountsService gives an odd path: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_FIND=odd; said_re="odd answer"'
ask_case "AccountsService gives a path outside its own: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; ASK_FIND=other; said_re="odd answer"'
ask_case "an account the system does not know: nothing asked, nothing kept" 'asked=no set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; who=4242; said_re="cannot tell who"'
ask_case "a marker that cannot be written: said so" 'asked=yes set=no mark=no note=none said=yes' 'ASK_NOTIFY=bash; said_re="cannot write"; pre="mkdir -p \$HOME/.local/state/dodo && chmod 555 \$HOME/.local/state/dodo"'
}
cp "$cases/shells.orig" /etc/shells
cp "$cases/nsswitch.orig" /etc/nsswitch.conf
rm -rf /var/lib/extrausers
[ "$had_zsh" = no ] || mv /usr/bin/zsh.test-away /usr/bin/zsh
userdel dodoask
# The unit: started by the session target, runs the script, stopped with the session, and runs (no
# oneshot, which would hold up the target until the click).
ask_unit=/usr/lib/systemd/user/dodo-zsh-ask.service
ask_check() {
	if [ "$2" = "$3" ]; then echo "PASS zsh ask: $1"
	else echo "FAIL zsh ask: $1: got '$2', wanted '$3'"; exit 1; fi
}
ask_check "the session target starts dodo-zsh-ask.service" \
	"$(grep -c '^Wants=.* dodo-zsh-ask\.service\( \|$\)' /usr/lib/systemd/user/dodo-session.target)" 1
ask_exec=$(sed -n 's/^ExecStart=//p' "$ask_unit")
ask_check "dodo-zsh-ask.service runs zsh-ask" "$ask_exec $([ -x "$ask_exec" ] && echo runs)" \
	'/usr/libexec/dodo-session/zsh-ask runs'
ask_check "dodo-zsh-ask.service stops with the session" "$(sed -n 's/^PartOf=//p' "$ask_unit")" graphical-session.target
ask_check "dodo-zsh-ask.service runs, not a oneshot" "$(sed -n 's/^Type=//p' "$ask_unit")" exec

echo "shared zshrc"
# The shared settings as an interactive zsh reads them through the stub, each in a home of its own
# (one line per check, PASS or FAIL). First with zsh alone, then with the programs they use.
apt-get install -y -qq --no-install-recommends zsh >/dev/null
zhome() {
	zh=$(mktemp -d -p "$cases") && cp /usr/share/dodo/zsh/zshrc-stub "$zh/.zshrc" && mkdir "$zh/bin" && echo "$zh"
}
# <home> <TERM> <code>: what an interactive zsh prints for <code>, stderr kept apart.
zrun() {
	env -i HOME="$1" PATH="$1/bin:/usr/bin:/bin" TERM="$2" LANG=C.UTF-8 zsh -i -c "$3" </dev/null
}
# <label> <got> <wanted>
zis() {
	if [ "$2" = "$3" ]; then echo "PASS shared zshrc: $1"
	else echo "FAIL shared zshrc: $1: got '$2', wanted '$3'"; exit 1; fi
}
# A stand-in program that prints its arguments.
stand_in() {
	printf '#!/bin/sh\necho "%s $*"\n' "$2" > "$1/bin/$2" && chmod 755 "$1/bin/$2"
}
# zsh's first-run menu, seen on a terminal (script gives one, through SHELL: nobody's own is
# nologin) by a user (it never runs for root):
# the probe must see it in a home without start files, or its silence with the stub would prove
# nothing.
# A zsh that hangs or a script that fails is a failed check, never "no menu".
newuser_menu() {
	chown -R nobody "$1"
	rc=0
	echo q | timeout 20 setpriv --reuid=nobody --regid=nogroup --clear-groups \
		env -i HOME="$1" PATH=/usr/bin:/bin TERM=xterm SHELL=/bin/sh script -qec "zsh -i -c true" /dev/null \
		> "$1.menu" 2>&1 || rc=$?
	case $rc in
	0) ;;
	124) echo "FAIL shared zshrc: zsh did not answer in 20 s" >&2; exit 1 ;;
	*) echo "FAIL shared zshrc: script exited with $rc" >&2; exit 1 ;;
	esac
	grep -c 'zsh-newuser-install' "$1.menu" || true
}
# shellcheck disable=SC2016 # the code is zsh's, expanded by the zsh it runs in
{
h=$(zhome)
empty=$(mktemp -d -p "$cases")
[ "$(newuser_menu "$empty")" -gt 0 ] || { echo "FAIL shared zshrc: the probe does not see zsh's first-run menu"; exit 1; }
zis "the stub: no first-run menu" "$(newuser_menu "$h")" 0
zis "zsh alone: nothing on stderr" "$(zrun "$h" xterm-256color true 2>&1)" ""
# The selection colour of the command line is Chamarel's, as its file sets it; without the file, none,
# and nothing said.
sel=$(zsh -fc '. /usr/share/chamarel/zsh/chamarel-night.zsh && print -r -- "${(j: :)zle_highlight}"')
case $sel in *'bg=#'*) ;; *) echo "FAIL zsh: Chamarel's file sets no selection colour: '$sel'"; exit 1 ;; esac
zis "the command line's selection colour is Chamarel's" "$(zrun "$h" xterm-256color 'print -r -- "${(j: :)zle_highlight}"')" "$sel"
mv /usr/share/chamarel/zsh/chamarel-night.zsh /usr/share/chamarel/zsh/chamarel-night.zsh.away
zis "without Chamarel's file: no selection colour, nothing on stderr" "$(zrun "$h" xterm-256color 'print -r -- "${(j: :)zle_highlight}"' 2>&1)" ""
mv /usr/share/chamarel/zsh/chamarel-night.zsh.away /usr/share/chamarel/zsh/chamarel-night.zsh
zis "history: 10 000 in memory and file, shared, no duplicates, extended, space hides; incappend off" \
	"$(zrun "$h" xterm-256color 'print -r -- $HISTSIZE $SAVEHIST $options[sharehistory] $options[histignorealldups] $options[extendedhistory] $options[histignorespace] $options[incappendhistory]')" \
	"10000 10000 on on on on off"
zis "completion started" "$(zrun "$h" xterm-256color '(( $+functions[compdef] )) && echo yes')" "yes"
zis "without eza, batcat, fdfind, lazygit: no ll, no aliases" \
	"$(zrun "$h" xterm-256color 'print -r -- $+functions[ll] $+aliases[bat] $+aliases[fd] $+aliases[lg]')" "0 0 0 0"
mkdir -p "$h/.local/bin"
# Put first when PATH lacks it, and not twice when PATH has it already.
zis "the user's .local/bin first in path, once" \
	"$(zrun "$h" xterm 'print -r -- $path[1]') $(env -i HOME="$h" PATH="$h/bin:$h/.local/bin:/usr/bin:/bin" TERM=xterm LANG=C.UTF-8 zsh -i -c 'print -r -- ${#${(M)path:#$HOME/.local/bin}}' </dev/null)" \
	"$h/.local/bin 1"
h=$(zhome)
for c in eza batcat fdfind lazygit; do stand_in "$h" "$c"; done
zis "with eza, batcat, fdfind, lazygit: ll la lt, ls stays ls, bat, fd, lg; bat in the terminal's colours" \
	"$(zrun "$h" xterm-256color 'print -r -- $+functions[ll] $+functions[la] $+functions[lt] $+functions[ls] $+aliases[ls] $aliases[bat] $aliases[fd] $aliases[lg] $BAT_THEME')" \
	"1 1 1 0 0 batcat fdfind lazygit ansi"
zis "ll la lt through eza with icons, the arguments passed on" \
	"$(zrun "$h" xterm-256color 'll x; la; lt y z')" \
	"$(printf 'eza -la --git --icons=auto x\neza -la --icons=auto\neza --tree --icons=auto y z')"
zis "ll la lt on the Linux console: no icons" "$(zrun "$h" linux 'll; la; lt')" \
	"$(printf 'eza -la --git\neza -la\neza --tree')"
# A user's alias of the same name below the stub, and the settings read again (source ~/.zshrc).
printf "alias ll='ls -lh'\n" >> "$h/.zshrc"
zis "a user's alias ll, read again: no error, the alias wins" "$(zrun "$h" xterm-256color 'source ~/.zshrc; whence -w ll' 2>&1)" "ll: alias"
stand_in "$h" bat
zis "a program named bat installed: no alias over it" "$(zrun "$h" xterm-256color 'print -r -- $+aliases[bat]')" "0"

# starship from Debian, as users get it; while testing does not have it (it comes and goes there), the last
# one that was in it, from Debian's own archive of old packages, checked against a pinned sha256.
starship=starship
if ! apt-get install -s -qq --no-install-recommends starship >/dev/null 2>&1; then
	arch=$(dpkg --print-architecture)
	case $arch in
	amd64) starship_sum=899943a3682b23b2e466efd3c8d560c2b2e4d70c287d27ff339871a8d8bf976a ;;
	arm64) starship_sum=fe9fc566980582d85062fcab6d5aa5ad59d4048ac6db63a7eea33cbe7b84e69b ;;
	*) echo "Debian has no starship to install, and none is pinned for $arch" >&2; exit 2 ;;
	esac
	starship=$cases/starship.deb
	starship_url=https://snapshot.debian.org/archive/debian/20261117T203056Z/pool/main/s/starship/starship_1.27.0-3_$arch.deb
	echo "starship is not in Debian's testing: 1.27.0-3 from snapshot.debian.org"
	apt-get install -y -qq --no-install-recommends ca-certificates curl >/dev/null ||
		{ echo "could not install curl to fetch starship" >&2; exit 2; }
	curl -fsSL --proto =https --retry 3 --connect-timeout 60 --speed-limit 1024 --speed-time 60 -o "$starship" "$starship_url" ||
		{ echo "could not fetch $starship_url" >&2; exit 2; }
	echo "$starship_sum  $starship" | sha256sum -c --quiet ||
		{ echo "the starship package is not the one pinned" >&2; exit 2; }
fi
apt-get install -y -qq --no-install-recommends "$starship" fzf zoxide zsh-autosuggestions zsh-syntax-highlighting >/dev/null
h=$(zhome)
for c in eza batcat fdfind lazygit; do stand_in "$h" "$c"; done
zis "everything installed: nothing on stderr" "$(zrun "$h" xterm-256color true 2>&1)" ""
zis "suggestions and command-line colours loaded" \
	"$(zrun "$h" xterm-256color 'print -r -- $+functions[_zsh_autosuggest_start] $+functions[_zsh_highlight]')" "1 1"
# fzf binds its keys only on a terminal (script gives one): Ctrl+R is fzf's there.
zis "on a terminal, Ctrl+R is fzf's" \
	"$(echo | env -i HOME="$h" PATH="$h/bin:/usr/bin:/bin" TERM=xterm-256color LANG=C.UTF-8 SHELL=/bin/sh ZCODE='bindkey "^R"' \
		script -qec 'zsh -i -c "$ZCODE"' /dev/null | tr -d '\r' | sed '/^$/d')" '"^R" fzf-history-widget'
zis "zoxide: z and zi, cd stays the builtin" "$(zrun "$h" xterm-256color '(( $+functions[z] && $+functions[zi] )) && whence -w cd')" "cd: builtin"
zis "starship with our colours when the user has no config" \
	"$(zrun "$h" xterm-256color 'print -r -- $STARSHIP_CONFIG; [[ $PROMPT == *starship* ]] && echo starship')" \
	"$(printf '/usr/share/chamarel/starship/chamarel-night.toml\nstarship')"
zis "the Linux console: no starship" "$(zrun "$h" linux '[[ $PROMPT == *starship* ]] && echo starship || echo plain')" "plain"
zis "a dumb terminal (an editor's shell): no starship" "$(zrun "$h" dumb '[[ $PROMPT == *starship* ]] && echo starship || echo plain')" "plain"
zis "an empty line above every prompt but the first, one only" \
	"$(zrun "$h" xterm-256color 'p0=$PROMPT; for i in 1 2 3; do for f in $precmd_functions; do $f; done; p[i]=$PROMPT; done
		[[ $p[1] == $p0 ]] && echo first; [[ $p[2] == $'"'"'\n'"'"'$p0 ]] && echo second; [[ $p[3] == $p[2] ]] && echo third')" \
	"$(printf 'first\nsecond\nthird')"
mkdir -p "$h/.config" && : > "$h/.config/starship.toml"
zis "a starship config of the user's: ours not set" "$(zrun "$h" xterm-256color 'print -r -- ${STARSHIP_CONFIG-unset}')" "unset"
rm "$h/.config/starship.toml"
zis "STARSHIP_CONFIG set already: kept" \
	"$(env -i HOME="$h" PATH="$h/bin:/usr/bin:/bin" TERM=xterm LANG=C.UTF-8 STARSHIP_CONFIG=/elsewhere.toml zsh -i -c 'print -r -- $STARSHIP_CONFIG' </dev/null)" \
	"/elsewhere.toml"
}

names=$(dpkg -L dodo-session | while read -r f; do [ -f "$f" ] && grep -lE "Virtual-[0-9]|DP-[0-9]|HDMI-[A-Z]-[0-9]" "$f"; done || true)
[ -z "$names" ] || { echo "monitor names in: $names"; exit 1; }

# same LABEL GOT WANT: one line, PASS or FAIL; a FAIL ends the test.
same() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2', want '$3'"; exit 1; fi; }

echo "login"
# The session as far as Atoll, which a stand-in is: it keeps the runtime layer as Atoll would find it
# and ends with ATOLL_RC. systemctl is one too, and writes down what it is asked.
li=$(mktemp -d)
mkdir "$li/bin"
cat > "$li/bin/atoll" <<EOF
#!/bin/sh
echo atoll >> $li/calls
rm -rf $li/layer
cp -r "\$XDG_RUNTIME_DIR/dodo/xdg" $li/layer
exit "\$ATOLL_RC"
EOF
printf '#!/bin/sh\necho "systemctl $*" >> %s/calls\n' "$li" > "$li/bin/systemctl"
# With LAYER=none the folder for Atoll in the runtime layer cannot be made; with LAYER=full what is
# written there breaks off, as on a full disk.
cat > "$li/bin/mkdir" <<'EOF'
#!/bin/sh
case "${LAYER:-} $*" in
none*/dodo/xdg/atoll) echo "mkdir: refused" >&2; exit 1 ;;
full*/dodo/xdg/atoll) /usr/bin/mkdir "$@" && for d in "$@"; do :; done && exec ln -s /dev/full "$d/rc.xml" ;;
esac
exec /usr/bin/mkdir "$@"
EOF
chmod +x "$li/bin/"*
# <session.conf> [NAME=VALUE...]: a login with this file of the user's; the exit code in $lrc
login() {
	conf=$1; shift
	rm -rf "${li:?}/home" "$li/run" "$li/calls" "$li/layer"
	mkdir -p "$li/home/.config/dodo" "$li/run"
	printf '%s\n' "$conf" > "$li/home/.config/dodo/session.conf"
	lrc=0
	env -i HOME="$li/home" PATH="$li/bin:/usr/bin:/bin" XDG_RUNTIME_DIR="$li/run" LANG=C.UTF-8 \
		WLR_RENDERER_FORCE_SOFTWARE=1 ATOLL_RC=0 "$@" timeout 60 dodo-session || lrc=$?
}
for_atoll() { [ ! -d "$li/layer/atoll" ] || find "$li/layer/atoll" -mindepth 1 -printf '%P '; }
# how often Atoll was started
starts() { grep -c '^atoll$' "$li/calls" || true; }
start_output() { xmllint --xpath 'string(/atoll_config/core/startOutput)' "$li/layer/atoll/rc.xml" 2>/dev/null || echo unread; }
login 'primary = ,NOPE-9,, HEADLESS-1'
same "login: Atoll is given the names of primary= to start the pointer on" "$(start_output)" "NOPE-9,HEADLESS-1"
same "login: the session's layer holds that alone for Atoll" "$(for_atoll)" "rc.xml "
login 'primary ='
same "login: without primary= Atoll is given nothing" "exit $lrc, starts $(starts), $(for_atoll)" "exit 0, starts 1, "
login 'primary = DP-1<'
same "login: a primary= that is no output name gives Atoll nothing" "exit $lrc, starts $(starts), $(for_atoll)" "exit 0, starts 1, "
cannot() { grep -c 'the pointer does not start on the primary monitor$' "$li/home/.local/state/dodo-session.log" || true; }
login 'primary = HEADLESS-1' LAYER=none
same "login: the file for Atoll cannot be written: said, and Atoll starts" "said $(cannot), starts $(starts)" "said 1, starts 1"
login 'primary = HEADLESS-1' LAYER=full
same "login: the file for Atoll breaks off: said, no piece of it left, and Atoll starts" \
	"said $(cannot), starts $(starts), $(for_atoll)" "said 1, starts 1, "
# Atoll takes its variables back from systemd when it ends; after a crash the session must.
login 'primary = HEADLESS-1' ATOLL_RC=139
same "login: a crash of Atoll is the exit code of the session" "$lrc" 139
for v in WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XCURSOR_THEME XCURSOR_SIZE DISPLAY ATOLL_PID ATOLL_VER; do
	same "login: after a crash systemd does not keep $v" \
		"$(sed '1,/^atoll$/d' "$li/calls" | grep '^systemctl --user unset-environment ' | tr ' ' '\n' | grep -cx "$v")" 1
done
same "the session depends on the Atoll that knows startOutput" \
	"$(dpkg-query -W -f='${Depends}' dodo-session | tr ',' '\n' | grep -c '^ *dodo-atoll (>= 0\.3\.0)$')" 1

# Atoll draws with GLES2: here on the processor (llvmpipe), into buffers of /dev/udmabuf. On a
# developer's machine a missing device ends the test here, before the session and what is read from
# it; in CI it is a test that could not check: exit 2 (docs/shell.md 35).
if [ ! -e /dev/udmabuf ]; then
	if [ "${CI:-}" = true ]; then
		echo "the session cannot run: no /dev/udmabuf in this container, and CI must run it" >&2
		exit 2
	fi
	echo "SKIPPED the session and every check after it: no /dev/udmabuf in this container"
	exit 0
fi
apt-get install -y -qq --no-install-recommends libgl1-mesa-dri libegl-mesa0 >/dev/null

run=$(mktemp -d)
mkdir -p "$run/xdg" "$run/home/.config/dodo" "$run/home/.config/atoll" "$run/snap"
chmod 700 "$run/xdg"
mkdir -p "$run/home/My Pictures"
cp /usr/share/backgrounds/dodo/wallpaper-lagoon-dodo-mouse.png "$run/home/My Pictures/lock picture.png"
# primary = HEADLESS-1, after a name that is not there, empty names and a space: without
# primary= the session takes HEADLESS-2 here (a needle showed it), so the panel and lock checks
# below fail unless primary= is followed.
printf 'primary = ,NOPE-9,, HEADLESS-1\npinned = HEADLESS-2\nlock-background = %s\n' "$run/home/My Pictures/lock picture.png" \
	> "$run/home/.config/dodo/session.conf"
# The names of the outputs that have the pointer in their middle. Nothing is drawn behind it (the units
# of the panel and the desktop do not run here), so a piece of the screen of one colour has no pointer.
cat > "$run/pointer" <<'EOF'
#!/bin/sh
for o in HEADLESS-1 HEADLESS-2; do
	size=$(grim -o "$o" -t ppm - | head -n 2 | tail -n 1)
	pos=$(wlr-randr --json | jq -r --arg o "$o" '.[] | select(.name == $o) | "\(.position.x) \(.position.y)"')
	piece=$(echo "$pos $size" | awk '{ printf "%d,%d 40x40", $1 + $3 / 2 - 4, $2 + $4 / 2 - 4 }')
	[ "$(grim -c -g "$piece" -t ppm - | tail -c 4800 | od -An -v -tx1 -w3 | sort -u | wc -l)" = 1 ] || printf '%s ' "$o"
done
EOF
printf '<?xml version="1.0"?>\n<atoll_config><core><startOutput>HEADLESS-2</startOutput></core></atoll_config>\n' > "$run/user-rc.xml"
# The user's autostart (read after ours): keep the login-time layer, and look where the pointer is. Press
# a key that only Dodo's rc.xml binds (Play, to playerctl, a stand-in here). Then the user's rc.xml
# names the other output, which counts from the next change of the outputs; take both back.
# Then lock the screen as the session does (the lock script, our config through XDG_CONFIG_DIRS):
# once, which returns only when locked, and again, which must leave that lock alone. Keep a picture
# of the lock screen for a human, and log out as the menus do. A log out that did nothing is noted, and
# the session ended without it.
cat > "$run/home/.config/atoll/autostart" <<EOF
printf '%s' "\${XDG_CURRENT_DESKTOP-unset}" > $run/desktop
printf '%s' "\${XFCE_SPAWN_SCOPE-unset}" > $run/spawn-scope
printf '%s' "\${XDG_CONFIG_DIRS-unset}" > $run/xdg-dirs
sleep 2
cp -r "\$XDG_RUNTIME_DIR/dodo" $run/snap/
sh $run/pointer > $run/pointer-ours 2>&1
wtype -s 400 -k XF86AudioPlay
i=0; until [ -e $run/playerctl ] || [ \$i -ge 20 ]; do sleep 0.5; i=\$((i + 1)); done
cp $run/user-rc.xml $run/home/.config/atoll/rc.xml
at=\$(wlr-randr --json | jq -r '.[] | select(.name == "HEADLESS-1") | .position.x')
atoll --reconfigure; sleep 1
wlr-randr --output HEADLESS-1 --pos "\$at,100"; sleep 1
sh $run/pointer > $run/pointer-user 2>&1
rm $run/home/.config/atoll/rc.xml
atoll --reconfigure; sleep 1
wlr-randr --output HEADLESS-1 --pos "\$at,0"; sleep 1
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
/usr/libexec/dodo-session/power logout
i=0
while kill -0 "\$ATOLL_PID" 2>/dev/null; do
	[ \$i -lt 20 ] || { touch $run/still-running; atoll --exit; exit; }
	sleep 0.5; i=\$((i + 1))
done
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
printf '#!/bin/sh\necho "$*" >> %s/playerctl\n' "$run" > "$run/stub/playerctl"
chmod +x "$run/stub/"*

echo "session"
# Herdr installed (a stand-in) for the session run, so the run is seen to write its config.
printf '#!/bin/sh\n' > /usr/bin/herdr && chmod 755 /usr/bin/herdr
rc=0
env -i HOME="$run/home" PATH="$run/stub:/usr/bin:/bin" XDG_RUNTIME_DIR="$run/xdg" LANG=C.UTF-8 \
	WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=2 WLR_RENDERER=gles2 WLR_RENDERER_FORCE_SOFTWARE=1 \
	WLR_NO_HARDWARE_CURSORS=1 timeout 120 dodo-session || rc=$?
log="$run/home/.local/state/dodo-session.log"
cat "$log"
[ "$rc" = 0 ] || { echo "dodo-session exited with $rc"; exit 1; }
grep -q "atoll exited with 0" "$log" || { echo "the session log does not say that Atoll exited cleanly"; exit 1; }
same "the pointer starts in the middle of the primary monitor" "$(cat "$run/pointer-ours")" "HEADLESS-1 "
same "a startOutput in the user's rc.xml wins" "$(cat "$run/pointer-user")" "HEADLESS-2 "
same "Dodo's own rc.xml counts beside it: the Play key works" "$(cat "$run/playerctl" 2>/dev/null)" play-pause
same "power logout ends the session" "$([ -e "$run/still-running" ] && echo "still running after 10 s" || echo ended)" ended
same "what the session starts is told the desktop is Dodotux" "$(cat "$run/desktop")" Dodotux
name=$(sed -n 's/^DesktopNames=//p' /usr/share/wayland-sessions/dodo.desktop)
same "the login screen gives the desktop the same name" "$name" "$(cat "$run/desktop")"
# What each portal serves: portals.conf(5), as xdg-desktop-portal itself reads our file under the
# session's name (it logs the file it uses and what it gives to whom; it never says that it uses a
# file it could not read). The three portals are installed only now, so the session above ran without
# them.
apt-get install -y -qq --no-install-recommends xdg-desktop-portal-gtk xdg-desktop-portal-wlr gnome-keyring >/dev/null
portals=/usr/share/xdg-desktop-portal
mkdir -p "$run/portal/xdg" && chmod 700 "$run/portal/xdg"
env -i PATH=/usr/bin:/bin HOME="$run/portal" XDG_RUNTIME_DIR="$run/portal/xdg" XDG_CURRENT_DESKTOP="$(cat "$run/desktop")" \
	timeout 30 dbus-run-session -- /usr/libexec/xdg-desktop-portal -v > "$run/portal.log" 2>&1 &
portal=$!
took="XDP: Using portal configuration file '\(.*\)' for desktop .*"
i=0
while [ $i -lt 80 ] && kill -0 $portal 2>/dev/null && ! grep -q "^$took\$" "$run/portal.log"; do
	sleep 0.25; i=$((i + 1))
done
kill $portal 2>/dev/null || true
wait $portal || true
same "xdg-desktop-portal takes our file, by the desktop's name" \
	"$(sed -n "s/^$took\$/\1/p" "$run/portal.log" | sort -u)" "$portals/dodotux-portals.conf"
# <interface>: the portal xdg-desktop-portal read for it, or for the default.
read_for() { sed -n "s/^XDP: Preferred portals for interface '$1': //p" "$run/portal.log" | sort -u; }
given() {
	v=$(read_for "org\.freedesktop\.impl\.portal\.$1")
	[ -n "$v" ] || v=$(read_for default)
	printf '%s\n' "$v"
}
for want in FileChooser:gtk Settings:gtk ScreenCast:wlr Screenshot:wlr Secret:gnome-keyring; do
	k=${want%%:*} v=${want#*:}
	has=$(sed -n 's/^Interfaces=//p' "$portals/portals/$(given "$k").portal" 2>/dev/null | tr ';' '\n' |
		grep -cx "org\.freedesktop\.impl\.portal\.$k") || true
	same "portal $k: from $v, installed and with that interface" "$(given "$k") $has" "$v 1"
done
same "portal Inhibit: none, so that programs ask the compositor" "$(given Inhibit)" none
same "the session depends on dodo-atoll and not on labwc" \
	"$(dpkg-query -W -f='${Depends}' dodo-session | tr ',|' '[\n*]' | sed 's/^ *//; s/ .*//' | grep -xE 'dodo-atoll|labwc' | tr '\n' ' ')" "dodo-atoll "
same "no layer for labwc in the package" "$(dpkg-query -L dodo-session | grep '/labwc' || true)" ""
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
# xfce4-terminal through the session's layers: xfconf reads the channel's files of every directory
# in XDG_CONFIG_DIRS, as the session sets it, and merges them: the colours from Chamarel's layer
# (chamarel-terminal-theme), the font from Dodo's (dodo-theme), neither file holding the other.
want_bg=$(sed -n 's/.*name="color-background" type="string" value="\(#[0-9A-Fa-f]\{6\}\)".*/\1/p' \
	/usr/share/chamarel/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-terminal.xml)
want_font=$(sed -n 's/.*name="font-name" type="string" value="\([^"]*\)".*/\1/p' \
	/usr/share/dodo/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-terminal.xml)
[ -n "$want_bg" ] && [ -n "$want_font" ] || { echo "FAIL xfce4-terminal: no colour in Chamarel's layer or no font in Dodo's"; exit 1; }
dirs=$(cat "$run/xdg-dirs")
case $dirs in unset | '') echo "FAIL xfce4-terminal: the session's XDG_CONFIG_DIRS was not seen"; exit 1 ;; esac
xq() {
	env -i HOME="$run/xfconf-home" PATH=/usr/bin:/bin XDG_CONFIG_DIRS="$dirs" \
		dbus-run-session -- xfconf-query -c xfce4-terminal -p "$1" 2>"$run/xq.err"
}
mkdir -p "$run/xfconf-home"
got=$(xq /color-background) || got=
if [ "$got" = "$want_bg" ]; then echo "PASS xfce4-terminal: the session's layers give it Chamarel's colours"
else echo "FAIL xfce4-terminal: the session's layers give it Chamarel's colours: got '$got', want '$want_bg' ($dirs): $(tail -n 3 "$run/xq.err")"; exit 1; fi
got=$(xq /font-name) || got=
if [ "$got" = "$want_font" ]; then echo "PASS xfce4-terminal: and Dodo's font"
else echo "FAIL xfce4-terminal: and Dodo's font: got '$got', want '$want_font': $(tail -n 3 "$run/xq.err")"; exit 1; fi
# The session run (no mc config in this home) gives mc its skin and says so.
grep -qx 'skin=chamarel' "$run/home/.config/mc/ini" 2>/dev/null \
	|| { echo "the session did not give mc the chamarel skin"; exit 1; }
grep -q "mc skin: chamarel in " "$log" || { echo "the session log does not say it set mc's skin"; exit 1; }
# The session run (Herdr installed, no Herdr config in this home) writes the recommended config and says so.
rm -f /usr/bin/herdr
if cmp -s "$run/home/.config/herdr/config.toml" "$herdr_want" &&
	grep -q "herdr: the recommended config written to " "$log"; then echo "PASS herdr config: the session run writes the recommended config"
else echo "FAIL herdr config: the session run writes the recommended config"; exit 1; fi
# The session run (zsh installed above, no zsh file in this home) puts the stub and says so.
if cmp -s "$run/home/.zshrc" /usr/share/dodo/zsh/zshrc-stub &&
	grep -q "zsh: the Dodotux stub written to " "$log"; then echo "PASS zsh stub: the session run puts the stub"
else echo "FAIL zsh stub: the session run puts the stub"; exit 1; fi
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
same "Atoll finds no error in the Dodo config" "$(grep -E '\[ERROR\] \[[^]]*src/(config|menu|action)' "$log" || true)" ""
[ ! -e "$run/xdg/dodo" ] || { echo "runtime layer left behind"; exit 1; }

echo "login-time files"
s="$run/snap/dodo"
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
r=/usr/share/dodo/xdg/atoll/rc.xml
m=/usr/share/dodo/xdg/atoll/menu.xml
kcheck "Alt+Space goes back to the layout before, on the lock screen too" 1 \
	"$(grep -c '<keybind key="A-Space" allowWhenLocked="yes"><action name="SetKeyboardLayout" to="last"/></keybind>' "$r")"
kcheck "Super+Alt+Space opens the layout menu" 1 \
	"$(grep -c '<keybind key="W-A-Space"><action name="ShowMenu" menu="dodo-layout-menu"/></keybind>' "$r")"
# Atoll takes a menu for a pipe menu only when it has a label and a program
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
# Sound and media keys: ours replace Atoll's (which call pactl) only when they come after
# <default/>, as Atoll keeps the last binding of a key; asked of the XML itself (attribute order and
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
# taken whole, the button layout gives self-drawn title bars the buttons Atoll draws.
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
# settings.ini for programs that read no GSettings (fastfetch), written at login from the user's
# GSettings into the runtime layer: the session's defaults, then a choice of the user's; one group,
# the five names, GTK 3 and GTK 4 the same; the signs Pango writes in a font name are taken as they are,
# a quote or a backslash writes nothing; without gsettings nothing is written and an old file goes.
gs=$(mktemp -d)
mkdir -p "$gs/home"
gtk_try() {
	(
		HOME=$gs/home XDG_CONFIG_HOME=$gs/home/.config GSETTINGS_BACKEND=keyfile
		export HOME XDG_CONFIG_HOME GSETTINGS_BACKEND
		# shellcheck source=/dev/null # the installed copy, as the session reads it
		. /usr/share/dodo-session/common.sh
		"$@"
	)
}
gtk_is() { # <name> <value>: both files hold it
	for v in 3.0 4.0; do
		[ "$(sed -n "s/^$1=//p" "$gs/rt/gtk-$v/settings.ini" 2>/dev/null)" = "$2" ] || return 1
	done
}
ov=/usr/share/glib-2.0/schemas/20_dodo-session.gschema.override
want() { sed -n "s/^$1='\{0,1\}\([^']*\)'\{0,1\}\$/\1/p" "$ov"; }
gtk_try gtk_settings_ini "$gs/rt" >"$gs/log" 2>&1
if gtk_is gtk-theme-name "$(want gtk-theme)" && gtk_is gtk-icon-theme-name "$(want icon-theme)" && gtk_is gtk-font-name "$(want font-name)" \
	&& gtk_is gtk-cursor-theme-name "$(want cursor-theme)" && gtk_is gtk-cursor-theme-size "$(want cursor-size)"; then
	echo "PASS gtk settings.ini: the session's defaults"
else echo "FAIL gtk settings.ini: the session's defaults"; cat "$gs/log" "$gs"/rt/gtk-*/settings.ini 2>/dev/null; exit 1; fi
if [ "$(head -n 1 "$gs/rt/gtk-3.0/settings.ini")" = "[Settings]" ] && [ "$(wc -l <"$gs/rt/gtk-3.0/settings.ini")" = 6 ] \
	&& cmp -s "$gs/rt/gtk-3.0/settings.ini" "$gs/rt/gtk-4.0/settings.ini"; then
	echo "PASS gtk settings.ini: one group, the five names, GTK 3 and GTK 4 the same"
else echo "FAIL gtk settings.ini: one group, the five names, GTK 3 and GTK 4 the same"; cat "$gs"/rt/gtk-*/settings.ini; exit 1; fi
gtk_try gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita'
gtk_try gsettings set org.gnome.desktop.interface font-name 'Cantarell 11'
gtk_try gsettings set org.gnome.desktop.interface cursor-size 32
gtk_try gtk_settings_ini "$gs/rt" >"$gs/log" 2>&1
if gtk_is gtk-theme-name Adwaita && gtk_is gtk-font-name "Cantarell 11" && gtk_is gtk-cursor-theme-size 32; then
	echo "PASS gtk settings.ini: the user's choice"
else echo "FAIL gtk settings.ini: the user's choice"; cat "$gs/log" "$gs/rt/gtk-3.0/settings.ini"; exit 1; fi
for name in 'Roboto Condensed, 11' 'Terminus (TTF) 11' 'Inter 11 @wght=500,opsz=14' 'Inter 11 #tnum=1' 'Fira: Code 10'; do
	gtk_try gsettings set org.gnome.desktop.interface font-name "$name"
	gtk_try gtk_settings_ini "$gs/rt" >"$gs/log" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = 0 ] && gtk_is gtk-font-name "$name" && gtk_is gtk-theme-name Adwaita; then
		echo "PASS gtk settings.ini: a name Pango writes is written as it is ($name)"
	else echo "FAIL gtk settings.ini: a name Pango writes is written as it is ($name)"; cat "$gs/log" "$gs/rt/gtk-3.0/settings.ini"; exit 1; fi
done
gtk_try gsettings set org.gnome.desktop.interface font-name 'Cantarell 11'
for odd in "Bob's Sans 10" 'Foo\Bar 10'; do
	gtk_try gtk_settings_ini "$gs/rt" >/dev/null 2>&1
	gtk_try gsettings set org.gnome.desktop.interface font-name "$odd"
	gtk_try gtk_settings_ini "$gs/rt" >"$gs/log" 2>&1 && rc=0 || rc=$?
	if [ "$rc" != 0 ] && grep -q "font-name is not a plain name" "$gs/log" && [ ! -e "$gs/rt/gtk-4.0/settings.ini" ]; then
		echo "PASS gtk settings.ini: a name that is not plain writes nothing ($odd)"
	else echo "FAIL gtk settings.ini: a name that is not plain writes nothing ($odd)"; cat "$gs/log"; exit 1; fi
	gtk_try gsettings set org.gnome.desktop.interface font-name 'Cantarell 11'
done
mkdir -p "$gs/nobin" && for t in sh mkdir mv rm printf sed date cat; do ln -sf "$(command -v "$t")" "$gs/nobin/$t" 2>/dev/null; done
# An earlier login's files first, so their going is seen.
gtk_try gtk_settings_ini "$gs/rt" >"$gs/log" 2>&1 && [ -e "$gs/rt/gtk-3.0/settings.ini" ] && [ -e "$gs/rt/gtk-4.0/settings.ini" ] && old=yes || old=no
# shellcheck disable=SC2123 # a PATH without gsettings, on purpose
( PATH=$gs/nobin; gtk_try gtk_settings_ini "$gs/rt" ) >>"$gs/log" 2>&1 && rc=0 || rc=$?
if [ "$old" = yes ] && [ "$rc" != 0 ] && grep -q "gsettings gives no" "$gs/log" && [ ! -e "$gs/rt/gtk-3.0/settings.ini" ] && [ ! -e "$gs/rt/gtk-4.0/settings.ini" ]; then
	echo "PASS gtk settings.ini: without gsettings nothing is written and an old file goes"
else echo "FAIL gtk settings.ini: without gsettings nothing is written and an old file goes"; cat "$gs/log"; exit 1; fi
gtk_try gtk_settings_ini "$gs/rt" >/dev/null 2>&1
gtk_try gsettings set org.gnome.desktop.interface font-name ''
gtk_try gtk_settings_ini "$gs/rt" >"$gs/log" 2>&1 && rc=0 || rc=$?
if [ "$rc" != 0 ] && grep -q "font-name is not a plain name" "$gs/log" && [ ! -e "$gs/rt/gtk-3.0/settings.ini" ]; then
	echo "PASS gtk settings.ini: an empty value writes nothing"
else echo "FAIL gtk settings.ini: an empty value writes nothing"; cat "$gs/log"; exit 1; fi
rm -rf "$gs"
# The icon theme is named in three places: GTK (above), Atoll's window and menu icons, fuzzel; the
# runtime settings.ini (above) copies GTK's.
for t in "$(sed -n 's#.*<icon>\(.*\)</icon>.*#\1#p' /usr/share/dodo/xdg/atoll/rc.xml)" \
		"$(sed -n 's/^icon-theme=//p' /usr/share/dodo/xdg/fuzzel/fuzzel.ini)"; do
	[ -n "$t" ] && [ -s "/usr/share/icons/$t/index.theme" ] || { echo "Atoll or fuzzel names icon theme '$t', not installed"; exit 1; }
done
c=$(sed -n 's/^XCURSOR_THEME=//p' /usr/share/dodo/xdg/atoll/environment)
[ -d "/usr/share/icons/$c" ] || { echo "XCURSOR_THEME '$c' is not installed"; exit 1; }
l=$(sed -n 's#.*<name>\(.*\)</name>.*#\1#p' /usr/share/dodo/xdg/atoll/rc.xml | head -n 1)
[ -s "/usr/share/themes/$l/labwc/themerc" ] || { echo "the window theme '$l' is not installed"; exit 1; }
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
	/usr/share/dodo/xdg/atoll/rc.xml || { echo "Super+L does not lock"; exit 1; }
# Sending a window to another desktop takes you along with it, by number as by arrow: each binding
# is there, and no SendToDesktop says follow= at all (Atoll follows by default; that it does is
# checked by hand).
for k in 1 2 3 4 Left:left Right:right; do
	key=${k%%:*}; to=${k#*:}
	grep -qF "<keybind key=\"W-S-$key\"><action name=\"SendToDesktop\" to=\"$to\"/></keybind>" \
		/usr/share/dodo/xdg/atoll/rc.xml || { echo "Super+Shift+$key does not send the window and follow it"; exit 1; }
done
! grep -q 'SendToDesktop[^>]*follow=' /usr/share/dodo/xdg/atoll/rc.xml \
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
