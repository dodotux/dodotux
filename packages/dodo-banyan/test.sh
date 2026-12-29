# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the dodo-banyan package: run by packages/build.sh in the install-test container after it is
# installed, without what it recommends.
#   1. With nothing installed but the package and what it depends on, banyan starts and names the
#      package's version, the package holds the files listed here and no other (a default of its own for a
#      desktop, or a service that stays, would be one), and it stands in no relation that would put another
#      one aside or in its place. Then, in a session with no display of its own, Space
#      shows a picture and a sound, by the D-Bus service the package installs: what plays most sounds is
#      only recommended, and without it the preview window goes on.
#   2. The tests of the release that packaging, or the libraries of the day, can break, on what is
#      installed. One at a time: they press keys and wait for the screen, and docker gives /dev/shm 64 MB.
#      All of the release's tests ran in its own CI before it was made.
#   3. Debian's Thunar installs beside it: both stay, each with the files its package gave it, and every
#      type of file opens in what it opens in without this package, folders in Thunar. Then this package is
#      removed beside it: Thunar is as it was, and nothing of Banyan is left. It is installed again at the
#      end, since packages/build.sh removes and purges it next.
# Thunar, or a tool of the tests, that cannot be had (the mirror, or Debian's own trouble) is no fault of
# this package.
# Not tested: a thumbnail made in the sandbox (bwrap), which docker does not let a container make.
# Exit 0 when every check passes, 1 when one does not, 2 when it could not test.
export DEBIAN_FRONTEND=noninteractive
die() { echo "test: $*" >&2; exit 2; }
result=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; result=1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected '$2', got '$3'"; fi; }
tmp=$(mktemp -d) || die "cannot make a temporary directory"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

# The one file of build/dodo-banyan that a pattern names.
one() { [ "$#" = 1 ] && [ -f "$1" ] || die "not one file in /out, but: $*"; printf '%s\n' "$1"; }
orig=$(one /out/dodo-banyan_*.orig.tar.gz) || exit 2
dsc=$(one /out/dodo-banyan_*.dsc) || exit 2
deb=$(one /out/dodo-banyan_*.deb) || exit 2
src=$tmp/src
mkdir "$src" || die "cannot make $src"
tar -xzf "$orig" -C "$src" --strip-components=1 || die "could not unpack $orig"
# <package>...: installed without what they recommend, or could not test.
get() { apt-get install -y -qq --no-install-recommends "$@" >"$tmp/apt" 2>&1 || { tail -n 15 "$tmp/apt" >&2; die "could not install: $*"; }; }
# <package>: ii when it is installed. dpkg knows as "un" one that is only named by another: that is nothing.
state() { dpkg-query -W -f '${db:Status-Abbrev}' "$1" 2>/dev/null | tr -d ' ' | sed 's/^un$//' || true; }

echo "--- the package alone"
version=$(dpkg-query -W -f '${Version}' dodo-banyan) || die "no version of dodo-banyan"
says=$(banyan --version 2>&1) && rc=0 || rc=$?
check "banyan starts and names the package's version" "0 banyan ${version%-*}" "$rc $says"
relations=$(dpkg-query -W -f '${Conflicts}${Breaks}${Replaces}${Provides}' dodo-banyan) || die "cannot read the fields of dodo-banyan"
check "the package conflicts with, breaks, replaces and provides nothing" "" "$relations"
# A new file of a release is looked at once, here.
sort >"$tmp/should" <<'FILES'
/usr/bin/banyan
/usr/libexec/banyan-preview
/usr/libexec/banyan-thumbnailer
/usr/share/applications/org.dodotux.Banyan.desktop
/usr/share/applications/org.dodotux.Preview.desktop
/usr/share/dbus-1/interfaces/org.dodotux.Preview1.xml
/usr/share/dbus-1/services/org.dodotux.Preview.service
/usr/share/doc/dodo-banyan/README.md
/usr/share/doc/dodo-banyan/changelog.Debian.gz
/usr/share/doc/dodo-banyan/changelog.gz
/usr/share/doc/dodo-banyan/copyright
/usr/share/doc/dodo-banyan/interface.md.gz
/usr/share/glib-2.0/schemas/org.dodotux.banyan.gschema.xml
/usr/share/icons/hicolor/scalable/apps/org.dodotux.Banyan.svg
/usr/share/icons/hicolor/symbolic/apps/org.dodotux.Banyan-symbolic.svg
/usr/share/thumbnailers/banyan.thumbnailer
FILES
dpkg-query -L dodo-banyan >"$tmp/files" || die "cannot list the files of dodo-banyan"
while read -r f; do if [ ! -d "$f" ]; then echo "$f"; fi; done <"$tmp/files" | sort >"$tmp/holds"
check "the package holds the files it should and no other" "" "$(diff "$tmp/should" "$tmp/holds" | sed -n 's/^< /missing: /p; s/^> /not listed: /p')"

get labwc wtype wlrctl wlr-randr dbus-daemon libglib2.0-bin libjpeg-turbo-progs
[ -z "$(state gstreamer1.0-plugins-good)" ] || die "gstreamer1.0-plugins-good is installed: nothing says what happens without it"

printf 'P3 2 2 255  255 0 0  0 255 0  0 0 255  255 255 255\n' | cjpeg >"$tmp/a.jpg" || die "could not make a JPEG file"
# As a program that goes by the .thumbnailer files does it: the type and the command are those named there.
named() { sed -n "s/^$1=//p" /usr/share/thumbnailers/banyan.thumbnailer; }
command=$(named Exec | sed "s|%i|$tmp/a.jpg|; s|%o|$tmp/a.png|; s|%s|128|")
# shellcheck disable=SC2086 # the command and its arguments, split on purpose
[ -x "$(named TryExec)" ] && $command >"$tmp/thumb" 2>&1 && rc=0 || rc=$?
check "the thumbnailer the package names makes a PNG file of a JPEG file" "image/jpeg; 0 PNG" \
	"$(named MimeType) $rc $(head -c 4 "$tmp/a.png" 2>/dev/null | tail -c 3)"

# A session of the release's tests (tests/session.sh), but with the preview window the package installs, started
# by the session bus as on a desktop. The bus is there before the compositor, so it is told of the display;
# what the window says goes where labwc's words go.
(
	# shellcheck disable=SC2034 # read by tests/session.sh
	work=$tmp/alone here=$src/tests bin=/usr/bin/banyan me=test.sh
	mkdir -p "$work/home/p" || die "cannot make $work"
	cp "$tmp/a.jpg" "$work/home/p/a.jpg"
	# A second of nothing in a WAV file: 8000 samples of 8 bits.
	{ printf 'RIFF\144\037\000\000WAVEfmt \020\000\000\000\001\000\001\000\100\037\000\000\100\037\000\000\001\000\010\000data\100\037\000\000'
		head -c 8000 /dev/zero | tr '\000' '\200'; } >"$work/home/p/b.wav"
	cat >"$work/session.sh" <<'SESSION'
set -u
. "$here/steps.sh"
# The first frame may be drawn without a graphics card: seconds, on a slow machine.
patience=300
dbus-update-activation-environment WAYLAND_DISPLAY G_MESSAGES_DEBUG=banyan
tail -n +1 -F "$w/labwc.log" 2>/dev/null | grep --line-buffered banyan-preview >>"$w/out" &
words=$!
gsettings set org.dodotux.banyan sidebar false
gsettings set org.dodotux.banyan view list
start "$bin" "$w/home/p/a.jpg"
expect "alone: banyan opens a folder with the file selected" "selected 'a.jpg'"
sleep 0.5; from_here; key space
expect "alone: Space shows a picture" "picture of 'a.jpg'" "preview mapped"
window=$("$here/preview-pid.sh")
sleep 0.5; from_here; key Down
expect "alone: a sound has the window too, played or not" "of 'b.wav'"
sleep 2
[ -n "$window" ] && [ "$("$here/preview-pid.sh")" = "$window" ] || fail "alone: and the window is still there: it was process '$window'"
echo "PASS alone: and the window is still there" >>"$w/results"
key Escape
kill "$words"
finish 1
SESSION
	. "$src/tests/session.sh"
	need_session
	run_session 120 "$work/session.sh" || true
	report_steps
	cp "$work/out" "$work/labwc.log" /test-out/ 2>/dev/null || true
	exit "$result"
) && rc=0 || rc=$?
case $rc in 0) ;; 1) result=1 ;; *) die "the session of the test could not run (exit $rc)" ;; esac

echo "--- the tests of the release"
get gstreamer1.0-plugins-good desktop-file-utils shared-mime-info adwaita-icon-theme build-essential
apt-get build-dep -y -qq --no-install-recommends "$dsc" >"$tmp/apt" 2>&1 || { tail -n 15 "$tmp/apt" >&2; die "could not install what dodo-banyan is built with"; }
# The programs the tests use; nothing of what is tested is taken from here.
b=$tmp/build
{ meson setup "$b" "$src" -Dpreview=enabled -Djpeg-thumbnailer=enabled &&
	meson compile -C "$b" new-png pointer ask-preview odd-files slow-disk; } >"$tmp/meson" 2>&1 ||
	{ tail -n 15 "$tmp/meson" >&2; die "could not build the programs of the tests"; }
t=$b/tests preview=/usr/libexec/banyan-preview
# <test> <argument>...: a test of the release on the installed program, by its exit code.
release() {
	name=$1; shift
	sh "$src/tests/$name.sh" "$@" >"$tmp/$name.log" 2>&1 && rc=0 || rc=$?
	sed 's/^/     | /' "$tmp/$name.log"
	# 2 and 77: it could not test, or skipped itself.
	case $rc in 2 | 77) die "the release's test $name.sh did not test (exit $rc)" ;; esac
	check "the release's test $name.sh" 0 "$rc"
}
release installed /usr/bin/banyan
release cli /usr/bin/banyan
release window /usr/bin/banyan
release browse /usr/bin/banyan
release preview /usr/bin/banyan "$t/new-png"
release space /usr/bin/banyan "$preview" "$t/new-png" "$t/pointer"
release shown "$preview" "$t/ask-preview" "$t/new-png" "$t/pointer" "$t/odd-files" "$t/libslow-disk.so"

echo "--- beside Debian's Thunar"
apt-get install -y -qq --no-install-recommends --download-only thunar >"$tmp/apt" 2>&1 ||
	{ tail -n 15 "$tmp/apt" >&2; die "Debian's Thunar could not be fetched: nothing was tested beside it"; }
apt-get install -y -qq --no-install-recommends thunar >"$tmp/apt" 2>&1 && rc=0 || rc=$?
[ "$rc" = 0 ] || tail -n 15 "$tmp/apt"
check "Thunar installs and dodo-banyan stays" "0 ii ii" "$rc $(state thunar) $(state dodo-banyan)"
# Without both there is nothing to go on with.
[ "$(state thunar) $(state dodo-banyan)" = "ii ii" ] || exit 1
check "each has its files as its package holds them" "" "$(dpkg --verify thunar thunar-data dodo-banyan 2>&1)"
# <file>: what opens each type of file, as GIO says for a user who chose nothing. It passes over an entry whose
# program is not in PATH, so banyan has to be there while it is asked (--version, above).
defaults() {
	mkdir -p "$tmp/nobody"
	while read -r type; do
		printf '%s ' "$type"
		env -i PATH="$PATH" HOME="$tmp/nobody" LC_ALL=C gio mime "$type" 2>&1 | sed -n 1p
	done </usr/share/mime/types >"$1"
	[ "$(wc -l <"$1")" -gt 500 ] || die "only $(wc -l <"$1") types of files were asked for"
}
folders() { sed -n 's/^inode\/directory .*: //p' "$1"; }
# The packages that start a program for "Show in folder"; Thunar's file is in its thunar-data.
show_in_folder() { grep -lx 'Name=org.freedesktop.FileManager1' /usr/share/dbus-1/services/* | xargs -r dpkg -S 2>&1 | sed 's/:.*//; s/^thunar-data$/thunar/' | tr '\n' ' '; }
defaults "$tmp/with"
check "folders open in Thunar" thunar.desktop "$(folders "$tmp/with")"
check "\"Show in folder\" is Thunar's alone" "thunar " "$(show_in_folder)"

echo "--- removed beside Thunar"
apt-get remove -y -qq dodo-banyan >"$tmp/apt" 2>&1 && rc=0 || rc=$?
[ "$rc" = 0 ] || tail -n 15 "$tmp/apt"
check "dodo-banyan is removed and Thunar stays" "0 ii" "$rc $(state thunar)$(state dodo-banyan)"
check "Thunar has its files as its package holds them" "" "$(dpkg --verify thunar thunar-data 2>&1)"
defaults "$tmp/without"
check "every type of file opens in what it opens in without dodo-banyan" "" "$(diff "$tmp/without" "$tmp/with" | head -n 6)"
# /tmp is the tests', whose directories are called banyan-... too.
left=$(while read -r f; do if [ -e "$f" ] && [ ! -d "$f" ]; then echo "$f"; fi; done <"$tmp/files"
	find / -xdev \( -path /proc -o -path /sys -o -path /out -o -path /tmp -o -path "$tmp" -o -path /test-out \) -prune -o \
		\( -iname '*banyan*' -o -name 'org.dodotux.*' \) -print 2>/dev/null | sed '/^\/var\//d')
check "no file of Banyan is left" "" "$left"
check "nor are its settings" "" "$(gsettings list-schemas 2>/dev/null | grep dodotux || true)"
check "nor its name among the programs" "" "$(grep -rl -e org.dodotux -e banyan /usr/share/applications 2>/dev/null || true)"
apt-get install -y -qq --no-install-recommends "$deb" >"$tmp/apt" 2>&1 && rc=0 || rc=$?
[ "$rc" = 0 ] || tail -n 15 "$tmp/apt"
check "and it installs again" "0 ii" "$rc $(state dodo-banyan)"
exit "$result"
