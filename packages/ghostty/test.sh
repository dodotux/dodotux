# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the ghostty package: run by packages/build.sh in the install-test container after it is
# installed. What our packaging decides: the version Ghostty reports (the release, on the stable
# channel), terminfo (xterm-ghostty ours, ghostty left to ncurses-term), the user unit shipped but
# not enabled; zsh finding the completion; the notices of the fetched dependencies. Then, headless
# under Debian's labwc with software GL: a window opens, the shell in it has a working TERM, and
# Ghostty quits when its last window closes (no process left behind). How our theme looks in Ghostty
# is tested with the theme, in Chamarel's release (chamarel-terminal-theme), on this package from the
# archive: a change of the theme never builds Ghostty again.
# The memory of the first window's process goes to /test-out/pss.txt for the ledger.
# Exit 0 when every check passes.
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
failures=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1${2:+: $2}"; failures=$((failures + 1)); }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

if infocmp -x -A /usr/share/terminfo xterm-ghostty >"$tmp/ti" 2>&1 && grep -q 'xterm-ghostty' "$tmp/ti"; then
	ok "xterm-ghostty is installed and reads"
else bad "xterm-ghostty is installed and reads" "$(head -c 200 "$tmp/ti")"; fi

dpkg-query -L ghostty >"$tmp/files" || { echo "test: cannot list the files of ghostty" >&2; exit 2; }
if grep -q '/terminfo/g\(/\|$\)' "$tmp/files"; then bad "terminfo/g/ghostty is left to ncurses-term" "$(grep '/terminfo/g' "$tmp/files")"
else ok "terminfo/g/ghostty is left to ncurses-term"; fi

if grep -q 'libghostty-vt\|/usr/include' "$tmp/files"; then bad "no libghostty-vt in the package" "$(grep 'libghostty-vt\|/usr/include' "$tmp/files" | head -n 2 | tr '\n' ' ')"
else ok "no libghostty-vt in the package"; fi

# The version Ghostty reports is the release it is built from, on the stable channel: without
# -Dversion-string its build asks git, finds no repository and calls itself <version>-dev+0000000 on
# the tip channel. The release is the package's upstream version without our +dodotux<N>.
pkgver=$(dpkg-query -W -f '${Version}' ghostty) || { echo "test: no version of ghostty" >&2; exit 2; }
release=${pkgver%%+dodotux*}
case $release in '' | "$pkgver") echo "test: no +dodotux in the version $pkgver" >&2; exit 2 ;; esac
# A +version that fails is the package's fault: both checks fail, and the test goes on.
ghostty +version >"$tmp/version" 2>"$tmp/version.err" && rc=0 || rc=$?
if [ "$rc" != 0 ]; then
	why="ghostty +version exited $rc: $(head -c 200 "$tmp/version.err")"
	bad "Ghostty reports the release it is built from" "$why"
	bad "Ghostty reports the stable channel" "$why"
else
	got=$(sed -n 's/^  - version: //p' "$tmp/version")
	if [ "$got" = "$release" ]; then ok "Ghostty reports the release it is built from"
	else bad "Ghostty reports the release it is built from" "got '$got', want '$release'"; fi
	got=$(sed -n 's/^  - channel: //p' "$tmp/version")
	if [ "$got" = stable ]; then ok "Ghostty reports the stable channel"
	else bad "Ghostty reports the stable channel" "got '$got'"; fi
fi

unit=/usr/lib/systemd/user/app-com.mitchellh.ghostty.service
if [ ! -f "$unit" ]; then bad "the user unit is shipped and not enabled" "no $unit"
elif [ -d /etc/systemd/user ] && find /etc/systemd/user -name 'app-com.mitchellh.ghostty.service' | grep -q .; then
	bad "the user unit is shipped and not enabled" "$(find /etc/systemd/user -name 'app-com.mitchellh.ghostty.service')"
else ok "the user unit is shipped and not enabled"; fi

export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config"
mkdir -p "$XDG_CONFIG_HOME/ghostty"
# Zsh finds Ghostty's completion: Debian's zsh reads vendor-completions, not /usr/share/zsh/site-functions.
apt-get install -y -qq --no-install-recommends zsh >"$tmp/zsh.log" 2>&1 ||
	{ tail -n 5 "$tmp/zsh.log" >&2; echo "test: could not install zsh: its completion not checked" >&2; exit 2; }
if zsh -fc 'for d in $fpath; do [[ -f $d/_ghostty ]] && exit 0; done; exit 1'; then ok "zsh finds Ghostty's completion"
else bad "zsh finds Ghostty's completion" "$(grep '/zsh/' "$tmp/files" | tr '\n' ' ')"; fi

# The notices of what the build fetched (debian/third-party.sh): a directory for each dependency README
# lists, none empty; the notice written in debian/third-party for one that ships none (the themes);
# the texts of a LICENSES/ directory (SPIRV-Cross's MIT, beside its Apache LICENSE).
tp=/usr/share/doc/ghostty/third-party
# dh_compress gzips the index once it passes 4 KiB: README or README.gz.
if zcat -f "$tp"/README* >"$tmp/tp-index" 2>/dev/null && [ -s "$tmp/tp-index" ]; then
	listed=0 empty=
	while IFS=' ' read -r dir src; do
		case $src in http*://* | git+http*://*) ;; *) continue ;; esac
		listed=$((listed + 1))
		[ -n "$(ls -A "$tp/$dir" 2>/dev/null)" ] || empty="$empty $dir"
	done <"$tmp/tp-index"
	dirs=$(find "$tp" -mindepth 1 -maxdepth 1 -type d | wc -l)
	if [ "$listed" -gt 0 ] && [ "$listed" = "$dirs" ] && [ -z "$empty" ]; then
		ok "the notices of every fetched dependency ship, one directory each"
	else bad "the notices of every fetched dependency ship, one directory each" "$listed listed, $dirs directories, empty:${empty:- none}"; fi
else bad "the notices of every fetched dependency ship, one directory each" "no readable index $tp/README or README.gz"; fi
if zcat -f "$tp/iterm2_themes/NOTICE" 2>/dev/null | grep -q 'Mark Badolato'; then
	ok "the themes take the notice written for them"
else bad "the themes take the notice written for them" "$(find "$tp/iterm2_themes" 2>&1 | head -c 200)"; fi
if zcat -f "$tp"/spirv_cross/MIT.txt* 2>/dev/null | grep -q 'Permission is hereby granted'; then
	ok "the texts of a LICENSES/ directory ship"
else bad "the texts of a LICENSES/ directory ship" "$(find "$tp/spirv_cross" 2>&1 | tr '\n' ' ')"; fi

# The headless run needs software GLES2 from /dev/udmabuf, as labwc's own test: on a developer's
# machine without it the run is skipped; in CI it could not check (docs/shell.md 35).
if [ ! -e /dev/udmabuf ]; then
	if [ "${CI:-}" = true ]; then
		echo "headless run not possible: no /dev/udmabuf in this container, and CI must run it" >&2
		exit 2
	fi
	echo "SKIP headless run: no /dev/udmabuf in this container"
	[ "$failures" = 0 ]
	exit
fi
apt-get install -y -qq --no-install-recommends labwc wlrctl dbus-daemon libgl1-mesa-dri libegl-mesa0 \
	fonts-dejavu-core procps >/dev/null

run=$tmp/run
mkdir -p "$run/xdg"
chmod 700 "$run/xdg"
export XDG_RUNTIME_DIR="$run/xdg" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=gles2 \
	WLR_RENDERER_FORCE_SOFTWARE=1 WLR_NO_HARDWARE_CURSORS=1 LIBGL_ALWAYS_SOFTWARE=1 RUN="$run"
# The scenario runs inside labwc. No window in it has a lifetime of its own: each runs a command that
# holds it until the scenario writes that window's marker, so a slow first frame is waited for and can
# never close a window before it is seen or shot. The one clock is the scenario's deadline (150 s,
# under the 180 s timeout around labwc): every wait ends when what it waits for comes, or at the
# deadline. First Ghostty started as its desktop file starts it (one instance, no -e: -e alone would
# make it quit after its window), its command recording TERM and whether terminfo knows it: the window
# must be seen, and once released, the process gone.
cat >"$run/scenario.sh" <<'EOF'
deadline=$(($(date +%s) + 150))
left() { [ "$(date +%s)" -lt "$deadline" ]; }
seen() { wlrctl toplevel find app_id:com.mitchellh.ghostty 2>/dev/null; }
ghostty --gtk-single-instance=true \
	--command="sh -c 'printf \"%s\\n\" \"\$TERM\" >$RUN/term; infocmp \"\$TERM\" >/dev/null 2>&1 && echo yes >$RUN/terminfo; until [ -f $RUN/release ]; do sleep 0.1; done'" \
	>"$RUN/ghostty.log" 2>&1 &
pid=$!
echo "$pid" >"$RUN/pid"
until seen; do left || break; sleep 0.2; done
awk '/^Pss:/ { print $2 " kB" }' "/proc/$pid/smaps_rollup" >"$RUN/pss" 2>/dev/null || :
! seen || echo yes >"$RUN/window"
: >"$RUN/release"
while kill -0 "$pid" 2>/dev/null; do left || break; sleep 0.2; done
kill -0 "$pid" 2>/dev/null || echo yes >"$RUN/quit"
labwc --exit
EOF
timeout 180 dbus-run-session -- labwc -s "sh $run/scenario.sh" >"$run/labwc.log" 2>&1 && rc=0 || rc=$?
[ "$rc" != 124 ] || echo "labwc ran past 180 s and was stopped"
if [ -d /test-out ]; then cp "$run/labwc.log" "$run/ghostty.log" /test-out/ 2>/dev/null || :; cp "$run/pss" /test-out/pss.txt 2>/dev/null || :; fi
if [ -f "$run/window" ]; then ok "a window opens under labwc"
else bad "a window opens under labwc" "$(tail -n 3 "$run/ghostty.log" 2>/dev/null | tr '\n' ' ')"; fi
t=$(cat "$run/term" 2>/dev/null) || t=
if [ "$t" = xterm-ghostty ] && [ -f "$run/terminfo" ]; then ok "the shell in it has TERM=xterm-ghostty and its terminfo"
else bad "the shell in it has TERM=xterm-ghostty and its terminfo" "TERM '$t'"; fi
if [ -f "$run/quit" ]; then ok "Ghostty quits when its last window closes"
else bad "Ghostty quits when its last window closes" "pid $(cat "$run/pid" 2>/dev/null) still running at the deadline"; fi
echo "Ghostty with one window: PSS $(cat "$run/pss" 2>/dev/null || echo unknown)"
[ "$failures" = 0 ]
