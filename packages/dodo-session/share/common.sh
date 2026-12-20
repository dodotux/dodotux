# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh disable=SC2034 # the variables are read by the scripts that source this file
#
# Shared by the dodo-session scripts (sourced, not run).

DODO_LIB=/usr/libexec/dodo-session
DODO_DEFAULTS=/usr/share/dodo

# Timestamped line in the session log (the scripts send stderr there).
say() {
	printf '%s %s: %s\n' "$(date +%H:%M:%S)" "${0##*/}" "$*" >&2
}

# Value of a key in session.conf: the machine file first, the user's file wins, an empty value
# ("key =") too, which takes the machine's back to the default. Lines are "key = value"; "#"
# starts a comment line. The value may hold spaces (a path), not at its ends. The files are read,
# never sourced; each gets a newline added, as editors may save the last line without one (sed
# would then glue the user's value to the machine's).
conf_get() {
	for f in /etc/dodo/session.conf "${XDG_CONFIG_HOME:-$HOME/.config}/dodo/session.conf"; do
		[ -r "$f" ] && { cat "$f"; echo; } | sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p"
	done | sed 's/[[:space:]]*$//' | tail -n 1
}

# Output names go into generated XML and JSON: letters, digits and - _ . only
# (a comma separates names in a list).
valid_outputs() {
	case $1 in
	*[!A-Za-z0-9._,-]*) return 1 ;;
	esac
	return 0
}

# The runtime layer: generated at login, first in XDG_CONFIG_DIRS.
runtime_dir() {
	printf '%s/dodo' "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not set}"
}

# The look in GTK's settings.ini, for GTK 3 and GTK 4, under DIR (the runtime layer at login): theme,
# icons, font, cursor and its size, as the user's GSettings give them at that moment (docs/settings.md
# rule 3: what follows from a setting goes into the runtime layer). Programs that read no GSettings take
# it from there: fastfetch for a desktop it does not know, GTK programs under XWayland without an
# XSETTINGS manager, GTK 4 without a Settings portal. A change made after login reaches the file at the
# next login. Each file is written whole beside its place and moved there; a value GSettings does not
# give (gsettings missing or failing) or that is no plain name writes nothing, removes what an earlier
# login wrote, and is said. A plain name holds ASCII letters, digits, space and . _ + - , @ = ( ) : #,
# what Pango itself writes in a font name (Roboto Condensed, 11; Terminus (TTF) 11; Inter 11 @wght=500;
# Inter 11 #tnum=1). Beyond them a name is refused: a quote, a backslash, a control character, any
# letter outside ASCII (Noto Sans CJK names stay plain, a family named in Cyrillic does not). Prints what
# it did.
gtk_settings_ini() (
	dir=$1
	# Nothing half true: a file from an earlier login goes when this one cannot be written.
	fail() { rm -f "$dir/gtk-3.0/settings.ini" "$dir/gtk-4.0/settings.ini"; echo "gtk settings.ini not written: $1"; exit 1; }
	ini='[Settings]
'
	for pair in gtk-theme-name:gtk-theme gtk-icon-theme-name:icon-theme gtk-font-name:font-name \
		gtk-cursor-theme-name:cursor-theme gtk-cursor-theme-size:cursor-size; do
		k=${pair%%:*} g=${pair#*:}
		v=$(gsettings get org.gnome.desktop.interface "$g" 2>/dev/null) || fail "gsettings gives no $g"
		# gsettings prints GVariant text: a plain string in single quotes ('Chamarel'), a number bare (24).
		# Only plain names are taken: anything GVariant would escape or GKeyFile would read as an escape
		# (a quote, a backslash, a control character) is refused, never translated between the two. The
		# rest of Pango's signs mean nothing to GKeyFile inside a value (# starts a comment only at the
		# start of a line, a key ends at the first =).
		case $v in "'"*"'") v=${v#\'} v=${v%\'} ;; esac
		case $v in '' | *[!A-Za-z0-9\ ._+,@=:#\(\)-]*) fail "$g is not a plain name: $v" ;; esac
		ini="$ini$k=$v
"
	done
	for gtk in gtk-3.0 gtk-4.0; do
		if ! { mkdir -p "$dir/$gtk" && printf '%s' "$ini" >"$dir/$gtk/.settings.ini.new" &&
			mv -f "$dir/$gtk/.settings.ini.new" "$dir/$gtk/settings.ini"; }; then
			fail "cannot write in $dir/$gtk"
		fi
	done
	echo "gtk settings.ini written: $(printf '%s' "$ini" | sed -n 's/^gtk-theme-name=//p')"
)

# Midnight Commander takes Chamarel's skin (chamarel-terminal-theme), in the terminal's own colours,
# once: at the first Dodo login the user's mc ini gets skin=chamarel in its [Midnight-Commander] section when it
# names no skin there or mc's own default (which mc writes itself on saving), and a marker keeps
# the session from touching the ini again, so a skin picked in mc later stays. The new ini is
# written next to the file a link points to and moved over it, so a link stays a link and a write
# that fails (a full disk) leaves the old ini whole; a hard link to the ini, its ACLs and extended
# attributes are not carried over to the new file. An ini that cannot be read or written, a link
# to nothing, or MC_PROFILE_ROOT (mc then reads its ini under that root) is left alone and tried
# again at the next login; a skin set for the whole machine in mc's global files is not looked for.
# Prints what it did, for the log.
mc_skin_once() (
	mark=${XDG_STATE_HOME:-$HOME/.local/state}/dodo/mc-skin
	ini=${XDG_CONFIG_HOME:-$HOME/.config}/mc/ini
	[ ! -e "$mark" ] || exit 0
	if [ -n "${MC_PROFILE_ROOT:-}" ]; then
		echo "mc skin: MC_PROFILE_ROOT is set, mc reads its ini there: left alone"; exit 0
	fi
	if [ -L "$ini" ] && [ ! -e "$ini" ]; then
		echo "mc skin: $ini links to nothing: left alone"; exit 0
	fi
	# The [Midnight-Commander] skin of an ini, the header read without trailing spaces or CR.
	# shellcheck disable=SC2016 # awk code: its $0 is awk's
	section='/^\[/ { h = $0; sub(/[[:space:]]+$/, "", h); in_mc = (h == "[Midnight-Commander]"); if (in_mc) seen = 1 }'
	if [ -e "$ini" ]; then
		target=$(readlink -f -- "$ini") || { echo "mc skin: cannot follow $ini: left alone"; exit 0; }
		[ -w "$target" ] || { echo "mc skin: cannot write $ini: left alone"; exit 0; }
		new=$(awk "$section"'
			in_mc && !done && /^[[:space:]]*skin[[:space:]]*=/ {
				v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v); done = 1
				if (v == "" || v == "default") { print "skin=chamarel"; next }
			}
			/^\[/ && !in_mc && was_mc && !done { print "skin=chamarel"; done = 1 }
			{ was_mc = in_mc; print }
			END { if (!done) { if (!seen) print "[Midnight-Commander]"; print "skin=chamarel" } }
		' "$ini") || { echo "mc skin: cannot read $ini: left alone"; exit 0; }
		tmp=$(mktemp "${target%/*}/.ini.dodo.XXXXXX") || { echo "mc skin: cannot write next to $target: left alone"; exit 0; }
		trap 'rm -f -- "$tmp"' EXIT
		trap 'exit 1' INT TERM HUP
		if ! { printf '%s\n' "$new" > "$tmp" && chmod --reference="$target" "$tmp" && mv -f -- "$tmp" "$target"; }; then
			rm -f -- "$tmp"; echo "mc skin: cannot write $ini: left alone"; exit 0
		fi
	else
		if ! { mkdir -p "${ini%/*}" && printf '[Midnight-Commander]\nskin=chamarel\n' > "$ini"; }; then
			echo "mc skin: cannot write $ini: left alone"; exit 0
		fi
	fi
	if ! { mkdir -p "${mark%/*}" && : > "$mark"; }; then
		echo "mc skin: cannot write $mark"; exit 0
	fi
	echo "mc skin: $(awk "$section"' in_mc && /^[[:space:]]*skin[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); print; exit }' "$ini") in $ini"
)

# Puts a new file at <dest> holding the lines of <src> (without the do-not-edit line brand/tools/
# theme.py stamps on what it generates: the copy is the user's to change), from a temporary file
# beside it that is linked into place: it appears whole or not at all, never over a file or into a
# folder that came meanwhile. The file is the user's alone (mode 0600, as mktemp makes it). Fails
# when it cannot, a source with no line left included.
put_new() (
	dest=$1 src=$2 tmp=
	trap '[ -z "$tmp" ] || rm -f -- "$tmp"' EXIT
	trap 'exit 1' INT TERM HUP
	mkdir -p "${dest%/*}" && tmp=$(mktemp "${dest%/*}/.${dest##*/}.dodo.XXXXXX") &&
		user_copy "$src" > "$tmp" && ln -T -- "$tmp" "$dest"
)

# The lines of a package file as a user's copy gets them: without theme.py's do-not-edit line. Fails
# when it cannot read the file (grep says 2) and when no line is left (1): an empty copy is no copy.
user_copy() {
	grep -v '^# Generated by brand/tools/theme.py ' -- "$1"
}

# Herdr from our archive is updated through apt, while its own update check offers "herdr update",
# which cannot replace the file the package owns. Once, when /usr/bin/herdr is installed, the session
# writes the config Dodotux recommends (/usr/share/dodo/herdr/config.toml: the update check off,
# agents resumed after a restart, the panes' history kept; then, after an empty line, Chamarel Night,
# chamarel-terminal-theme's /usr/share/chamarel/herdr/chamarel-night.toml, as Herdr reads one file
# and has no include; without it, ours alone, said so) where the user has none,
# and a marker keeps it from writing again, so a config deleted later stays deleted. Herdr's own
# first run writes a config of one line, "onboarding = false" (its welcome seen): such a file is
# completed with ours, its mode kept. Anything else at that path (a file, a link, even to nothing) is
# the user's: marked and never touched. HERDR_CONFIG_PATH (Herdr then reads another file) and a
# config that cannot be written are left alone and tried again at the next login. A new file is put
# in place by put_new; Herdr's first-run file is replaced by a whole one. Prints what it did, for
# the log.
herdr_config_once() (
	mark=${XDG_STATE_HOME:-$HOME/.local/state}/dodo/herdr-config
	cfg=${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml
	src=$DODO_DEFAULTS/herdr/config.toml
	[ ! -e "$mark" ] || exit 0
	[ -x /usr/bin/herdr ] || exit 0
	if [ -n "${HERDR_CONFIG_PATH:-}" ]; then
		echo "herdr: HERDR_CONFIG_PATH is set, Herdr reads its config there: left alone"; exit 0
	fi
	[ -r "$src" ] || { echo "herdr: cannot read $src: left alone"; exit 0; }
	part=/usr/share/chamarel/herdr/chamarel-night.toml
	rec='' tmp=''
	trap '[ -z "$rec" ] || rm -f -- "$rec"; [ -z "$tmp" ] || rm -f -- "$tmp"' EXIT
	trap 'exit 1' INT TERM HUP
	# The recommended config whole, ours then Chamarel's, in a file of its own.
	rec=$(mktemp "${TMPDIR:-/tmp}/dodo-herdr.XXXXXX") ||
		{ echo "herdr: cannot make a temporary file in ${TMPDIR:-/tmp}: left alone"; exit 0; }
	user_copy "$src" > "$rec" || { echo "herdr: cannot read $src: left alone"; exit 0; }
	without=
	if [ -r "$part" ] && { echo && user_copy "$part"; } >> "$rec"; then :
	elif user_copy "$src" > "$rec"; then without=", without Chamarel's theme (cannot read $part)"
	else echo "herdr: cannot read $src: left alone"; exit 0
	fi
	if [ -L "$cfg" ]; then put=
	elif [ -f "$cfg" ] && [ "$(cat -- "$cfg" 2>/dev/null)" = 'onboarding = false' ]; then put=first
	elif [ -e "$cfg" ]; then put=
	else put=new
	fi
	if [ -z "$put" ]; then
		said="herdr: $cfg is the user's: left alone"
	elif [ "$put" = new ]; then
		put_new "$cfg" "$rec" || { echo "herdr: cannot write $cfg: left alone"; exit 0; }
		said="herdr: the recommended config written to $cfg$without"
	else
		if ! { tmp=$(mktemp "${cfg%/*}/.config.toml.dodo.XXXXXX") &&
			{ echo 'onboarding = false' && cat -- "$rec"; } > "$tmp" &&
			chmod --reference="$cfg" -- "$tmp" && mv -fT -- "$tmp" "$cfg"; }; then
			echo "herdr: cannot write $cfg: left alone"; exit 0
		fi
		said="herdr: the recommended config added to Herdr's own in $cfg$without"
	fi
	# true, not ":": a redirection that fails on a special builtin ends the shell in dash.
	if ! { mkdir -p "${mark%/*}" && true > "$mark"; }; then
		echo "herdr: cannot write $mark"; exit 0
	fi
	echo "$said"
)

# zsh reads ~/.zshrc, and opens a first-run menu of questions when it finds none of its start files
# (.zshenv, .zprofile, .zshrc, .zlogin). Once, when /usr/bin/zsh is installed and the user has none of
# them (a link counts, even to nothing), the session puts the stub ~/.zshrc of Dodotux
# (/usr/share/dodo/zsh/zshrc-stub): a line that reads the shared settings, which apt keeps up to date,
# and room for the user's own. A marker keeps it from writing again, so a ~/.zshrc deleted later stays
# deleted. ZDOTDIR (zsh then reads its files in another folder) and a home that cannot be written are
# left alone and tried again at the next login. Prints what it did, for the log.
zsh_stub_once() (
	mark=${XDG_STATE_HOME:-$HOME/.local/state}/dodo/zsh-stub
	src=$DODO_DEFAULTS/zsh/zshrc-stub
	[ ! -e "$mark" ] || exit 0
	[ -x /usr/bin/zsh ] || exit 0
	if [ -n "${ZDOTDIR:-}" ]; then
		echo "zsh: ZDOTDIR is set, zsh reads its files there: left alone"; exit 0
	fi
	[ -r "$src" ] || { echo "zsh: cannot read $src: left alone"; exit 0; }
	own=
	for f in .zshenv .zprofile .zshrc .zlogin; do
		if [ -e "$HOME/$f" ] || [ -L "$HOME/$f" ]; then own=$f; break; fi
	done
	if [ -n "$own" ]; then
		said="zsh: $HOME/$own is the user's: left alone"
	else
		put_new "$HOME/.zshrc" "$src" || { echo "zsh: cannot write $HOME/.zshrc: left alone"; exit 0; }
		said="zsh: the Dodotux stub written to $HOME/.zshrc"
	fi
	if ! { mkdir -p "${mark%/*}" && true > "$mark"; }; then
		echo "zsh: cannot write $mark"; exit 0
	fi
	echo "$said"
)
