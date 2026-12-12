# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the herdr package: run by packages/build.sh in the install-test container after it is
# installed. What our packaging decides: the installed program is the release's file for this
# architecture, byte for byte (packages/herdr/binary, mounted at /pkg), and reports the package's
# upstream version; the copyright names the licences of Herdr and of the two parts vendored in it; the
# completions for zsh, bash and fish are shipped where those shells look. Then Herdr itself: started
# in a terminal of 120x40 it brings up its server, which answers; the server is stopped and anything
# left of Herdr is killed before the purge.
# Exit 0 when every check passes.
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
failures=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1${2:+: $2}"; failures=$((failures + 1)); }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

arch=$(dpkg --print-architecture) || { echo "test: no architecture from dpkg" >&2; exit 2; }
want=$(awk -v a="$arch" '$1 == a { print $3 }' /pkg/binary) || { echo "test: cannot read /pkg/binary" >&2; exit 2; }
[ -n "$want" ] || { echo "test: /pkg/binary has no line for $arch" >&2; exit 2; }
got=$(sha256sum /usr/bin/herdr | cut -d' ' -f1) || { echo "test: cannot read /usr/bin/herdr" >&2; exit 2; }
if [ "$got" = "$want" ]; then ok "the installed program is the release file for this architecture"
else bad "the installed program is the release file for this architecture" "sha256 $got, the release's $want"; fi

pkgver=$(dpkg-query -W -f '${Version}' herdr) || { echo "test: no version of herdr" >&2; exit 2; }
release=${pkgver%-*}
herdr --version >"$tmp/version" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 0 ] && [ "$(cat "$tmp/version")" = "herdr $release" ]; then ok "Herdr reports the package's upstream version"
else bad "Herdr reports the package's upstream version" "exit $rc, '$(head -c 200 "$tmp/version")', want 'herdr $release'"; fi

doc=/usr/share/doc/herdr/copyright
if grep -q '^License: Apache-2.0$' "$doc" && grep -q 'libghostty-vt' "$doc" && grep -q 'portable-pty' "$doc" &&
	grep -q '^License: Expat$' "$doc"; then ok "the copyright names Herdr's licence and the two vendored parts"
else bad "the copyright names Herdr's licence and the two vendored parts" "$doc"; fi

f=/usr/share/zsh/vendor-completions/_herdr
if [ "$(head -n 1 "$f" 2>/dev/null)" = '#compdef herdr' ]; then ok "zsh completion is shipped"
else bad "zsh completion is shipped" "$f"; fi
f=/usr/share/bash-completion/completions/herdr
if grep -q '^ *complete .*_herdr.* herdr$' "$f" 2>/dev/null; then ok "bash completion is shipped"
else bad "bash completion is shipped" "$f"; fi
f=/usr/share/fish/vendor_completions.d/herdr.fish
if grep -q '^complete -c herdr ' "$f" 2>/dev/null; then ok "fish completion is shipped"
else bad "fish completion is shipped" "$f"; fi

# Herdr in a terminal: script gives it a pty, sized before it starts (a pty of 0x0 is refused). Its
# server lives in $HOME/.config/herdr; it is asked until it answers, for 20 s at most.
home="$tmp/home"
mkdir -p "$home" && mkdir -m 0700 "$tmp/run"
export HOME="$home" XDG_RUNTIME_DIR="$tmp/run" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state" \
	TERM=xterm-256color SHELL=/bin/sh
(cd "$home" && timeout 60 script -qec 'stty rows 40 cols 120; exec herdr' "$tmp/screen" >/dev/null 2>&1) &
client=$!
up=no
i=0
while [ "$i" -lt 40 ]; do
	if herdr status server >"$tmp/status" 2>&1 && grep -q '^ *status: running$' "$tmp/status"; then up=yes; break; fi
	sleep 0.5
	i=$((i + 1))
done
if [ "$up" = yes ]; then ok "Herdr started in a terminal brings up its server"
else bad "Herdr started in a terminal brings up its server" "$(head -c 300 "$tmp/status")"; fi

herdr server stop >"$tmp/stop" 2>&1 || true
wait "$client" 2>/dev/null || true
# Any herdr process left (client or server): /proc, as the image has no pgrep.
left=
i=0
while [ "$i" -lt 20 ]; do
	left=
	for c in /proc/[0-9]*/comm; do
		[ "$(cat "$c" 2>/dev/null)" = herdr ] && left="$left ${c#/proc/}"
	done
	[ -z "$left" ] && break
	sleep 0.5
	i=$((i + 1))
done
# Nothing of Herdr may outlive the test into the purge: what is left is killed (not a check: how
# Herdr's server stops is Herdr's, and no break of this package reaches it).
[ -z "$left" ] || echo "herdr test: killed what the server stop left:$left"
for p in $left; do kill -9 "${p%/comm}" 2>/dev/null || true; done

echo "herdr test: $failures failed"
[ "$failures" = 0 ]
