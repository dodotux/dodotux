# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the panels on two monitors, run by test.sh after the menu test. Labwc (Debian's,
# software rendering) runs headless with two outputs, the main one (XFW_PRIMARY_MONITOR, read by
# our libxfce4windowing) on the right, and three panels as Dodo lays them out: a top one on
# "Primary" and a bottom one on each output by name. Which output a panel is on is read from one
# pixel at the top of the output on a black background (the panel is light).
#   - The top panel is on the main output; with it switched off, on the other; back with it.
#   - "Add to Panel" from outside (AddNewItem over D-Bus, as the Applications menu calls it) answers
#     at once and puts the item on the bottom panel of the main output, without asking which panel
#     (patch new-items-go-on-the-main-monitor); with the main output off, on the other one's.
# Exit status 0 when every check passes.
run=$(mktemp -d)
mkdir -p "$run/config" "$run/xdg" "$run/defaults/xfce4/xfconf/xfce-perchannel-xml" "$run/home"
chmod 700 "$run/xdg"

panel() { # id position output
	printf '    <property name="panel-%s" type="empty">\n' "$1"
	printf '      <property name="position" type="string" value="%s"/>\n' "$2"
	printf '      <property name="length" type="uint" value="100"/>\n'
	printf '      <property name="position-locked" type="bool" value="true"/>\n'
	printf '      <property name="size" type="uint" value="30"/>\n'
	printf '      <property name="output-name" type="string" value="%s"/>\n' "$3"
	printf '    </property>\n'
}
{
	printf '<?xml version="1.0" encoding="UTF-8"?>\n<channel name="xfce4-panel" version="1.0">\n'
	printf '  <property name="configver" type="int" value="2"/>\n  <property name="panels" type="array">\n'
	printf '    <value type="int" value="%s"/>\n' 1 2 3
	panel 1 'p=6;x=0;y=0' Primary
	panel 2 'p=10;x=0;y=0' HEADLESS-2
	panel 3 'p=10;x=0;y=0' HEADLESS-1
	printf '  </property>\n</channel>\n'
} > "$run/defaults/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
# "panel" if a panel covers the top of the output starting at x = $1, else "none"
top() {
	v=$(grim -g "$(($1 + 50)),5 1x1" -t ppm - 2>/dev/null | tail -c 3 | od -An -tu1 |
		awk 'NF == 3 { print int(0.299 * $1 + 0.587 * $2 + 0.114 * $3) }')
	case $v in '' | *[!0-9]*) echo "no-shot" ;; *) [ "$v" -gt 100 ] && echo panel || echo none ;; esac
}
items() { xfconf-query -c xfce4-panel -p "/panels/panel-$1/plugin-ids" 2>/dev/null | grep -c '^[0-9]'; }
# AddNewItem as the Applications menu calls it; prints the time it took to answer, in ms
add() {
	t0=$(date +%s%N)
	timeout 10 dbus-send --session --print-reply --dest=org.xfce.Panel /org/xfce/Panel \
		org.xfce.Panel.AddNewItem string:separator array:string: >/dev/null 2>&1 || { echo timeout; return; }
	t1=$(date +%s%N)
	ms=$(((t1 - t0) / 1000000))
	[ "$ms" -lt 2000 ] && echo fast || echo "slow: $ms ms"
	sleep 1
}
wlr-randr --output HEADLESS-1 --custom-mode 1280x720 --pos 0,0 \
	--output HEADLESS-2 --custom-mode 1920x1080 --pos 1280,0
sleep 0.5
swaybg -c 000000 >/dev/null 2>&1 & sleep 0.5
xfce4-panel > "$RUN/panel.log" 2>&1 & sleep 5
check "the top panel on the main output" "none panel" "$(top 0) $(top 1280)"
check "AddNewItem answers at once" fast "$(add)"
check "the item on the main output's bottom panel" "0 1 0" "$(items 1) $(items 2) $(items 3)"
wlr-randr --output HEADLESS-2 --off; sleep 3
check "main output off: the top panel on the other" panel "$(top 0)"
check "main output off: AddNewItem answers at once" fast "$(add)"
check "main output off: the item on the other output's bottom panel" "0 1 1" "$(items 1) $(items 2) $(items 3)"
wlr-randr --output HEADLESS-2 --on --custom-mode 1920x1080 --pos 1280,0; sleep 3
check "main output back: the top panel back on it" "none panel" "$(top 0) $(top 1280)"
echo DONE
labwc --exit
EOF

export RUN="$run" XDG_RUNTIME_DIR="$run/xdg" HOME="$run/home" \
	XDG_CONFIG_DIRS="$run/defaults:/etc/xdg" XFW_PRIMARY_MONITOR=HEADLESS-2 \
	WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=2 WLR_RENDERER=pixman LANG=C.UTF-8
rc=0
timeout 120 dbus-run-session -- labwc -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
[ -d /test-out ] && cp "$run/panel.log" /test-out/monitors-panel.log 2>/dev/null
echo "--- panels on two monitors"
cat "$run/out"
if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
	echo "panels on two monitors failed (labwc exit $rc); last lines of the panel log:"
	tail -n 20 "$run/panel.log"
	exit 1
fi
