# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of dodo-keyboard against the compositor: run by packages/build.sh in the install-test
# container after dodo-keyboard and our labwc (test-with) are installed. meson test, run by the
# build, already checks the core and the command against a stand-in server; this checks them on
# the real thing, headless, software GLES2, layouts us,ru,ua.
#   with      the command lists the layouts and switches them; the plugin in xfce4-panel shows the
#             layout in use, follows a switch made elsewhere, goes back on a click, switches from its
#             right-click list, and follows a new keymap;
#   without   <privilegedInterfaces> hides the protocol: the command says so (exit 2), its pipe menu
#             says the layouts are not available, the plugin stays hidden.
# First, the copy of the protocol this package was built with is the file patch 0008 adds to the
# labwc it is tested with (its source package, from build/labwc).
# Headless labwc has no physical keyboard, so Caps Lock never changes here (the VM stand checks it).
# The plugin logs what it shows (G_MESSAGES_DEBUG=dodo-keyboard). Exit 0 when every check passes.
export DEBIAN_FRONTEND=noninteractive
apt-get install -y -qq --no-install-recommends xz-utils >/dev/null
copy=0
set -- /sibs/labwc/labwc_*.debian.tar.xz
if [ ! -f "$1" ]; then
	echo "FAIL the protocol copy is the one labwc was built with: no source package of labwc in /sibs/labwc"
	copy=1
else
	tmp=$(mktemp -d)
	if ! tar -xJf "$1" -C "$tmp" --wildcards 'debian/patches/0008-*'; then
		echo "FAIL the protocol copy is the one labwc was built with: could not read patch 0008 from $1"
		copy=1
	else
		awk '/^\+\+\+ b\/protocols\/dodo-keyboard-layout-v1\.xml$/ { take = 1; next }
			take && /^@@/ { next }
			take && /^\+/ { print substr($0, 2); next }
			take { exit }' "$tmp"/debian/patches/0008-*.patch > "$tmp/built.xml"
		if [ ! -s "$tmp/built.xml" ]; then
			echo "FAIL the protocol copy is the one labwc was built with: patch 0008 adds no protocols/dodo-keyboard-layout-v1.xml"
			copy=1
		elif cmp -s "$tmp/built.xml" "$(dirname "$0")/protocol/dodo-keyboard-layout-v1.xml"; then
			echo "ok   the protocol copy is the one labwc was built with"
		else
			echo "FAIL the protocol copy is the one labwc was built with: it differs from the file in patch 0008"
			copy=1
		fi
	fi
fi
# On a developer's machine a missing device skips the run; in CI it could not check: exit 2
# (docs/shell.md 35), as for labwc's own test.
if [ ! -e /dev/udmabuf ]; then
	if [ "${CI:-}" = true ]; then
		echo "headless run not possible: no /dev/udmabuf in this container, and CI must run it" >&2
		exit 2
	fi
	echo "headless run skipped: no /dev/udmabuf in this container"
	exit "$copy"
fi
apt-get install -y -qq --no-install-recommends libgl1-mesa-dri libegl-mesa0 fonts-dejavu-core \
	dbus-daemon xfconf xfce4-panel wlrctl wtype >/dev/null

run=$(mktemp -d)
mkdir -p "$run/config" "$run/xdg" "$run/home" "$run/defaults/xfce4/xfconf/xfce-perchannel-xml"
chmod 700 "$run/xdg"
export XDG_RUNTIME_DIR="$run/xdg" HOME="$run/home" XDG_CONFIG_DIRS="$run/defaults:/etc/xdg" \
	WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=gles2 WLR_RENDERER_FORCE_SOFTWARE=1 \
	WLR_NO_HARDWARE_CURSORS=1 LANG=C.UTF-8 G_MESSAGES_DEBUG=dodo-keyboard RUN="$run"

# One top panel with the plugin alone, at its left end; no first-run dialog.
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
      <property name="plugin-ids" type="array">
        <value type="int" value="1"/>
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="dodo-keyboard"/>
  </property>
</channel>
EOF

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
# the current layout's index as the command lists it
cur() { dodo-keyboard get | awk -F '\t' '$2 == "current" { print $1 }'; }
# lines the plugin logged since mark
mark() { m=$(wc -l < "$RUN/panel.log"); }
logged() { tail -n +$((m + 1)) "$RUN/panel.log" | grep -c "$1"; }
wait_log() {
	i=0
	while [ "$(logged "$1")" = 0 ] && [ $i -lt 40 ]; do sleep 0.25; i=$((i + 1)); done
}
at() { wlrctl pointer move -5000 -5000; wlrctl pointer move "$1" "$2"; sleep 0.3; }

: > "$RUN/panel.log"
m=0
xfce4-panel > "$RUN/panel.log" 2>&1 &
if [ "$MODE" = without ]; then
	sleep 5
	rc=0; dodo-keyboard get > "$RUN/get" 2> "$RUN/err" || rc=$?
	check "without the protocol: the command could not" "2" "$rc"
	check "without the protocol: the command says why" "1" "$(grep -c 'does not offer dodo_keyboard_layout_manager_v1' "$RUN/err")"
	check "without the protocol: the menu says the layouts are not available" "1" \
		"$(dodo-keyboard menu 2>/dev/null | grep -c '<separator label="Keyboard layouts are not available"/>')"
	check "without the protocol: the plugin is hidden, never shown" "1 0" \
		"$(grep -c 'dodo-keyboard-DEBUG.*hidden' "$RUN/panel.log") $(grep -c 'shown' "$RUN/panel.log")"
	echo DONE; labwc --exit; exit
fi

wait_log "shown EN"
check "plugin: the layout in use" "1" "$(logged 'shown EN')"
check "get: the layouts of labwc, the next one marked as the one last goes to" "0	current	EN	us		English (US)|1	previous	RU	ru		Russian|2	-	UA	ua		Ukrainian" \
	"$(dodo-keyboard get | tr '\n' '|' | sed 's/|$//')"

mark
check "set 1" "1	current	RU	ru		Russian" "$(dodo-keyboard set 1)"
wait_log "shown RU"
check "plugin: follows a switch made elsewhere" "1" "$(logged 'shown RU')"
check "last, next, prev" "0 1 0" \
	"$(dodo-keyboard last | cut -f1) $(dodo-keyboard next | cut -f1) $(dodo-keyboard prev | cut -f1)"

# the key is the only plugin, at the left end of the top panel; from (2, previous 0) two clicks
# go 0 then 2 (next would go 0 then 1, prev 1 then 0)
dodo-keyboard set 2 > /dev/null
mark
at 12 16; wlrctl pointer click left; sleep 0.5; first=$(cur)
wlrctl pointer click left; sleep 0.5
check "plugin: a click goes back to the previous layout" "0 2" "$first $(cur)"
mark
dodo-keyboard set 0 > /dev/null
wait_log "shown EN"

# the list: EN (in use), RU, UA, under the key; the second item by the pointer (items about 26 px
# high in the default theme; a popup menu gets no keyboard focus here)
mark
at 12 16; wlrctl pointer click right
wait_log "list of 3"
check "plugin: a right click opens the list" "1" "$(logged 'list of 3')"
sleep 0.5; at 40 75; wlrctl pointer click left
wait_log "chose 1"
check "plugin: the right-click list switches" "1" "$(cur)"

# from EN, so that the new keymap's first layout, ru, is a change the plugin shows
dodo-keyboard set 0 > /dev/null
wait_log "shown EN"
mark
printf 'XKB_DEFAULT_LAYOUT=ru,us\n' > "$RUN/config/environment"
labwc --reconfigure
wait_log "shown RU"
check "a new keymap: the plugin" "1" "$(logged 'shown RU')"
echo DONE
labwc --exit
EOF

result=$copy
for MODE in with without; do
	printf 'XKB_DEFAULT_LAYOUT=us,ru,ua\n' > "$run/config/environment"
	case $MODE in
		with) privileged='' ;;
		# everything the panel and the test need, and not the protocol
		without) privileged='<privilegedInterfaces><allow>zwlr_layer_shell_v1</allow><allow>zwlr_virtual_pointer_manager_v1</allow></privilegedInterfaces>' ;;
	esac
	printf '<?xml version="1.0"?>\n<labwc_config>%s</labwc_config>\n' "$privileged" > "$run/config/rc.xml"
	rm -f "$run/out"
	rc=0
	MODE=$MODE timeout 180 dbus-run-session -- labwc -C "$run/config" -s "sh $run/scenario.sh" \
		> "$run/log" 2>&1 || rc=$?
	echo "--- dodo-keyboard, $MODE"
	cat "$run/out" 2>/dev/null
	if [ -d /test-out ]; then cp "$run/log" "/test-out/labwc-$MODE.log"; cp "$run/panel.log" "/test-out/panel-$MODE.log" 2>/dev/null || true; fi
	if [ "$rc" = 124 ]; then echo "dodo-keyboard test ($MODE): labwc ran past 180 s and was stopped"; fi
	if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
		echo "dodo-keyboard test failed ($MODE, labwc exit $rc); last lines of the panel's log:"
		tail -n 20 "$run/panel.log"
		result=1
	fi
done
exit $result
