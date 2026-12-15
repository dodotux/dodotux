#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# themes.sh OUTDIR : build the Chamarel theme directories listed in themes.list into OUTDIR, from
# the layers brand/tools/theme.py generated (gtk/apps-*.css, gtk/shell-*.css, labwc/frames-*,
# labwc/shell-*). Run from this package's directory (meson install does); writes only under OUTDIR.
# The themes are built in a scratch directory and copied into OUTDIR only when every one is whole:
# a run that fails leaves OUTDIR as it was.
set -eu

out=${1:?usage: themes.sh OUTDIR}
base=/usr/share/themes
tmp=$(mktemp -d "${TMPDIR:-/tmp}/chamarel-themes.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

n=0
while read -r theme apps shell; do
	case $theme in '#'* | '') continue ;; esac
	n=$((n + 1))
	case $apps in light) adw='adw-gtk3' ;; night) adw='adw-gtk3-dark' ;; *) echo "themes.list: $theme: apps is $apps" >&2; exit 1 ;; esac
	case $shell in light | night) ;; *) echo "themes.list: $theme: shell is $shell" >&2; exit 1 ;; esac
	d=$tmp/$theme
	mkdir -p "$d/gtk-3.0" "$d/gtk-4.0" "$d/labwc"

	cat > "$d/index.theme" <<-THEME
	[Desktop Entry]
	Type=X-GNOME-Metatheme
	Name=$theme
	Comment=The Dodo desktop theme: $apps applications, $shell panels and menus
	Encoding=UTF-8

	[X-GNOME-Metatheme]
	GtkTheme=$theme
	THEME

	cp "gtk/apps-$apps.css" "$d/gtk-3.0/apps.css"
	cp "gtk/shell-$shell.css" "$d/gtk-3.0/shell.css"
	# Title bars of 32 px, GTK 3 only (no colours, the same in every theme)
	cp gtk/titlebars.css "$d/gtk-3.0/titlebars.css"
	printf '@import url("file://%s/%s/gtk-3.0/gtk.css");\n@import url("apps.css");\n@import url("shell.css");\n@import url("titlebars.css");\n' \
		"$base" "$adw" > "$d/gtk-3.0/gtk.css"
	# GTK 4 has no panel of ours, so only the applications' colours, and the accent taken back
	# from adw-gtk3's tweaks (GTK 4 only, no colours: the same in every theme).
	cp "gtk/apps-$apps.css" "$d/gtk-4.0/apps.css"
	cp gtk/gtk4.css "$d/gtk-4.0/gtk4.css"
	# Title bars of 32 px, GTK 4 too (no colours, the same in every theme)
	cp gtk/titlebars4.css "$d/gtk-4.0/titlebars.css"
	printf '@import url("file://%s/%s/gtk-4.0/gtk.css");\n@import url("apps.css");\n@import url("gtk4.css");\n@import url("titlebars.css");\n' \
		"$base" "$adw" > "$d/gtk-4.0/gtk.css"

	cat "labwc/frames-$apps" "labwc/shell-$shell" > "$d/labwc/themerc"
	# The title-bar buttons: one generated file holds them all, each after an "@file NAME" line.
	awk -v dir="$d/labwc" '
		/^@file / { f = $2; if (f !~ /^[a-z_-]+\.svg$/) { print "buttons: bad name " f > "/dev/stderr"; exit 1 }; f = dir "/" f; next }
		f != "" { print > f }
	' "labwc/buttons-$apps"
done < themes.list
[ "$n" -gt 0 ] || { echo "themes.sh: no theme in themes.list" >&2; exit 1; }
mkdir -p "$out"
cp -R "$tmp/." "$out/"
