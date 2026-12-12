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

# Midnight Commander takes dodo-theme's chamarel skin, in the terminal's own colours, once: at the
# first Dodo login the user's mc ini gets skin=chamarel in its [Midnight-Commander] section when it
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

# Herdr from our archive is updated through apt, while its own update check offers "herdr update",
# which cannot replace the file the package owns. Once, when /usr/bin/herdr is installed, the session
# writes a config that turns the check off where the user has none, and a marker keeps it from
# writing again, so a config deleted later stays deleted. Herdr's own first run writes a config of
# one line, "onboarding = false" (its setup done): such a file is completed with the check, its mode
# kept. Anything else at that path (a file, a link, even to nothing) is the user's: marked and never
# touched. HERDR_CONFIG_PATH (Herdr then reads another file) and a config that cannot be written are
# left alone and tried again at the next login. The file is put in place from a temporary one beside
# it, so it appears whole or not at all: a new one is linked, never over a file or into a folder that
# came meanwhile; Herdr's first-run file is replaced. Prints what it did, for the log.
herdr_config_once() (
	mark=${XDG_STATE_HOME:-$HOME/.local/state}/dodo/herdr-config
	cfg=${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml
	[ ! -e "$mark" ] || exit 0
	[ -x /usr/bin/herdr ] || exit 0
	if [ -n "${HERDR_CONFIG_PATH:-}" ]; then
		echo "herdr: HERDR_CONFIG_PATH is set, Herdr reads its config there: left alone"; exit 0
	fi
	body='[update]\nversion_check = false\n'
	if [ -L "$cfg" ]; then put=
	elif [ -f "$cfg" ] && [ "$(cat -- "$cfg" 2>/dev/null)" = 'onboarding = false' ]; then
		put=first body="onboarding = false\\n$body"
	elif [ -e "$cfg" ]; then put=
	else put=new
	fi
	if [ -z "$put" ]; then
		said="herdr: $cfg is the user's: left alone"
	else
		tmp=
		trap '[ -z "$tmp" ] || rm -f -- "$tmp"' EXIT
		trap 'exit 1' INT TERM HUP
		if ! { mkdir -p "${cfg%/*}" && tmp=$(mktemp "${cfg%/*}/.config.toml.dodo.XXXXXX") &&
			printf '%b' "$body" > "$tmp" && {
				if [ "$put" = first ]; then chmod --reference="$cfg" -- "$tmp" && mv -fT -- "$tmp" "$cfg"
				else ln -T -- "$tmp" "$cfg"
				fi
			}; }; then
			echo "herdr: cannot write $cfg: left alone"; exit 0
		fi
		said="herdr: its update check turned off in $cfg"
	fi
	# true, not ":": a redirection that fails on a special builtin ends the shell in dash.
	if ! { mkdir -p "${mark%/*}" && true > "$mark"; }; then
		echo "herdr: cannot write $mark"; exit 0
	fi
	echo "$said"
)
