# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container):
#   - the maintainer scripts pass dash -n;
#   - /etc/os-release names Dodotux Nest (ID=dodotux, ID_LIKE=debian, codename forky), and
#     base-files' file sits diverted at /usr/lib/os-release.debian, still saying Debian;
#   - dpkg's vendor is Dodotux, derived from Debian, and dpkg-buildflags give exactly what they
#     give for Debian (dpkg's vendor hooks follow the Parent chain);
#   - a reinstalled base-files leaves our os-release in place and updates its own diverted copy, and a
#     reinstall from a Russian session (dpkg-divert --list translated) leaves base-files' copy alone;
#   - another package's diversion of os-release makes the install refuse, naming that package,
#     and leaves its diversion and os-release as they were;
#   - GRUB keeps Debian's name, so grub-install keeps EFI/debian as its boot loader id, and a
#     GRUB_DISTRIBUTOR the administrator set stays;
#   - greetd starts with our config, whose greeter command exists, and logs no one in; the session
#     offered is dodo-session's file, which starts /usr/bin/dodo-session;
#     tuigreet, asked what it made of our settings, offers only the Dodotux session (no X
#     sessions, none remembered), keeps F2 (the command an older tuigreet let one type; 0.11.2 has
#     none, which is checked) and F4 off its key line and greets with Dodotux Nest;
#     the greeter runs tuigreet with them, and on a virtual terminal first puts each login colour
#     on the console entry tuigreet's colour names use (how the console shows them: by hand, in a VM);
#   - Firefox ESR opens in compact density by default, and a user's own density wins;
#   - the symbols for the terminal: dodotux-nest recommends fonts-nerd-symbols and diverts its
#     fontconfig rule, so no symbol font is added to a named font that is not installed (Hack, Fira
#     Code), while monospace text, JetBrains Mono and JetBrains Mono NL (the terminal font) have the
#     symbol fonts after their own, weakly bound, and the terminal font draws a sign of every set
#     with a symbol font, and Symbols Nerd Font named by a program has the other sets after it;
#     remove and a downgrade below 0.4.0 give the package its rule back, and an install after the
#     font moves the rule out;
#   - mpv reads our defaults (hardware decoding when it can, at most 90 % of the screen, no
#     keep-open) and ends by itself at the end of a file, and the user's own mpv.conf wins;
#   - zram-generator reads our config (half of the RAM), and a file of the same name in /etc
#     replaces it;
#   - an upgrade leaves dpkg's vendor as the administrator set it, and a first configure without
#     preinst's mark (an unpack cut short) still makes Dodotux the vendor;
#   - remove gives everything back to Debian: os-release, the diversion, the dpkg vendor;
#     and a vendor the administrator chose is left alone on install and on remove;
#   - install and remove draw no warning from dpkg-divert (base-files' file is copied, not moved);
#   - a machine set up with dodobian-desktop, the package of the project's old name, becomes
#     Dodotux Nest when apt installs this one: the old package goes first (they conflict) and gives
#     os-release back, and this one diverts it afresh.
# The package is installed again at the end, so build.sh can go on with its remove and purge.
apt-get install -y -qq --no-install-recommends dpkg-dev grub2-common ca-certificates curl locales >/dev/null

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

fail() { echo "FAIL: $*" >&2; exit 1; }
# The value of KEY in an os-release file, without quotes.
field() { sed -n "s/^$2=//p" "$1" | tr -d '"'; }
# Runs a command that must say nothing about diversions: dpkg-divert warns when a diversion is
# unsafe (an Essential package's file moved away, leaving /etc/os-release dangling for a moment).
quiet() {
	"$@" >"$tmp/quiet.log" 2>&1 || { cat "$tmp/quiet.log" >&2; fail "$*"; }
	if grep -i 'dpkg-divert' "$tmp/quiet.log" >&2; then fail "dpkg-divert warned during: $*"; fi
}
# Our diversion of /usr/lib/os-release, or nothing; a failing dpkg-divert is a failure, not "none".
diversion() {
	d=$(dpkg-divert --list /usr/lib/os-release) || fail "dpkg-divert --list failed"
	printf '%s' "$d"
}
vendor_link() { readlink /etc/dpkg/origins/default || fail "/etc/dpkg/origins/default is not a link"; }
# The state of a package as dpkg has it: "installed", "config-files", "not-installed" or nothing.
state() { dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true; }

echo "maintainer scripts"
for s in preinst postinst postrm; do
	dash -n "/var/lib/dpkg/info/dodotux-nest.$s"
done

echo "os-release"
[ "$(field /etc/os-release ID)" = dodotux ] || fail "ID is $(field /etc/os-release ID)"
[ "$(field /etc/os-release ID_LIKE)" = debian ] || fail "ID_LIKE is $(field /etc/os-release ID_LIKE)"
[ "$(field /etc/os-release VERSION_CODENAME)" = forky ] || fail "no codename forky"
[ "$(field /etc/os-release NAME)" = "Dodotux Nest" ] || fail "NAME is $(field /etc/os-release NAME)"
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' os-release is not at .debian"
d=$(diversion)
case $d in *" by dodotux-nest") ;; *) fail "no diversion by dodotux-nest" ;; esac

echo "dpkg vendor"
[ "$(dpkg-vendor --query Vendor)" = Dodotux ] || fail "vendor is $(dpkg-vendor --query Vendor)"
dpkg-vendor --derives-from Debian || fail "Dodotux does not derive from Debian"
ours=$(dpkg-buildflags 2>/dev/null) || fail "dpkg-buildflags failed"
theirs=$(DEB_VENDOR=Debian dpkg-buildflags 2>/dev/null) || fail "dpkg-buildflags failed for Debian"
[ -n "$ours" ] && [ "$ours" = "$theirs" ] || fail "build flags differ from Debian's"

echo "base-files reinstalled"
rm /usr/lib/os-release.debian
apt-get install -y -qq --reinstall base-files >/dev/null
[ "$(field /etc/os-release ID)" = dodotux ] || fail "base-files overwrote our os-release"
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files did not update its diverted copy"

echo "a reinstall from a Russian session"
# dpkg-divert --list speaks the user's language; preinst must still know its own diversion and leave
# base-files' copy alone.
sed -i 's/^# *ru_RU.UTF-8 UTF-8/ru_RU.UTF-8 UTF-8/' /etc/locale.gen
locale-gen >/dev/null
ru=$(env LANG=ru_RU.UTF-8 dpkg-divert --list /usr/lib/os-release)
case $ru in
*" by dodotux-nest" | "") fail "dpkg-divert does not speak Russian here, so the check below would see nothing" ;;
esac
quiet env LANG=ru_RU.UTF-8 dpkg -i /out/dodotux-nest_*.deb
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "a reinstall from a Russian session overwrote base-files' copy"

echo "grub"
# As grub-efi-amd64's postinst names the boot loader: config_item GRUB_DISTRIBUTOR, lower case,
# first word. The boot loader's postinst makes /etc/default/grub from grub2-common's template;
# without a boot loader in the container, the template stands in for it.
main=/etc/default/grub
[ -e "$main" ] || main=/usr/share/grub/default/grub
[ -e "$main" ] || fail "neither /etc/default/grub nor grub2-common's template to read"
grep -q 'os-release' "$main" || fail "$main no longer reads /etc/os-release: recheck the GRUB drop-in"
grub_id() {
	distributor=$(
		set +u
		for x in "$main" /etc/default/grub.d/*.cfg; do
			# shellcheck disable=SC1090 # the files grub itself reads, in grub's order
			if [ -e "$x" ]; then . "$x" >/dev/null; fi
		done
		printf '%s' "$GRUB_DISTRIBUTOR"
	) || fail "could not read GRUB's settings"
	# shellcheck disable=SC2018,SC2019 # the same tr as grub's postinst, byte for byte
	printf '%s' "$distributor" | tr 'A-Z' 'a-z' | cut -d' ' -f1
}
id=$(grub_id)
[ "$id" = debian ] || fail "grub-install would name the boot loader '$id'"
# An /etc/default/grub kept from before Debian 13 takes the name from lsb_release -i -s, which
# says "Dodotux" on this system.
real_main=$main
main=$tmp/grub-lsb
printf 'GRUB_DISTRIBUTOR=Dodotux\n' > "$main"
id=$(grub_id)
[ "$id" = debian ] || fail "with the name lsb_release gives, grub-install would name the boot loader '$id'"
main=$real_main
# An administrator's own name (here in a file read before ours) stays.
printf 'GRUB_DISTRIBUTOR=Debian2\n' > /etc/default/grub.d/50-local.cfg
id=$(grub_id)
[ "$id" = debian2 ] || fail "our GRUB file replaced the administrator's GRUB_DISTRIBUTOR (got '$id')"
rm /etc/default/grub.d/50-local.cfg

echo "greetd"
conf=/usr/lib/systemd/system/greetd.service.d/dodotux.conf
grep -qx 'ExecStart=/usr/sbin/greetd --config /etc/greetd/dodotux.toml' "$conf" || fail "drop-in"
[ -x /usr/sbin/greetd ] || fail "no /usr/sbin/greetd"
cmd=$(sed -n 's/^command = "\(.*\)"$/\1/p' /etc/greetd/dodotux.toml)
[ -n "$cmd" ] || fail "no greeter command"
for word in $cmd; do
	case $word in
	tuigreet|/*) command -v "$word" >/dev/null || fail "greeter command $word is missing" ;;
	esac
done
if grep -q '^\[initial_session\]' /etc/greetd/dodotux.toml; then fail "the package logs a user in"; fi
# What tuigreet makes of our settings, asked from tuigreet itself (--dump-config). A file it cannot
# parse is dropped for its defaults (here it then fails for want of greetd's socket), but unknown
# keys and misspelled sections are ignored without a word, so the values that matter are checked
# in the dump: only the sessions of our directory (the Dodotux one), no X sessions, no fixed
# command, no remembered session (an older tuigreet kept a command typed after F2 with it), F2 and
# F4 off the key line, our greeting.
# Only stdout is read: a warning on stderr would be a line of the dump (and a "[" ends a section).
tuigreet --config /etc/greetd/dodotux-tuigreet.toml --dump-config >"$tmp/tuigreet.conf" 2>"$tmp/tuigreet.err" ||
	{ cat "$tmp/tuigreet.conf" "$tmp/tuigreet.err" >&2; fail "tuigreet refuses /etc/greetd/dodotux-tuigreet.toml"; }
# dumped KEY = VALUE line, within its [SECTION]
dumped() {
	sed -n "/^\[$1\]\$/,/^\[/p" "$tmp/tuigreet.conf" | grep -qxF "$2"
}
dumped session 'sessions_dirs = ["/usr/share/dodotux-nest/sessions"]' ||
	fail "tuigreet does not take its sessions from /usr/share/dodotux-nest/sessions"
dumped session 'xsessions_dirs = []' || fail "tuigreet offers X sessions"
dumped remember 'session = false' || fail "tuigreet remembers the session"
dumped remember 'user_session = false' || fail "tuigreet remembers each user's session"
# F2, a command typed to run instead of the session, stays off the key line: an older tuigreet
# takes show_command = false; tuigreet 0.11.2 (forky since 11.12) dropped the command with that key.
# Without the setting the program is asked instead, and must answer: its help lists its key options
# (--kb-sessions), none for a command, and its dumped key bindings hold the sessions key and no
# command. What cannot be read fails, it does not count as "no F2".
if ! dumped layout.widgets.status_bar 'show_command = false'; then
	tuigreet --help >"$tmp/tuigreet.help" 2>&1 || fail "tuigreet --help fails: F2 cannot be checked"
	grep -q -e '--kb-sessions' "$tmp/tuigreet.help" || fail "tuigreet --help lists no key options: F2 cannot be checked"
	if grep -q -e '--kb-command' "$tmp/tuigreet.help"; then fail "F2 is on the key line"; fi
	keys=$(sed -n '/^\[keybindings\]$/,/^\[/p' "$tmp/tuigreet.conf")
	printf '%s\n' "$keys" | grep -q '^sessions = ' || fail "tuigreet dumps no key bindings: F2 cannot be checked"
	if printf '%s\n' "$keys" | grep -q '^command = '; then fail "F2 is on the key line"; fi
fi
dumped layout.widgets.status_bar 'show_background = false' || fail "F4 is on the key line"
dumped display 'greeting = "Dodotux Nest"' || fail "the login screen does not greet with Dodotux Nest"
# A command in [session] would run instead of the session chosen ([keybindings] has its own "command").
if sed -n '/^\[session\]$/,/^\[/p' "$tmp/tuigreet.conf" | grep -q '^command = '; then
	fail "tuigreet runs a fixed command, not the session"
fi
sessions=$(ls /usr/share/dodotux-nest/sessions) || fail "no /usr/share/dodotux-nest/sessions"
[ "$sessions" = dodo.desktop ] || fail "the sessions offered are: $sessions"
# The session offered is dodo-session's own file, through our link (its name, Dodotux, is
# dodo-session's to test, and its test does), and it starts our session command.
desktop=/usr/share/dodotux-nest/sessions/dodo.desktop
[ "$(readlink -f "$desktop")" = /usr/share/wayland-sessions/dodo.desktop ] && [ -r "$desktop" ] ||
	fail "$desktop does not lead to dodo-session's /usr/share/wayland-sessions/dodo.desktop"
grep -qx 'Exec=/usr/bin/dodo-session' "$desktop" && [ -x /usr/bin/dodo-session ] ||
	fail "the session offered does not start /usr/bin/dodo-session"
# The greeter, off a virtual terminal, sends no colour escapes and becomes tuigreet with our file
# (a stand-in tuigreet first in PATH prints its arguments).
mkdir "$tmp/bin" "$tmp/vt"
printf '#!/bin/sh\necho "tuigreet $*"\n' >"$tmp/bin/tuigreet"
chmod +x "$tmp/bin/tuigreet"
got=$(PATH="$tmp/bin:$PATH" /usr/libexec/dodotux-nest/greeter </dev/null) || fail "the greeter failed"
[ "$got" = "tuigreet --config /etc/greetd/dodotux-tuigreet.toml" ] || fail "the greeter ran: $got"
# On a virtual terminal (a stand-in tty says /dev/tty1) it first sets the console palette, each
# login role on the entry tuigreet's named colour uses (ESC ] P, the entry, six hex digits without
# "#"): login-bg on 0 (black), login-fg on 7 and F (white, bright white), login-line on 2 (green),
# login-accent on 3 (yellow); then it clears the screen and becomes tuigreet. The roles' values are
# the ones theme.py wrote into the greeter; how the console shows them was seen in a VM.
printf '#!/bin/sh\necho /dev/tty1\n' >"$tmp/vt/tty"
chmod +x "$tmp/vt/tty"
got=$(PATH="$tmp/vt:$tmp/bin:$PATH" /usr/libexec/dodotux-nest/greeter </dev/null) ||
	fail "the greeter failed on a virtual terminal"
# The escapes wanted, entry by entry, from the role values theme.py wrote into the greeter.
want=''
for e in 0:bg 7:fg F:fg 2:line 3:accent; do
	v=$(sed -n "s/^${e#*:}='#\\([0-9A-Fa-f]\\{6\\}\\)'\$/\\1/p" /usr/libexec/dodotux-nest/greeter) ||
		fail "cannot read the greeter"
	[ -n "$v" ] || fail "the greeter holds no colour for ${e#*:}"
	want="$want~]P${e%%:*}$v"
done
want="$want~[H~[2Jtuigreet --config /etc/greetd/dodotux-tuigreet.toml"
seen=$(printf '%s' "$got" | tr '\033' '~')
[ "$seen" = "$want" ] || fail "the greeter's palette escapes: got $seen, want $want"

echo "firefox"
# Debian's Firefox ESR, started headless with a new profile, shows its window in compact density
# (the attribute Firefox sets when it applies it: a new ESR that drops compact fails here), and a
# profile whose user chose the normal density keeps it. Asked over Marionette (firefox-density.py).
apt-get install -y -qq --no-install-recommends firefox-esr python3 >/dev/null
density() { # [USER.JS LINE]
	p=$(mktemp -d "$tmp/profile.XXXXXX")
	[ -z "${1:-}" ] || echo "$1" > "$p/user.js"
	timeout 150 firefox-esr --headless --marionette --remote-allow-system-access -profile "$p" \
		about:blank > "$p.log" 2>&1 &
	ff=$!
	rc=0; timeout 120 python3 -I /pkg/firefox-density.py > "$tmp/density" 2>&1 || rc=$?
	wait "$ff" || true
	[ "$rc" != 124 ] || { cat "$tmp/density" "$p.log" >&2; fail "Firefox did not answer over Marionette within 120 s"; }
	[ "$rc" = 0 ] || { cat "$tmp/density" "$p.log" >&2; fail "could not ask Firefox for its density"; }
	cat "$tmp/density"
}
echo "  $(firefox-esr --version)"
got=$(density)
[ "$got" = "uidensity=compact browser.uidensity=1 browser.compactmode.show=true" ] ||
	fail "a new Firefox profile is not compact: $got"
got=$(density 'user_pref("browser.uidensity", 0);')
[ "$got" = "uidensity=None browser.uidensity=0 browser.compactmode.show=true" ] ||
	fail "the user's own density does not win: $got"

echo "mpv"
# mpv, playing a generated clip of 1 s with no picture or sound out, prints the options in force and
# ends by itself: a file played from a terminal must not wait at its end (keep-open). Its exit status
# is read apart from the pipe.
apt-get install -y -qq --no-install-recommends mpv >/dev/null
# shellcheck disable=SC2016 # ${...} are mpv's property names, expanded by mpv
mpv_opts() { # HOME; the options in $tmp/mpv.out, mpv's exit status in $tmp/mpv.rc
	rc=0
	HOME=$1 timeout 20 mpv --vo=null --ao=null \
		--term-playing-msg='hwdec=${hwdec} keep-open=${keep-open} autofit-larger=${autofit-larger}' \
		'av://lavfi:testsrc=duration=1' >"$tmp/mpv.out" 2>/dev/null || rc=$?
	echo "$rc" >"$tmp/mpv.rc"
	grep '^hwdec=' "$tmp/mpv.out"
}
echo "  $(mpv --version | head -1)"
h=$(mktemp -d "$tmp/home.XXXXXX")
got=$(mpv_opts "$h")
[ "$got" = "hwdec=auto-safe keep-open=no autofit-larger=90%x90%" ] || fail "mpv does not read our defaults: $got"
[ "$(cat "$tmp/mpv.rc")" = 0 ] || fail "mpv does not end by itself at the end of a file: exit $(cat "$tmp/mpv.rc")"
mkdir -p "$h/.config/mpv" && echo 'hwdec=no' > "$h/.config/mpv/mpv.conf"
got=$(mpv_opts "$h")
[ "$got" = "hwdec=no keep-open=no autofit-larger=90%x90%" ] || fail "the user's own mpv.conf does not win: $got"
[ "$(cat "$tmp/mpv.rc")" = 0 ] || fail "mpv with the user's own mpv.conf does not end by itself: exit $(cat "$tmp/mpv.rc")"

echo "zram"
gen=/usr/lib/systemd/system-generators/zram-generator
# Runs the generator into a fresh directory; its report (it prints to stdout) goes to $tmp/zram.log.
zram() {
	rm -rf "$tmp/gen" && mkdir "$tmp/gen"
	ZRAM_GENERATOR_ROOT=/ "$gen" "$tmp/gen" >"$tmp/zram.log" 2>&1 || { cat "$tmp/zram.log" >&2; fail "zram-generator failed"; }
}
zram_mb() {
	mb=$(sed -n 's/.*with \([0-9]*\)MB.*/\1/p' "$tmp/zram.log")
	case $mb in ''|*[!0-9]*) fail "no zram size in the generator's report" ;; esac
	printf '%s' "$mb"
}
zram
grep -qF "Found config file 'dodotux.conf' at '/usr/lib/systemd/zram-generator.conf.d/dodotux.conf'" \
	"$tmp/zram.log" || fail "zram-generator does not read our config"
mem=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
size=$(zram_mb)
# Debian's own default is the smaller of half the RAM and 4096 MB: only above 8 GiB do they differ.
if [ "$mem" -gt 8192 ]; then
	[ $((size * 2 - mem)) -le 2 ] && [ $((mem - size * 2)) -le 2 ] || fail "zram is ${size}MB of ${mem}MB"
else
	echo "skip: zram size not told apart from Debian's default with ${mem} MB of RAM"
fi
# Replaced, not merged: a same-name link to /dev/null drops our file, so Debian's default is back.
mkdir -p /etc/systemd/zram-generator.conf.d
ln -s /dev/null /etc/systemd/zram-generator.conf.d/dodotux.conf
zram
grep -qF "Nulled config file '/etc/systemd/zram-generator.conf.d/dodotux.conf'" "$tmp/zram.log" \
	|| fail "zram-generator does not see the same-name file in /etc"
# The generator still lists our file while scanning; the size tells whether it was used.
if [ "$mem" -gt 8192 ]; then
	[ "$(zram_mb)" != "$size" ] || fail "a same-name file in /etc does not replace ours"
else
	echo "skip: replacement of our zram file not told apart with ${mem} MB of RAM"
fi
rm -r /etc/systemd/zram-generator.conf.d

echo "an upgrade keeps the administrator's vendor"
ln -sfn debian /etc/dpkg/origins/default
quiet dpkg -i /out/dodotux-nest_*.deb
[ "$(vendor_link)" = debian ] || fail "an upgrade made Dodotux the vendor again"
ln -sfn dodotux /etc/dpkg/origins/default

echo "a first configure without preinst's mark"
# An unpack cut short before preinst left its mark is taken up again as an upgrade, which leaves no
# mark; the first configure has no version to configure from, and still makes Dodotux the vendor.
ln -sfn debian /etc/dpkg/origins/default
sh /var/lib/dpkg/info/dodotux-nest.postinst configure "" >/dev/null || fail "postinst configure failed"
[ "$(vendor_link)" = dodotux ] || fail "a first configure without preinst's mark left the vendor $(vendor_link)"

echo "remove"
quiet apt-get remove -y -qq dodotux-nest
[ "$(field /etc/os-release ID)" = debian ] || fail "os-release is not Debian's after remove"
[ ! -e /usr/lib/os-release.debian ] || fail "/usr/lib/os-release.debian is left"
left=$(diversion)
[ -z "$left" ] || fail "the diversion is left"
[ "$(vendor_link)" = debian ] || fail "dpkg vendor is not Debian after remove"

echo "a vendor chosen by the administrator"
printf 'Vendor: Local\nParent: Debian\n' > /etc/dpkg/origins/local
ln -sfn local /etc/dpkg/origins/default
quiet dpkg -i /out/dodotux-nest_*.deb
[ "$(vendor_link)" = local ] || fail "install replaced the administrator's vendor"
quiet apt-get remove -y -qq dodotux-nest
[ "$(vendor_link)" = local ] || fail "remove replaced the administrator's vendor"
ln -sfn debian /etc/dpkg/origins/default
rm /etc/dpkg/origins/local
dpkg --purge dodotux-nest >/dev/null 2>&1

echo "another package's diversion of os-release"
dpkg-divert --package someone-else --add --no-rename --divert /usr/lib/os-release.other /usr/lib/os-release >/dev/null
cp -p /usr/lib/os-release "$tmp/os-release.before"
# dpkg itself would not put our file over another package's diversion; preinst says why, first.
dpkg -i /out/dodotux-nest_*.deb >"$tmp/foreign.log" 2>&1 || true
grep -q 'diverted by someone-else' "$tmp/foreign.log" || fail "the refusal does not name the package that diverts os-release"
[ "$(dpkg-divert --listpackage /usr/lib/os-release)" = someone-else ] || fail "the refused install touched the other package's diversion"
cmp -s /usr/lib/os-release "$tmp/os-release.before" || fail "the refused install changed os-release"
[ ! -e /usr/lib/os-release.debian ] || fail "the refused install left a copy of os-release"
case $(state dodotux-nest) in
"" | not-installed) ;;
*) fail "the refused install left dodotux-nest $(state dodotux-nest), not cleanly out" ;;
esac
dpkg-divert --package someone-else --remove --no-rename --divert /usr/lib/os-release.other /usr/lib/os-release >/dev/null
dpkg --purge dodotux-nest >/dev/null 2>&1 || true

# The symbols for the terminal. fonts-nerd-symbols (recommended, installed here with its own
# recommends, as apt does) brings a fontconfig rule that hands any missing font of hundreds it names
# to the symbol fonts; Nest diverts it and gives the symbol fonts to monospace text and JetBrains
# Mono only. What a rule does is asked of fontconfig itself (fc-pattern -c: the families it adds to a
# pattern, and how strongly), not of the fonts it then picks: with as many fonts as here, a missing
# rule hardly changes which font draws a sign. A character is drawn with the first font fontconfig
# sorts for the pattern that has it, as pango picks one.
echo "the symbols for the terminal"
# The file of the first font sorted for PATTERN ($1) that has the code point $2 (hex); empty: none.
first_with() {
	fc-list -f '%{file}\n' ":charset=$2" >"$tmp/has" || fail "fc-list cannot list the fonts with U+$2"
	fc-match -s -f '%{file}\n' "$1" >"$tmp/sorted" || fail "fc-match cannot sort the fonts for $1"
	[ -s "$tmp/sorted" ] || fail "fc-match sorts no font for $1"
	awk 'NR == FNR { has[$0] = 1; next } ($0 in has) { print; exit }' "$tmp/has" "$tmp/sorted"
}
# Whether a font file is one of the symbol fonts.
symbol_font() {
	case $1 in
	/usr/share/fonts/truetype/nerd-fonts-symbols/* | /usr/share/fonts/opentype/font-awesome/* | \
	/usr/share/fonts/truetype/font-awesome/* | \
	/usr/share/fonts/truetype/materialdesignicons-webfont/* | /usr/share/fonts/truetype/codicons/*)
		return 0 ;;
	esac
	return 1
}
nfail=0
# LABEL, then "yes" or what was found instead.
ncheck() { if [ "$2" = yes ]; then echo "ok   $1"; else echo "FAIL $1: $2"; nfail=1; fi; }
# How fontconfig's rules add Symbols Nerd Font to PATTERN ($1): "s" (strong), "w" (weak) or nothing.
symbols_binding() {
	p=$(fc-pattern -c "$1" family) || fail "fc-pattern cannot apply the rules to $1"
	printf '%s\n' "$p" | grep -o '"Symbols Nerd Font"([sw])' | head -n 1 | sed 's/.*(\(.\))$/\1/'
}
# No symbol font is added to families that are not installed (Hack, Fira Code): their text goes to
# the text fonts that stand in for a missing one.
missing_named_fonts() {
	for fam in Hack "Fira Code"; do
		b=$(symbols_binding "$fam") || exit 1
		[ -z "$b" ] || { echo "the rules add Symbols Nerd Font to $fam ($b)"; return; }
	done
	echo yes
}
# The other symbol sets come after Symbols Nerd Font and its Mono, weakly bound, when a program names
# them itself (FontAwesome stands for them: the sets go in one edit).
other_sets() {
	for fam in "Symbols Nerd Font" "Symbols Nerd Font Mono"; do
		p=$(fc-pattern -c "$fam" family) || fail "fc-pattern cannot apply the rules to $fam"
		case $p in *'"FontAwesome"(w)'*) ;; *) echo "no FontAwesome after $fam, weakly bound"; return ;; esac
	done
	echo yes
}
# The symbol fonts come after PATTERN's own families, weakly bound.
symbols_after() {
	b=$(symbols_binding "$1") || exit 1
	case $b in w) echo yes ;; "") echo "no rule adds Symbols Nerd Font" ;; *) echo "Symbols Nerd Font is bound $b" ;; esac
}

recs=$(dpkg-deb -f /out/dodotux-nest_*.deb Recommends) || fail "cannot read dodotux-nest's recommends"
case ", $recs," in
*", fonts-nerd-symbols,"*) ncheck "dodotux-nest recommends fonts-nerd-symbols" yes ;;
*) ncheck "dodotux-nest recommends fonts-nerd-symbols" "it recommends: $recs" ;;
esac

quiet dpkg -i /out/dodotux-nest_*.deb
rc=0
apt-get install -y -qq fontconfig fonts-nerd-symbols >"$tmp/fonts.log" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || { tail -n 20 "$tmp/fonts.log" >&2; fail "apt-get could not install fonts-nerd-symbols (exit $rc)"; }
r=$(missing_named_fonts) || exit 1
ncheck "text in a missing named font stays with a text font" "$r"
r=$(symbols_after monospace) || exit 1
ncheck "monospace text has the symbol fonts after its own" "$r"
r=$(symbols_after "JetBrains Mono") || exit 1
ncheck "JetBrains Mono has the symbol fonts after its own" "$r"
r=$(symbols_after "JetBrains Mono NL:medium") || exit 1
ncheck "JetBrains Mono NL, the terminal font, has the symbol fonts after its own" "$r"
r=$(other_sets) || exit 1
ncheck "Symbols Nerd Font, named by a program, has the other symbol sets after it" "$r"
bad=""
# Devicons, Seti, Font Awesome, Material Design, Codicons: the sets the package and its recommends bring.
for cp in e702 e5ff f07b f0214 ea60; do
	f=$(first_with "JetBrains Mono NL:medium" "$cp") || exit 1
	symbol_font "$f" || bad="$bad U+$cp:${f:-none}"
done
ncheck "the terminal font draws a sign of every symbol set" "${bad:-yes}"

quiet apt-get remove -y -qq dodotux-nest
b=$(symbols_binding Hack) || exit 1
if [ "$b" = s ]; then
	ncheck "remove gives fonts-nerd-symbols its own rule back" yes
else
	ncheck "remove gives fonts-nerd-symbols its own rule back" "Hack gets Symbols Nerd Font bound '${b}', not strongly"
fi
# The font was there first: install moves its rule out.
quiet dpkg -i /out/dodotux-nest_*.deb
r=$(missing_named_fonts) || exit 1
ncheck "install moves out the rule of a font installed before it" "$r"
# A downgrade to a version before 0.4.0: this version's postrm hears "upgrade <that version>".
sh /var/lib/dpkg/info/dodotux-nest.postrm upgrade 0.3.0 >/dev/null || fail "postrm upgrade 0.3.0 failed"
b=$(symbols_binding Hack) || exit 1
if [ "$b" = s ] && [ -z "$(dpkg-divert --listpackage /etc/fonts/conf.d/10-nerd-font-symbols.conf)" ]; then
	ncheck "a downgrade below 0.4.0 gives fonts-nerd-symbols its own rule back" yes
else
	ncheck "a downgrade below 0.4.0 gives fonts-nerd-symbols its own rule back" "Hack gets Symbols Nerd Font bound '${b}', the diversion stays"
fi
quiet dpkg -i /out/dodotux-nest_*.deb
quiet apt-get remove -y -qq dodotux-nest
dpkg --purge dodotux-nest >/dev/null 2>&1 || true
[ "$nfail" -eq 0 ] || exit 1

# The package of the old name, as the archive published it: the machine before the rename.
echo "a machine with dodobian-desktop: fetch the package of the old name"
old=$tmp/dodobian-desktop_0.1.1_all.deb
sum=856a55e15b269102c63ec5e66d99666e2c8e799b4a4a553748a1395800d01625
got=
for host in apt.dodotux.org apt.dodobian.org; do
	if curl -fsSL --proto '=https' --max-time 120 -o "$old" \
		"https://$host/pool/main/d/dodobian-desktop/dodobian-desktop_0.1.1_all.deb" 2>>"$tmp/fetch.log"; then got=$host; break; fi
done
[ -n "$got" ] || { cat "$tmp/fetch.log" >&2; fail "could not fetch dodobian-desktop 0.1.1 from the archive"; }
echo "$sum  $old" | sha256sum -c --quiet - || fail "dodobian-desktop 0.1.1 from $got is not the published package"

# dodobian-desktop 0.1.1 on Debian.
old_machine() {
	quiet dpkg -i "$old"
	[ "$(field /etc/os-release ID)" = dodobian ] || fail "the old package did not set the machine up (ID)"
	d=$(diversion)
	case $d in *" by dodobian-desktop") ;; *) fail "the old package did not divert os-release" ;; esac
	[ "$(vendor_link)" = dodobian ] || fail "the old package did not become the vendor"
}

echo "dodotux-nest takes the place of dodobian-desktop"
# The packages dodobian-desktop 0.1.1 depends on, as empty stand-ins: what they install is not
# what is tested here.
for stub in dodo-desktop:0.1.1 dodobian-archive-keyring:0.1.0; do
	n=${stub%%:*}
	mkdir -p "$tmp/$n/DEBIAN"
	printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: test <t@t>\nDescription: stand-in\n' \
		"$n" "${stub#*:}" > "$tmp/$n/DEBIAN/control"
	dpkg-deb -b "$tmp/$n" "$tmp/$n.deb" >/dev/null
	quiet dpkg -i "$tmp/$n.deb"
done
old_machine
# As apt does it on a machine of the old name: the old package is removed for the new one.
quiet apt-get install -y -qq /out/dodotux-nest_*.deb
[ "$(state dodobian-desktop)" != installed ] || fail "dodobian-desktop is still installed next to dodotux-nest"
[ "$(field /etc/os-release ID)" = dodotux ] || fail "ID is $(field /etc/os-release ID) after dodotux-nest took dodobian-desktop's place"
d=$(diversion)
case $d in *" by dodotux-nest") ;; *) fail "the diversion is not dodotux-nest's after it took the old package's place: $d" ;; esac
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' copy is not Debian's after dodotux-nest took the old package's place"
[ "$(vendor_link)" = dodotux ] || fail "the vendor link is $(vendor_link) after dodotux-nest took the old package's place"
dpkg --purge dodobian-desktop dodo-desktop dodobian-archive-keyring >/dev/null 2>&1
echo "ok"
