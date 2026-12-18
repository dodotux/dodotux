# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the ghostty package: run by packages/build.sh in the install-test container after it is
# installed. What our packaging decides: the version Ghostty reports (the release, on the stable
# channel), terminfo (xterm-ghostty ours, ghostty left to ncurses-term), the user unit shipped but
# not enabled; with dodo-theme (test-with), its theme Chamarel-Night found
# from /usr/bin and giving the Dodo terminal's colours; zsh finding the completion; the notices of the
# fetched dependencies. Then, headless under Debian's labwc with software GL: a window
# opens, the shell in it has a working TERM, and Ghostty quits when its last window closes (no process
# left behind); chamarel-night.css makes the title bar of tabs 33 px with Chamarel's three round window
# buttons, the circles labwc draws on every other window: close the largest, 24 px apart, lighter
# under the pointer, faded on an inactive window; one tab has no close button while two have theirs.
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
# dodo-theme (test-with) puts Chamarel-Night where Ghostty finds its themes, from /usr/bin.
if ghostty +list-themes --plain >"$tmp/themes" 2>&1 && grep -q '^Chamarel-Night\b' "$tmp/themes"; then
	ok "Chamarel-Night of dodo-theme is among Ghostty's themes"
else bad "Chamarel-Night of dodo-theme is among Ghostty's themes" "$(grep -i chamarel "$tmp/themes" | head -n 3 | tr '\n' ' ')"; fi
# With it, Ghostty's background is the Dodo terminal's: the one xfce4-terminal takes from dodo-theme.
xml=/usr/share/dodo/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-terminal.xml
want=$(sed -n 's/.*name="color-background" type="string" value="\(#[0-9A-Fa-f]\{6\}\)".*/\1/p' "$xml" | tr 'A-F' 'a-f')
case $want in '#'??????) ;; *) echo "test: no background colour in $xml" >&2; exit 2 ;; esac
printf 'theme = Chamarel-Night\n' >"$XDG_CONFIG_HOME/ghostty/config"
got=$(ghostty +show-config 2>"$tmp/show.err" | sed -n 's/^background = //p' | tr 'A-F' 'a-f') || got=
if [ "$got" = "$want" ]; then ok "Chamarel-Night gives Ghostty the background of the Dodo terminal"
else bad "Chamarel-Night gives Ghostty the background of the Dodo terminal" "got '$got', want '$want' $(head -c 200 "$tmp/show.err")"; fi
: >"$XDG_CONFIG_HOME/ghostty/config"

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
	fonts-dejavu-core procps grim python3-minimal libglib2.0-bin >/dev/null

run=$tmp/run
mkdir -p "$run/config" "$run/xdg"
chmod 700 "$run/xdg"
export XDG_RUNTIME_DIR="$run/xdg" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=gles2 \
	WLR_RENDERER_FORCE_SOFTWARE=1 WLR_NO_HARDWARE_CURSORS=1 LIBGL_ALWAYS_SOFTWARE=1 RUN="$run"
# A second Ghostty of its own class, to take the focus from the first: labwc puts it in the top left
# corner, away from the first's buttons (Ghostty opens in the middle).
cat >"$run/config/rc.xml" <<'RC'
<?xml version="1.0"?>
<labwc_config>
  <windowRules>
    <windowRule identifier="org.dodotux.test.other"><action name="MoveTo" x="0" y="0"/></windowRule>
  </windowRules>
</labwc_config>
RC
# The title bar of dodo-theme's chamarel-night.css, tabs in it: painted magenta here to be measured.
# Its window buttons must be the ones labwc draws on every other window: the circles' fills of
# Chamarel-Night's SVGs (chamarel-labwc-theme, test-with), at rest, under the pointer, inactive.
fill() {
	sed -n 's/.*<circle[^>]* fill="\(#[0-9A-Fa-f]\{6\}\)".*/\1/p' \
		"/usr/share/themes/Chamarel-Night/labwc/$1.svg" 2>/dev/null | head -n 1
}
min=$(fill iconify-active) max=$(fill max-active) close=$(fill close-active)
maxhover=$(fill max_hover-active)
minoff=$(fill iconify-inactive) maxoff=$(fill max-inactive) closeoff=$(fill close-inactive)
for c in "$min" "$max" "$close" "$maxhover" "$minoff" "$maxoff" "$closeoff"; do
	case $c in '#'??????) ;; *) echo "test: Chamarel-Night's labwc buttons give no circle colour: cannot check the window buttons" >&2; exit 2 ;; esac
done
echo "$max" >"$run/max"
echo "$maxhover" >"$run/maxhover"
echo "$closeoff" >"$run/closeoff"
cat >"$run/bar.conf" <<'BAR'
theme = Chamarel-Night
window-decoration = client
window-theme = ghostty
gtk-titlebar-style = tabs
gtk-custom-css = /usr/share/dodo/ghostty/chamarel-night.css
window-titlebar-background = #ff00ff
confirm-close-surface = false
gtk-wide-tabs = false
BAR
# The terminal's cursor in a colour of no button: Chamarel-Night's is the minimize circle's.
echo "cursor-color = #0000FF" >>"$run/bar.conf"
# The other window: small, of its own class, with nothing of dodo-theme.
cat >"$run/other.conf" <<'OTHER'
class = org.dodotux.test.other
window-width = 20
window-height = 5
confirm-close-surface = false
OTHER
# The tabs' close buttons painted green, to be seen (or not) on a shot.
printf 'tabbar tab button.tab-close-button { color: #00ff00; }\n' >"$run/green-close.css"
printf 'gtk-custom-css = %s\n' "$run/green-close.css" >>"$run/bar.conf"
# The rows of the tallest magenta column of a PPM shot (magenta under the window's light top edge
# counts: the edge is drawn over the bar; a line under the bar takes a row from it), and how many
# pixels have the close colour. Given a third colour, only how many pixels have it: the terminal's
# background, which tells a finished frame (the scenario's wait).
cat >"$run/bar.py" <<'BAR'
import sys
data = open(sys.argv[1], 'rb').read()
magic, dims, depth, px = data.split(b'\n', 3)
w, h = map(int, dims.split())
if len(px) != w * h * 3:
    sys.exit('a cut-short shot: %d bytes of pixels, %d wanted' % (len(px), w * h * 3))
if len(sys.argv) > 3 and sys.argv[3] == 'greenxy':
    # Where the green close buttons are: the mean column and row of their pixels (0 0 when none).
    ps = [((i // 3) % w, (i // 3) // w) for i in range(0, len(px), 3) if px[i + 1] > 200 and px[i] < 80 and px[i + 2] < 80]
    print(sum(p[0] for p in ps) // len(ps) if ps else 0, sum(p[1] for p in ps) // len(ps) if ps else 0)
    sys.exit()
if len(sys.argv) > 4 and sys.argv[3] == 'bbox':
    # The box of the pixels of one colour: first and last column and row, and how many (0s when none).
    c = bytes.fromhex(sys.argv[4][1:])
    ps = [((i // 3) % w, (i // 3) // w) for i in range(0, len(px), 3) if px[i:i + 3] == c]
    if not ps:
        print(0, 0, 0, 0, 0)
        sys.exit()
    xs = [p[0] for p in ps]
    ys = [p[1] for p in ps]
    print(min(xs), min(ys), max(xs), max(ys), len(ps))
    sys.exit()
if len(sys.argv) > 3 and sys.argv[3] == 'green':
    # Pixels of the tab close buttons, painted green by the test's CSS.
    print(sum(1 for i in range(0, len(px), 3) if px[i + 1] > 200 and px[i] < 80 and px[i + 2] < 80))
    sys.exit()
if len(sys.argv) > 3:
    ground = bytes.fromhex(sys.argv[3][1:])
    print(sum(1 for i in range(0, len(px), 3) if px[i:i + 3] == ground))
    sys.exit()
close = bytes.fromhex(sys.argv[2][1:]) if len(sys.argv) > 2 and sys.argv[2] else None
tall = 0
for x in range(w):
    n = 0
    for y in range(h):
        r, g, b = px[(y * w + x) * 3:(y * w + x) * 3 + 3]
        n += r > 200 and g < 60 and b > 200
    tall = max(tall, n)
coral = sum(1 for i in range(0, len(px), 3) if close and px[i:i + 3] == close)
print(tall, coral)
BAR
# A frame is finished when the terminal is drawn: Chamarel-Night's background on the shot. The first
# frames paint the whole window in the bar's colour, with no terminal in it.
ground=$(sed -n 's/^background = \(#[0-9A-Fa-f]\{6\}\)$/\1/p' /usr/share/ghostty/themes/Chamarel-Night)
case $ground in '#'??????) ;; *) echo "test: no background in Chamarel-Night: cannot tell a finished frame" >&2; exit 2 ;; esac
echo "$ground" >"$run/ground"
# The scenario runs inside labwc. No window in it has a lifetime of its own: each runs a command that
# holds it until the scenario writes that window's marker, so a slow first frame is waited for and can
# never close a window before it is seen or shot. The one clock is the scenario's deadline (150 s,
# under the 180 s timeout around labwc): every wait ends when what it waits for comes, or at the
# deadline. First Ghostty started as its desktop file starts it (one instance, no -e: -e alone would
# make it quit after its window), its command recording TERM and whether terminfo knows it: the window
# must be seen, and once released, the process gone. Then the title bar of chamarel-night.css.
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
ghostty --gtk-single-instance=true --config-default-files=false --config-file="$RUN/bar.conf" \
	--command="sh -c 'until [ -f $RUN/release-bar ]; do sleep 0.1; done'" >"$RUN/bar.log" 2>&1 &
until seen; do left || break; sleep 0.2; done
# Shoot until a shot shows a finished frame: the terminal's background drawn (at least 1000 pixels).
ground=$(cat "$RUN/ground")
while left; do
	grim -t ppm "$RUN/bar.ppm" 2>/dev/null || :
	g=$(python3 -I "$RUN/bar.py" "$RUN/bar.ppm" "" "$ground" 2>/dev/null) || g=
	case $g in '' | *[!0-9]*) ;; *) [ "$g" -lt 1000 ] || { echo yes >"$RUN/bar-finished"; break; } ;; esac
	sleep 0.5
done
# The pointer onto the middle of the maximize circle: shoot until it lights up (its hover colour shows).
maxhover=$(cat "$RUN/maxhover")
python3 -I "$RUN/bar.py" "$RUN/bar.ppm" "" bbox "$(cat "$RUN/max")" >"$RUN/maxbox" 2>/dev/null || echo 0 0 0 0 0 >"$RUN/maxbox"
read -r x0 y0 x1 y1 n <"$RUN/maxbox" || :
case "$x0$y0$x1$y1$n" in '' | *[!0-9]*) n=0 ;; esac
if [ "$n" -gt 0 ]; then
	wlrctl pointer move -10000 -10000
	wlrctl pointer move "$(((x0 + x1) / 2))" "$(((y0 + y1) / 2))"
	# A deadline of its own inside the scenario's: a circle that never lights up leaves time for the rest.
	hover_end=$(($(date +%s) + 20))
	while left && [ "$(date +%s)" -lt "$hover_end" ]; do
		grim -t ppm "$RUN/bar-hover.ppm" 2>/dev/null || :
		h=$(python3 -I "$RUN/bar.py" "$RUN/bar-hover.ppm" "" "$maxhover" 2>/dev/null) || h=
		case $h in '' | *[!0-9]*) ;; *) [ "$h" -lt 20 ] || break ;; esac
		sleep 0.5
	done
fi
# A second tab, through the window's action on D-Bus (one instance: the app owns its name); shoot
# until a finished frame (the new tab's terminal drawn) shows the selected tab's close button, green.
gdbus call --session --timeout 10 --dest com.mitchellh.ghostty --object-path /com/mitchellh/ghostty/window/1 \
	--method org.gtk.Actions.Activate new-tab '[]' '{}' >"$RUN/newtab.log" 2>&1 && echo yes >"$RUN/newtab-ok"
while [ -f "$RUN/newtab-ok" ] && left; do
	grim -t ppm "$RUN/bar2.ppm" 2>/dev/null || :
	g=$(python3 -I "$RUN/bar.py" "$RUN/bar2.ppm" "" "$ground" 2>/dev/null) || g=
	c=$(python3 -I "$RUN/bar.py" "$RUN/bar2.ppm" "" green 2>/dev/null) || c=
	case $g in '' | *[!0-9]*) g=0 ;; esac
	case $c in '' | *[!0-9]*) c=0 ;; esac
	[ "$g" -lt 1000 ] || [ "$c" -lt 10 ] || break
	sleep 0.5
done
# Then the pointer over the first tab: tabs are at most 215 px wide, 220 apart, each close at its tab's
# end, so 260 px left of the second's close lies on the first while tabs are wider than ~135 px (a
# window of ~650 px or more; Ghostty opens at 800): a tab not selected shows its close button under the pointer, and the rule for one tab must
# not take it. Shoot until the green's mean has moved left; without the first's close, until the deadline.
xy2=$(python3 -I "$RUN/bar.py" "$RUN/bar2.ppm" "" greenxy 2>/dev/null) || xy2="0 0"
echo "$xy2" >"$RUN/green2"
x2=${xy2% *} y2=${xy2#* }
if [ -f "$RUN/newtab-ok" ] && [ "$x2" -gt 260 ]; then
	wlrctl pointer move -10000 -10000
	wlrctl pointer move "$((x2 - 260))" "$y2"
fi
while [ -f "$RUN/newtab-ok" ] && left; do
	grim -t ppm "$RUN/bar3.ppm" 2>/dev/null || :
	xy=$(python3 -I "$RUN/bar.py" "$RUN/bar3.ppm" "" greenxy 2>/dev/null) || xy="0 0"
	x=${xy% *}
	case $x in '' | *[!0-9]*) x=0 ;; esac
	[ "$x" = 0 ] || [ "$x" -ge "$((x2 - 50))" ] || break
	sleep 0.5
done
# Another Ghostty takes the focus (labwc moves it to the top left corner, by its class): shoot until the
# first window's close shows faded. The pointer first to the top left corner, off the first window's
# buttons, wherever the steps before left it.
wlrctl pointer move -10000 -10000
ghostty --gtk-single-instance=false --config-default-files=false --config-file="$RUN/other.conf" \
	--command="sh -c 'until [ -f $RUN/release-bar ]; do sleep 0.1; done'" >"$RUN/other.log" 2>&1 &
other() { wlrctl toplevel find app_id:org.dodotux.test.other 2>/dev/null; }
until other; do left || break; sleep 0.2; done
wlrctl toplevel focus app_id:org.dodotux.test.other 2>/dev/null || :
closeoff=$(cat "$RUN/closeoff")
while other && left; do
	grim -t ppm "$RUN/bar-off.ppm" 2>/dev/null || :
	n=$(python3 -I "$RUN/bar.py" "$RUN/bar-off.ppm" "" "$closeoff" 2>/dev/null) || n=
	case $n in '' | *[!0-9]*) ;; *) [ "$n" -lt 20 ] || break ;; esac
	sleep 0.5
done
: >"$RUN/release-bar"
labwc --exit
EOF
timeout 180 dbus-run-session -- labwc -C "$run/config" -s "sh $run/scenario.sh" >"$run/labwc.log" 2>&1 && rc=0 || rc=$?
[ "$rc" != 124 ] || echo "labwc ran past 180 s and was stopped"
if [ -d /test-out ]; then cp "$run/labwc.log" "$run/ghostty.log" /test-out/ 2>/dev/null || :; cp "$run/pss" /test-out/pss.txt 2>/dev/null || :; fi
if [ -f "$run/window" ]; then ok "a window opens under labwc"
else bad "a window opens under labwc" "$(tail -n 3 "$run/ghostty.log" 2>/dev/null | tr '\n' ' ')"; fi
t=$(cat "$run/term" 2>/dev/null) || t=
if [ "$t" = xterm-ghostty ] && [ -f "$run/terminfo" ]; then ok "the shell in it has TERM=xterm-ghostty and its terminfo"
else bad "the shell in it has TERM=xterm-ghostty and its terminfo" "TERM '$t'"; fi
if [ -f "$run/quit" ]; then ok "Ghostty quits when its last window closes"
else bad "Ghostty quits when its last window closes" "pid $(cat "$run/pid" 2>/dev/null) still running at the deadline"; fi
m="none 0"
if [ -s "$run/bar.ppm" ]; then m=$(python3 -I "$run/bar.py" "$run/bar.ppm" "$close" 2>&1) || m="none 0"; fi
tall=${m% *}
if [ "$tall" = 33 ]; then ok "with chamarel-night.css the title bar holding the tabs is 33 px"
else bad "with chamarel-night.css the title bar holding the tabs is 33 px" "$tall rows"; fi
# Chamarel's three circles at rest, as labwc's: each colour drawn, close the largest, 24 px apart.
# box SHOT COLOUR: b0 b1 b2 b3 bn = first and last column and row of the colour's pixels, how many.
box() {
	python3 -I "$run/bar.py" "$1" "" bbox "$2" >"$run/box" 2>/dev/null || echo 0 0 0 0 0 >"$run/box"
	read -r b0 b1 b2 b3 bn <"$run/box" || :
	case "$b0$b1$b2$b3$bn" in '' | *[!0-9]*) b0=0 b1=0 b2=0 b3=0 bn=0 ;; esac
}
box "$run/bar.ppm" "$min"; mx0=$b0 mx1=$b2 mn=$bn
box "$run/bar.ppm" "$max"; xx0=$b0 xx1=$b2 xn=$bn
box "$run/bar.ppm" "$close"; cx0=$b0 cx1=$b2 cn=$bn
if [ "$mn" -ge 20 ] && [ "$xn" -ge 20 ] && [ "$cn" -ge 20 ]; then ok "its window buttons are Chamarel's three circles"
else bad "its window buttons are Chamarel's three circles" "pixels of minimize $min: $mn, maximize $max: $xn, close $close: $cn"; fi
mw=$((mx1 - mx0 + 1)) xw=$((xx1 - xx0 + 1)) cw=$((cx1 - cx0 + 1))
d1=$(((xx0 + xx1 - mx0 - mx1) / 2)) d2=$(((cx0 + cx1 - xx0 - xx1) / 2))
if [ "$mn" -gt 0 ] && [ "$xn" -gt 0 ] && [ "$cn" -gt 0 ] && [ "$cw" -ge $((mw + 3)) ] && [ "$cw" -ge $((xw + 3)) ] &&
	[ "$d1" -ge 23 ] && [ "$d1" -le 25 ] && [ "$d2" -ge 23 ] && [ "$d2" -le 25 ]; then
	ok "close is the largest, and the buttons stand 24 px apart"
else bad "close is the largest, and the buttons stand 24 px apart" "widths $mw $xw $cw, centres $d1 and $d2 px apart"; fi
# Under the pointer the maximize circle lights up a step, its own colour gone (no veil over it).
if [ -s "$run/bar-hover.ppm" ]; then
	box "$run/bar-hover.ppm" "$maxhover"; hn=$bn
	box "$run/bar-hover.ppm" "$max"; rn=$bn
else hn=0 rn=0; fi
if [ "$hn" -ge 20 ] && [ "$rn" -lt 5 ]; then ok "under the pointer a button lights up as labwc's"
else bad "under the pointer a button lights up as labwc's" "pixels of $maxhover: $hn, of $max still: $rn"; fi
# Another window took the focus: the three circles fade as labwc's on an inactive window.
if [ -s "$run/bar-off.ppm" ]; then
	box "$run/bar-off.ppm" "$minoff"; on=$bn
	box "$run/bar-off.ppm" "$maxoff"; xon=$bn
	box "$run/bar-off.ppm" "$closeoff"; con=$bn
else on=0 xon=0 con=0; fi
if [ "$on" -ge 20 ] && [ "$xon" -ge 20 ] && [ "$con" -ge 20 ]; then ok "an inactive window's buttons fade as labwc's"
else bad "an inactive window's buttons fade as labwc's" "pixels of $minoff: $on, $maxoff: $xon, $closeoff: $con; $(tail -n 2 "$run/other.log" 2>/dev/null | tr '\n' ' ')"; fi
# dodo-theme's single-tab rule: one tab has no close button, two have theirs.
g1=$(python3 -I "$run/bar.py" "$run/bar.ppm" "" green 2>&1) || g1=
if [ ! -f "$run/bar-finished" ]; then bad "one tab has no close button" "no finished frame was shot"
elif [ "$g1" = 0 ]; then ok "one tab has no close button"
else bad "one tab has no close button" "'$g1' green pixels"; fi
if [ -f "$run/newtab-ok" ]; then ok "a second tab opens over D-Bus"
else bad "a second tab opens over D-Bus" "$(head -c 300 "$run/newtab.log" 2>/dev/null)"; fi
if [ -f "$run/newtab-ok" ]; then
	g2=$(python3 -I "$run/bar.py" "$run/bar2.ppm" "" green 2>&1) || g2=
	case $g2 in '' | *[!0-9]*) g2=0 ;; esac
	if [ "$g2" -ge 10 ]; then ok "with two tabs the selected one has its close button"
	else bad "with two tabs the selected one has its close button" "$g2 green pixels; $(head -c 200 "$run/newtab.log" 2>/dev/null)"; fi
	# The first's close shows under the pointer: the green's mean lies left of the second's close.
	x2=$(cut -d' ' -f1 "$run/green2" 2>/dev/null) || x2=0
	xy3=$(python3 -I "$run/bar.py" "$run/bar3.ppm" "" greenxy 2>&1) || xy3="0 0"
	x3=${xy3% *}
	case $x2 in '' | *[!0-9]*) x2=0 ;; esac
	case $x3 in '' | *[!0-9]*) x3=0 ;; esac
	if [ "$x2" -gt 260 ] && [ "$x3" -gt 0 ] && [ "$x3" -lt "$((x2 - 50))" ]; then ok "with two tabs the first one shows its close button under the pointer"
	else bad "with two tabs the first one shows its close button under the pointer" "green at x $x3, the second's close at x $x2"; fi
else
	echo "SKIP the two-tab checks: no second tab"
fi
[ ! -d /test-out ] || cp "$run/bar.ppm" "$run/bar2.ppm" "$run/bar3.ppm" "$run/bar-hover.ppm" "$run/bar-off.ppm" "$run/bar.log" "$run/other.log" /test-out/ 2>/dev/null || :
echo "Ghostty with one window: PSS $(cat "$run/pss" 2>/dev/null || echo unknown)"
[ "$failures" = 0 ]
