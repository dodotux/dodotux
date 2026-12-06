# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodobian authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container):
#   - the maintainer scripts pass dash -n;
#   - /etc/os-release names Dodotux Nest (ID=dodotux, ID_LIKE=debian, codename forky), and
#     base-files' file sits diverted at /usr/lib/os-release.debian, still saying Debian;
#   - dpkg's vendor is Dodotux, derived from Debian, and dpkg-buildflags give exactly what they
#     give for Debian (dpkg's vendor hooks follow the Parent chain);
#   - a reinstalled base-files leaves our os-release in place and updates its own diverted copy;
#   - GRUB keeps Debian's name, so grub-install keeps EFI/debian as its boot loader id, and a
#     GRUB_DISTRIBUTOR the administrator set stays;
#   - greetd starts with our config, whose greeter and session commands exist, and logs no one in;
#   - Firefox ESR opens in compact density by default, and a user's own density wins;
#   - zram-generator reads our config (half of the RAM), and a file of the same name in /etc
#     replaces it;
#   - an upgrade leaves dpkg's vendor as the administrator set it;
#   - remove gives everything back to Debian: os-release, the diversion, the dpkg vendor;
#     and a vendor the administrator chose is left alone on install and on remove;
#   - install and remove draw no warning from dpkg-divert (base-files' file is copied, not moved);
#   - a machine set up with dodobian-desktop, the package this one replaces, becomes Dodotux Nest
#     on upgrade: the diversion and the vendor are handed over, what the administrator changed is
#     kept under the new names, nothing of the old name is left, and remove still gives Debian back;
#   - an install aborted on such a machine leaves dodobian-desktop as it was, and an aborted
#     upgrade of dodobian-desktop to its transitional version leaves base-files' os-release in place.
# The package is installed again at the end, so build.sh can go on with its remove and purge.
apt-get install -y -qq --no-install-recommends dpkg-dev grub2-common ca-certificates curl >/dev/null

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
	dash -n "/var/lib/dpkg/info/dodobian-desktop.$s"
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

echo "remove"
quiet apt-get remove -y -qq dodotux-nest
[ "$(field /etc/os-release ID)" = debian ] || fail "os-release is not Debian's after remove"
[ ! -e /usr/lib/os-release.debian ] || fail "/usr/lib/os-release.debian is left"
left=$(diversion)
[ -z "$left" ] || fail "the diversion is left"
[ "$(vendor_link)" = debian ] || fail "dpkg vendor is not Debian after remove"
[ "$(state dodobian-desktop)" != installed ] || fail "the transitional dodobian-desktop outlived dodotux-nest"

echo "a vendor chosen by the administrator"
printf 'Vendor: Local\nParent: Debian\n' > /etc/dpkg/origins/local
ln -sfn local /etc/dpkg/origins/default
quiet dpkg -i /out/dodotux-nest_*.deb
[ "$(vendor_link)" = local ] || fail "install replaced the administrator's vendor"
quiet apt-get remove -y -qq dodotux-nest
[ "$(vendor_link)" = local ] || fail "remove replaced the administrator's vendor"
ln -sfn debian /etc/dpkg/origins/default
rm /etc/dpkg/origins/local
dpkg --purge dodotux-nest dodobian-desktop >/dev/null 2>&1

# The package this one replaces, as the archive published it: the machine before the rename.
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

# dodobian-desktop 0.1.1 on Debian, with what an administrator may have changed under its names.
old_machine() {
	quiet dpkg -i "$old"
	[ "$(field /etc/os-release ID)" = dodobian ] || fail "the old package did not set the machine up (ID)"
	d=$(diversion)
	case $d in *" by dodobian-desktop") ;; *) fail "the old package did not divert os-release" ;; esac
	[ "$(vendor_link)" = dodobian ] || fail "the old package did not become the vendor"
}

echo "an install aborted on a machine with dodobian-desktop leaves it as it was"
old_machine
sh /pkg/debian/dodotux-nest.preinst install >/dev/null || fail "preinst failed on a machine with dodobian-desktop"
d=$(diversion)
case $d in *" by dodotux-nest") ;; *) fail "preinst did not take the diversion over" ;; esac
[ -e /var/lib/dodotux-nest/vendor-pending ] || fail "preinst left no mark for the vendor"
sh /pkg/debian/dodotux-nest.postrm abort-install >/dev/null || fail "postrm abort-install failed"
d=$(diversion)
case $d in *" by dodobian-desktop") ;; *) fail "the diversion did not go back to dodobian-desktop" ;; esac
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' copy is gone after the aborted install"
[ "$(vendor_link)" = dodobian ] || fail "the vendor changed by the aborted install"
[ ! -e /var/lib/dodotux-nest ] || fail "the aborted install left /var/lib/dodotux-nest"
# The old package still removes itself as it always did.
quiet apt-get remove -y -qq dodobian-desktop
[ "$(field /etc/os-release ID)" = debian ] || fail "dodobian-desktop could not give os-release back after the aborted install"
dpkg --purge dodobian-desktop >/dev/null 2>&1

echo "the transitional dodobian-desktop does not go in before dodotux-nest"
old_machine
# It pre-depends on dodotux-nest: unpacked first, it would take the old package's os-release away
# with nothing to replace it.
if dpkg --unpack /out/dodobian-desktop_*.deb >"$tmp/early.log" 2>&1; then
	fail "the transitional dodobian-desktop was unpacked before dodotux-nest"
fi

echo "an upgrade of dodobian-desktop aborted half-way keeps base-files' os-release"
# dodotux-nest first, as the pre-dependency has it: unpacked with the old package set aside for it
# (-B), then configured alone, as apt does before it touches dodobian-desktop.
quiet dpkg -B --unpack /out/dodotux-nest_*.deb
quiet dpkg --configure dodotux-nest
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' copy is gone once dodotux-nest is in"
sh /pkg/debian/dodobian-desktop.preinst upgrade 0.1.1 >/dev/null || fail "the transitional preinst failed"
[ ! -e /usr/lib/os-release.debian ] || fail "the transitional preinst did not put base-files' copy aside"
sh /pkg/debian/dodobian-desktop.postrm abort-upgrade 0.1.1 >/dev/null || fail "the transitional postrm abort-upgrade failed"
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' copy did not come back after the aborted upgrade"
# A copy base-files installed while ours was put aside is newer: it stays, on abort and on configure.
cp -p /usr/lib/os-release.debian "$tmp/os-release.debian"
for how in "postrm abort-upgrade 0.1.1" "postinst configure 0.1.1"; do
	# Each round starts from base-files' own copy: one put aside from the round before would
	# itself be the newer one, and putting it back could not be told from keeping it.
	cp -p "$tmp/os-release.debian" /usr/lib/os-release.debian
	sh /pkg/debian/dodobian-desktop.preinst upgrade 0.1.1 >/dev/null || fail "the transitional preinst failed"
	printf 'ID=debian\nVERSION_CODENAME=newer\n' > /usr/lib/os-release.debian
	# shellcheck disable=SC2086 # a script name and its arguments, split on purpose
	sh /pkg/debian/dodobian-desktop.$how >/dev/null || fail "the transitional $how failed"
	[ "$(field /usr/lib/os-release.debian VERSION_CODENAME)" = newer ] || fail "$how replaced a newer copy of base-files' os-release"
	[ ! -e /usr/lib/os-release.debian.dodobian-desktop ] || fail "$how left the copy put aside"
done
cp -p "$tmp/os-release.debian" /usr/lib/os-release.debian
# The upgrade then goes through as it would have.
quiet dpkg -i /out/dodobian-desktop_*.deb
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' copy is gone after the upgrade that followed"
quiet apt-get remove -y -qq dodotux-nest
[ "$(field /etc/os-release ID)" = debian ] || fail "os-release is not Debian's after remove"
dpkg --purge dodotux-nest dodobian-desktop >/dev/null 2>&1

echo "upgrade from dodobian-desktop"
old_machine
# What the administrator changed: the login screen, GRUB's file, zram replaced by a file in /etc.
printf '\n[initial_session]\ncommand = "/usr/bin/dodo-session"\nuser = "tester"\n' >> /etc/greetd/dodobian.toml
printf '# a local note\n' >> /etc/default/grub.d/dodobian.cfg
mkdir -p /etc/systemd/zram-generator.conf.d
ln -s /dev/null /etc/systemd/zram-generator.conf.d/dodobian.conf
# As apt upgrades it: the new package, then the transitional one of the old name.
quiet apt-get install -y -qq /out/dodotux-nest_*.deb /out/dodobian-desktop_*.deb
[ "$(field /etc/os-release ID)" = dodotux ] || fail "ID is $(field /etc/os-release ID) after the upgrade"
d=$(diversion)
case $d in *" by dodotux-nest") ;; *) fail "the diversion is not dodotux-nest's after the upgrade: $d" ;; esac
[ "$(field /usr/lib/os-release.debian ID)" = debian ] || fail "base-files' copy is not Debian's after the upgrade"
[ "$(vendor_link)" = dodotux ] || fail "the vendor link is $(vendor_link) after the upgrade"
id=$(grub_id)
[ "$id" = debian ] || fail "after the upgrade grub-install would name the boot loader '$id'"
# The login screen the administrator set is kept under the new name; GRUB's file is ours anew and
# the changed old one is put aside; the zram file in /etc follows our file's new name.
grep -q '^\[initial_session\]' /etc/greetd/dodotux.toml || fail "the administrator's login screen was not kept"
dpkg --verify dodotux-nest | grep -q ' /etc/default/grub.d/dodotux.cfg$' && fail "GRUB's file is not the one we ship"
[ -e /etc/default/grub.d/dodobian.cfg.dpkg-bak ] || fail "the changed GRUB file of the old name was not put aside"
[ -L /etc/systemd/zram-generator.conf.d/dodotux.conf ] || fail "the zram file in /etc did not follow the new name"
# Nothing the system reads is left under the old name.
for f in /etc/greetd/dodobian.toml /etc/default/grub.d/dodobian.cfg /etc/firefox-esr/dodobian.js \
	/etc/firefox-esr/dodobian.js.dpkg-bak /etc/dpkg/origins/dodobian \
	/etc/systemd/zram-generator.conf.d/dodobian.conf \
	/usr/lib/systemd/system/greetd.service.d/dodobian.conf \
	/usr/lib/systemd/zram-generator.conf.d/dodobian.conf; do
	[ ! -e "$f" ] && [ ! -L "$f" ] || fail "$f is left after the upgrade"
done

echo "remove and purge after the upgrade"
quiet apt-get remove -y -qq dodotux-nest
dpkg --purge dodotux-nest dodobian-desktop >/dev/null 2>&1
[ ! -e /etc/default/grub.d/dodobian.cfg.dpkg-bak ] || fail "purge left the GRUB file put aside"
rm -r /etc/systemd/zram-generator.conf.d

quiet dpkg -i /out/dodotux-nest_*.deb
quiet dpkg -i /out/dodobian-desktop_*.deb
[ "$(dpkg-vendor --query Vendor)" = Dodotux ] || fail "a reinstall after remove did not make the vendor Dodotux"
echo "ok"
