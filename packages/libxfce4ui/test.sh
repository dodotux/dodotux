# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Package test, run by packages/build.sh after install (as root, in a clean debian:forky container).
# Patch programs-start-in-a-scope-of-their-own: xfce_spawn, called from Python through the
# package's own GObject introspection data, starts a program inside a headless labwc session (Debian's,
# software rendering) with a session bus of its own, where a stand-in for systemd-run records how it
# is called and then becomes the program; spawn-c.c reaches what Python cannot (the caller's spawn
# flags, an environment of its own, a working directory). The checks are in scope-test.py; that systemd really puts the program in its scope
# and keeps it alive when the panel restarts is checked by hand on hardware.
# Exit status 0 when every check passes.
export DEBIAN_FRONTEND=noninteractive
apt-get install -y -qq --no-install-recommends labwc dbus-daemon python3-gi gir1.2-gtk-3.0 \
	gcc libc6-dev pkg-config >/dev/null

here=$(dirname "$0")
run=$(mktemp -d)
mkdir -p "$run/config" "$run/xdg" "$run/home"
chmod 700 "$run/xdg"
# A launcher in C for what Python cannot reach, built with our -dev package.
# shellcheck disable=SC2046 # pkg-config prints a list of flags
gcc -Wall -Werror=implicit-function-declaration -o "$run/spawn-c" "$here/spawn-c.c" \
	$(pkg-config --cflags --libs libxfce4ui-2) \
	|| echo "could not build spawn-c.c: the checks of spawn flags, environment and working directory will fail" >&2
printf '%s\n' "SPAWN_C=\$(ls $run/spawn-c 2>/dev/null) python3 -I $here/scope-test.py > $run/out 2>&1" \
	"labwc --exit" > "$run/scenario.sh"

export XDG_RUNTIME_DIR="$run/xdg" HOME="$run/home" \
	WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman LANG=C.UTF-8
rc=0
timeout 300 dbus-run-session -- labwc -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
[ "$rc" != 124 ] || echo "programs in a scope: no end within 300 s"
echo "--- programs in a scope"
cat "$run/out"
if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
	echo "programs in a scope failed (labwc exit $rc); last lines of the labwc log:"
	grep -v -e '^ ' -e '^$' "$run/log" | tail -n 20
	exit 1
fi
