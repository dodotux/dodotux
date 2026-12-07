#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests tools/needles.py on a tree of its own: a copy of the tool in a throwaway root (it finds the
# root from where it lies), a small script calc.sh and its test test-calc.sh, and needle files for
# each outcome the tool knows (red, GREEN, twice, MISS, NO TEST) and each refusal of a needle file.
#
# Usage: tools/test-needles.sh   exit 0 when every case behaves, 1 otherwise, 2 could not test
# Needs python3.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
command -v python3 >/dev/null || { echo "test-needles: python3 is missing: tested nothing" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-needles.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }

r=$work/root
mkdir -p "$r/tools" "$r/t" "$work/tmp"
cp "$root/tools/needles.py" "$r/tools/"
cat >"$r/t/calc.sh" <<'EOF'
#!/bin/sh
case $1 in
add) echo $(($2 + $3)) ;;
neg) echo $((0 - $2)) ;;
*) echo "calc: unknown operation" >&2; exit 2 ;;
esac
EOF
cat >"$r/t/test-calc.sh" <<'EOF'
#!/bin/sh
here=$(cd "$(dirname "$0")" && pwd)
f=0
c() { got=$("$here/calc.sh" $2 2>/dev/null) || got=refused; if [ "$got" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1"; f=$((f + 1)); fi; }
c "adds" "add 2 3" 5
c "negates" "neg 4" -4
c "refuses an unknown operation" "mul 2 3" refused
# --- slow
sleep "${SLOW:-0}"
# --- end
[ "$f" = 0 ]
EOF
printf '#!/bin/sh\nexit 2\n' >"$r/t/cannot.sh"
# shellcheck disable=SC2016 # the script is text; $! and $TMPDIR are the hanging test's
# The hanging test keeps its sleep as a child: a timeout must stop the whole group, not one process.
printf '#!/bin/sh\nsleep 60 &\necho $! >"$TMPDIR/../slow.pid"\nwait\n' >"$r/t/hang.sh"
chmod +x "$r/t/calc.sh" "$r/t/test-calc.sh" "$r/t/cannot.sh" "$r/t/hang.sh"

# <label> <want exit> <want: grep -F patterns of the output, "pattern=count;..."> <needle file body> [args]
run() {
	label=$1 want=$2 pats=$3
	printf '%s\n' "$4" >"$work/n.json"
	shift 4
	TMPDIR=$work/tmp SLOW=${slow:-0} python3 "$r/tools/needles.py" "$work/n.json" "$@" >"$work/out" 2>"$work/err" && rc=0 || rc=$?
	why=
	[ "$rc" = "$want" ] || why="exit $rc, want $want"
	rest=$pats
	while [ -n "$rest" ]; do
		item=${rest%%;*}
		if [ "$item" = "$rest" ]; then rest=; else rest=${rest#*;}; fi
		n=$(grep -c -F -- "${item%=*}" "$work/out") || n=0
		[ "$n" = "${item##*=}" ] || why="$why; '${item%=*}' $n times, want ${item##*=}"
	done
	left=$(find "$work/tmp" -mindepth 1 -maxdepth 1 -name 'needle.*' | wc -l)
	[ "$left" = 0 ] || why="$why; $left copies left behind"
	if [ -z "$why" ]; then ok "$label"; else bad "$label: $why; err: $(tail -n 2 "$work/err" | tr '\n' ' ')"; fi
}
head='"test": "t/test-calc.sh", "copy": ["t/calc.sh", "t/test-calc.sh"]'
# shellcheck disable=SC2016 # JSON with shell code in it, kept literal
red='{"file": "t/calc.sh", "old": "$(($2 + $3))", "new": "$(($2 - $3))", "check": "adds", "what": "add subtracts"}'
quiet='{"file": "t/calc.sh", "old": "calc: unknown operation", "new": "calc: ?", "check": "refuses an unknown operation"}'

echo "== outcomes"
run "a break its check sees: red, exit 0" 0 "| 1 | t/calc.sh | add subtracts | adds | red=1;needles: 1 red, 0 twice, 0 GREEN, 0 MISS, 0 NO TEST=1" "{$head, \"needles\": [$red]}"
run "a break no check sees: GREEN, exit 1" 1 "| GREEN (=1" "{$head, \"needles\": [$quiet]}"
run "red, but not on its own check: GREEN" 1 "| GREEN (=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"\$((\$2 + \$3))\", \"new\": \"0\", \"check\": \"negates\"}]}"
run "green and marked twice: twice, exit 0, with its reason" 0 "| twice (stderr is not looked at)=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"calc: unknown operation\", \"new\": \"calc: ?\", \"check\": \"refuses\", \"twice\": \"stderr is not looked at\"}]}"
run "old not in the file: MISS, exit 1" 1 "| MISS (old occurs 0 times)=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"nowhere\", \"new\": \"x\", \"check\": \"adds\"}]}"
run "old twice in the file: MISS" 1 "| MISS (old occurs 2 times)=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"\$2\", \"new\": \"1\", \"check\": \"adds\"}]}"
run "a test that exits 2: NO TEST, exit 2" 2 "| NO TEST (the test exited 2=1" '{"test": "t/cannot.sh", "copy": ["t/calc.sh", "t/cannot.sh"], "needles": [{"file": "t/calc.sh", "old": "add)", "new": "plus)", "check": "adds"}]}'
started=$(date +%s)
run "a test past --timeout: NO TEST, exit 2" 2 "| NO TEST (ran past 2 s)=1" '{"test": "t/hang.sh", "copy": ["t/calc.sh", "t/hang.sh"], "needles": [{"file": "t/calc.sh", "old": "add)", "new": "plus)", "check": "adds"}]}' --timeout 2
took=$(($(date +%s) - started))
if [ "$took" -lt 20 ]; then ok "... and it ends at the timeout (${took} s)"; else bad "... and it ends at the timeout: ${took} s"; fi
pid=$(cat "$work/tmp/slow.pid" 2>/dev/null) || pid=
if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then ok "... and its processes are gone"; else bad "... and its processes are gone: pid '$pid' lives on"; fi

echo "== trim, order, --only"
slow=60
run "a trim cuts the slow part out of the test's copy: red, quickly" 0 "| red (=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"\$((\$2 + \$3))\", \"new\": \"0\", \"check\": \"adds\", \"trim\": {\"from\": \"# --- slow\\n\", \"to\": \"# --- end\\n\"}}]}" --timeout 20
run "trim markers not in the test: MISS" 1 "| MISS (trim markers=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"\$((\$2 + \$3))\", \"new\": \"0\", \"check\": \"adds\", \"trim\": {\"from\": \"# --- nowhere\\n\", \"to\": \"# --- end\\n\"}}]}"
slow=
run "five at once: rows in file order" 0 "| 1 | =1;| 2 | =1;| 3 | =1;| 4 | =1;| 5 | =1;needles: 5 red=1" "{$head, \"needles\": [$red, $red, $red, $red, $red]}" -j 4
if [ "$(grep -o '^| [0-9]' "$work/out" | tr -d '| \n')" = 12345 ]; then ok "... and in that order"; else bad "... and in that order: $(grep -o '^| [0-9]' "$work/out" | tr -d '| \n')"; fi
run "a failed check marked as the file says (fail): red" 0 "| red (=1" "{$head, \"fail\": \"PASS\", \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"calc: unknown operation\", \"new\": \"calc: ?\", \"check\": \"negates\"}]}"
run "a | in a needle's words keeps the table's columns" 0 "a\\|b=1" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"\$((\$2 + \$3))\", \"new\": \"0\", \"check\": \"adds\", \"what\": \"a|b\"}]}"
run "--only runs the needles named" 0 "| 2 | =1;| 1 | =0;| 3 | =0" "{$head, \"needles\": [$quiet, $red, $quiet]}" --only 2

echo "== refusals"
# ../x exists beside the root, so only the refusal stands between that path and a copy of it.
: >"$work/x"
run "not JSON: refused" 2 "| =0" "{$head,"
run "no needles: refused" 2 "| =0" "{$head, \"needles\": []}"
run "a needle without check: refused" 2 "| =0" "{$head, \"needles\": [{\"file\": \"t/calc.sh\", \"old\": \"a\", \"new\": \"b\"}]}"
run "a path out of the repository: refused" 2 "| =0" '{"test": "t/test-calc.sh", "copy": ["../x", "t/calc.sh", "t/test-calc.sh"], "needles": [{"file": "t/calc.sh", "old": "a", "new": "b", "check": "c"}]}'
run "an absolute path: refused" 2 "| =0" '{"test": "t/test-calc.sh", "copy": ["/etc/hostname", "t/calc.sh", "t/test-calc.sh"], "needles": [{"file": "t/calc.sh", "old": "a", "new": "b", "check": "c"}]}'
run "a needle's file not copied: refused" 2 "| =0" '{"test": "t/test-calc.sh", "copy": ["t/test-calc.sh"], "needles": [{"file": "t/calc.sh", "old": "add)", "new": "b", "check": "adds"}]}'
run "a test not copied: refused" 2 "| =0" '{"test": "t/test-calc.sh", "copy": ["t/calc.sh"], "needles": [{"file": "t/calc.sh", "old": "add)", "new": "b", "check": "adds"}]}'
run "--only naming a needle the file lacks: refused" 2 "| =0" "{$head, \"needles\": [$red]}" --only 4

echo "== $failures failed"
[ "$failures" = 0 ]
