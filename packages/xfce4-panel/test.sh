# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of our xfce4-panel patches. Run by packages/build.sh inside the install-test container, after
# our xfce4-panel (and our libxfce4windowing, test-with) is installed.
#   monitors.sh, after the menu test: the panels on two monitors, and "Add to Panel" without asking.
#   The panel's own menu (a right click on an empty part of a panel) is attached to the panel so
#   that a theme can style it, and attaching keeps a reference to the menu until it is detached.
#   Labwc (Debian's, software rendering) runs headless with one empty top panel; the panel is
#   started with menucount.so, which counts the menus it creates and those still alive. The menu
#   is opened with a right click and closed with a click on the empty desktop, ten times: ten
#   menus must have been created (the clicks reached the panel) and at most one may be alive.
export DEBIAN_FRONTEND=noninteractive
apt-get install -y -qq --no-install-recommends labwc wlrctl dbus-daemon xfconf \
	gcc libc6-dev pkg-config libgtk-3-dev wlr-randr grim swaybg >/dev/null

here=$(dirname "$0")
run=$(mktemp -d)
mkdir -p "$run/config" "$run/xdg" "$run/defaults/xfce4/xfconf/xfce-perchannel-xml" "$run/home"
chmod 700 "$run/xdg"
# shellcheck disable=SC2046 # pkg-config prints several flags
gcc -shared -fPIC -o "$run/menucount.so" "$here/menucount.c" $(pkg-config --cflags --libs gtk+-3.0)

# xfconf takes a channel in XDG_CONFIG_DIRS as its defaults: one empty top panel, no first-run dialog.
cat > "$run/defaults/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=6;x=0;y=0"/>
      <property name="length" type="uint" value="100"/>
      <property name="position-locked" type="bool" value="true"/>
      <property name="size" type="uint" value="32"/>
    </property>
  </property>
</channel>
EOF

cat > "$run/scenario.sh" <<EOF
MENUCOUNT_FILE=$run/counts LD_PRELOAD=$run/menucount.so xfce4-panel > $run/panel.log 2>&1 &
sleep 5
cp $run/counts $run/before 2>/dev/null || echo "0 0" > $run/before
at() { wlrctl pointer move -5000 -5000; wlrctl pointer move "\$1" "\$2"; sleep 0.3; }
n=0
while [ \$n -lt 10 ]; do
	at 400 12; wlrctl pointer click right; sleep 0.8
	at 1500 900; wlrctl pointer click left; sleep 0.8
	n=\$((n + 1))
done
sleep 1
labwc --exit
EOF

export XDG_RUNTIME_DIR="$run/xdg" HOME="$run/home" XDG_CONFIG_DIRS="$run/defaults:/etc/xdg" \
	WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman LANG=C.UTF-8
rc=0
timeout 120 dbus-run-session -- labwc -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
for f in "$run/log" "$run/panel.log"; do
	[ -d /test-out ] && [ -f "$f" ] && cp "$f" /test-out/ || true
done

if [ ! -s "$run/counts" ]; then
	echo "the panel created no menu (labwc exit $rc):"; tail -n 20 "$run/log" "$run/panel.log"; exit 1
fi
read -r created0 alive0 < "$run/before"
read -r created alive < "$run/counts"
created=$((created - created0)) alive=$((alive - alive0))
echo "panel menus of the clicks: $created created, $alive alive"
if [ "$created" -lt 10 ]; then
	echo "only $created of 10 right clicks opened the panel's menu"; tail -n 20 "$run/panel.log"; exit 1
fi
if [ "$alive" -gt 1 ]; then
	echo "the panel keeps its closed menus alive: $alive of $created"; exit 1
fi
echo "the panel frees its menu when it closes"

sh "$here/monitors.sh"
