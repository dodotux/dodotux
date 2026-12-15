#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests brand/tools/theme.py on a palette of its own: a copy of the tool runs in a throwaway root
# (the tool finds its root from where it lies) with a small palette, one template and its output.
# Each case breaks one thing and runs `theme.py --check`; it must refuse with the expected message,
# or pass where the case says so. Cases of a consumer's targets (--targets) add a second template and a
# targets file of their own. Cases of what the tool writes run write mode and read the output.
# The last case runs the check on this repository's own palette. Expected ratios were worked out
# apart from the tool (WCAG 2 by hand), coloured where a channel mix-up would show.
#
# Usage: brand/tools/test-theme.sh   exit 0 when every case behaves, 1 otherwise, 2 could not test
# Needs python3.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/../.." && pwd)
command -v python3 >/dev/null || { echo "test-theme: python3 is missing: tested nothing" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-theme.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
mkdir -p "$work/brand/tools" "$work/t"
cp "$root/brand/tools/theme.py" "$work/brand/tools/"
failures=0

# A clean fixture: every role used, the pair above its threshold, ANSI dark to light, output fresh.
# No consumer: args is empty.
reset() {
	args=
	rm -f "$work/t/b.in" "$work/t/b-light" "$work/t/c.json"
	cat >"$work/brand/palette.json" <<'EOF'
{
  "brand": { "dark": "#101010" },
  "variants": {
    "light": {
      "fg": { "color": "dark" },
      "bg": { "color": "#FFFFFF" },
      "tint": { "color": "#204060" },
      "ansi-black": { "color": "#000000" },
      "ansi-bright-black": { "color": "#555555" },
      "ansi-white": { "color": "#AAAAAA" },
      "ansi-bright-white": { "color": "#FFFFFF" }
    }
  },
  "pairs": { "light": [ ["fg", "bg", "text"] ] },
  "targets": [ { "template": "t/a.in", "output": "t/a-light", "variant": "light", "comment": "#" } ]
}
EOF
	printf '%s\n' '# a template' 'fg @@fg@@ on @@bg@@ tint @@tint@@' \
		'ansi @@ansi-black@@ @@ansi-bright-black@@ @@ansi-white@@ @@ansi-bright-white@@' >"$work/t/a.in"
	python3 "$work/brand/tools/theme.py" >/dev/null 2>"$work/err" ||
		{ echo "test-theme: the clean fixture does not build:" >&2; cat "$work/err" >&2; exit 2; }
}

# On top of the clean fixture: a consumer whose template t/b.in draws a role of its own, "deep", which
# the palette gives it; its targets file t/c.json; every output fresh; checks run with --targets.
consumer() {
	palette 'P["variants"]["light"]["deep"] = {"color": "#0E6E73"}; P["given"] = {"light": ["deep"]}'
	printf '%s\n' '# a consumer template' 'deep @@deep@@ on @@bg@@' >"$work/t/b.in"
	printf '%s\n' '{ "targets": [ { "template": "t/b.in", "output": "t/b-light", "variant": "light", "comment": "#" } ] }' >"$work/t/c.json"
	args="--targets t/c.json"
	write
}

# Write mode with the case's arguments, its outcome left to the check that follows.
write() {
	# shellcheck disable=SC2086 # args: words without spaces, split on purpose
	python3 "$work/brand/tools/theme.py" $args >/dev/null 2>&1 || true
}

# Change the palette with one python statement on P (the parsed JSON).
palette() {
	python3 -c 'import json, sys
p = sys.argv[1]
P = json.load(open(p))
exec(sys.argv[2])
json.dump(P, open(p, "w"))' "$work/brand/palette.json" "$1"
}

fail() {
	echo "FAIL $1"
	failures=$((failures + 1))
}

# <label> <want: pass|fail> <text the refusal must hold, or "" for a pass>
check() {
	# shellcheck disable=SC2086 # args: words without spaces, split on purpose
	python3 "$work/brand/tools/theme.py" --check $args >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$2" = pass ] && [ "$rc" = 0 ]; then
		echo "PASS $1"
	elif [ "$2" = fail ] && [ "$rc" = 1 ] && grep -qF -- "$3" "$work/out" && ! grep -q Traceback "$work/out"; then
		echo "PASS $1"
	else
		fail "$1 (exit $rc, wanted $2${3:+ with \"$3\"}): $(tail -n 3 "$work/out" | tr '\n' ' ')"
	fi
	reset
}

# <label> <line the output must hold, whole>: write mode, then read the output.
writes() {
	python3 "$work/brand/tools/theme.py" >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = 0 ] && grep -qxF -- "$2" "$work/t/a-light"; then
		echo "PASS $1"
	else
		fail "$1 (exit $rc, wanted the line \"$2\"): $(tail -n 3 "$work/out" | tr '\n' ' ')"
	fi
	reset
}

reset
check "the clean fixture passes" pass ""

# Contrast.
palette 'P["variants"]["light"]["fg"]["color"] = "#777777"'
check "text below 4.5 is refused with its ratio" fail "light: fg on bg = 4.48 < 4.5 (text)"
palette 'P["variants"]["light"]["fg"]["color"] = "#767676"'
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true # a new colour: a fresh output, or a refusal for check to show
check "text at 4.54 passes (the other side of the line)" pass ""
palette 'P["variants"]["light"]["fg"]["color"] = "#2E8B57"'
check "a coloured pair is judged with each channel's weight" fail "light: fg on bg = 4.25 < 4.5 (text)"
palette 'P["variants"]["light"]["fg"]["color"] = "#969696"; P["pairs"]["light"][0][2] = "graphic"'
check "a graphic below 3.0 is refused" fail "light: fg on bg = 2.96 < 3.0 (graphic)"

# Translucent colours: judged over what lies under them, or listed as decor.
printf '%s\n' 'x @@bg/40@@' >>"$work/t/a.in"
palette 'P["pairs"]["light"].append(["fg", "bg/40 over #204060", "text"])'
check "a translucent colour is judged over what lies under it" fail "light: fg on bg/40 over #204060 = 3.70 < 4.5 (text)"
printf '%s\n' 'x @@bg/40@@' >>"$work/t/a.in"
palette 'P["pairs"]["light"].append(["fg", "bg/40 over bg", "text"])'
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true
check "a translucent colour over a role that reads passes" pass ""
printf '%s\n' 'x @@bg/4a@@' >>"$work/t/a.in"
palette 'P["pairs"]["light"].append(["fg", "bg/4a over #ffffff", "text"])'
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true
check "a pair in small letters is read as in capitals" pass ""
printf '%s\n' 'x @@bg/40@@' >>"$work/t/a.in"
check "a translucent colour judged by no pair is refused" fail "bg/40 is translucent in light and judged by no pair"
printf '%s\n' 'x @@bg rgba 0.25@@' >>"$work/t/a.in"
check "an rgba opacity counts as its nearest /AA" fail "bg/40 is translucent in light and judged by no pair"
printf '%s\n' 'x @@bg/40@@' >>"$work/t/a.in"
palette 'P["alpha-decor"] = {"bg/40": "a shadow: nothing is drawn on it"}'
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true
check "a translucent colour listed as decor passes" pass ""
printf '%s\n' 'x @@bg/4a@@' >>"$work/t/a.in"
palette 'P["alpha-decor"] = {"bg/4a": "a shadow: nothing is drawn on it"}'
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true
check "a decor key in small letters is read as in capitals" pass ""
palette 'P["alpha-decor"] = {"bg/40": "a shadow"}'
check "a decor entry no template draws is refused" fail "alpha-decor: bg/40 is drawn by no template"
printf '%s\n' 'x @@bg/40@@' >>"$work/t/a.in"
palette 'P["alpha-decor"] = {"bg/40": ""}'
check "a decor entry without a reason is refused" fail "alpha-decor: each entry is"
palette 'P["pairs"]["light"].append(["fg", "bg/40 over bg", "text"])'
check "a pair of a translucency no template draws is refused" fail "pairs/light: bg/40 is drawn by no template of light"
palette 'P["pairs"]["light"].append(["fg", "bg/40 over ghost", "text"])'
check "a translucent colour over an unknown role is refused" fail "pairs/light: unknown role 'ghost'"
palette 'P["pairs"]["light"].append(["fg", "bg/40 on bg", "text"])'
check "a pair item that is neither a role nor role/AA over is refused" fail "'bg/40 on bg' is not a role or"
printf '%s\n' 'x @@bg rgba .@@' >>"$work/t/a.in"
check "an rgba opacity that is no number is refused" fail "opacity '.' of 'bg' is not a number from 0 to 1"
printf '%s\n' 'x @@bg alpha 7..3@@' >>"$work/t/a.in"
check "an alpha opacity that is no number is refused" fail "opacity '7..3' of 'bg' is not a number from 0 to 1"

# Shape of the palette.
palette 'P["pairs"]["light"].append(["fg", "nowhere", "text"])'
check "a pair naming an unknown role is refused" fail "pairs/light: unknown role 'nowhere'"
palette 'P["pairs"]["light"][0][2] = "body"'
check "a pair of an unknown kind is refused" fail "pairs/light: kind 'body' is not one of"
palette 'P["pairs"]["light"][0][2] = ["text"]'
check "a pair whose kind is not text is refused" fail "pairs/light: ['fg', 'bg', ['text']] is not [foreground, background, kind] as text"
palette 'P["pairs"]["light"].append(["fg", "bg"])'
check "a pair that is not three items is refused" fail "is not [foreground, background, kind]"
palette 'P["pairs"]["dusk"] = []'
check "pairs of an unknown variant are refused" fail "pairs/dusk: no such variant"
palette 'P["pairs"]["light"] = []'
check "a variant without pairs is refused" fail "pairs/light: no pairs"
palette 'P["targets"][0]["variant"] = "dusk"'
check "a target of an unknown variant is refused" fail "targets: t/a-light: no such variant 'dusk'"
palette 'P["targets"].append(dict(P["targets"][0]))'
check "an output listed twice is refused" fail "targets: t/a-light is listed twice"
palette 'P["targets"][0]["comment"] = 1'
check "a target field that is not text is refused" fail "needs template, output, variant and comment as text"
palette 'P["variants"]["light"]["spare"] = {"colour": "#123456"}'
check "a role without a colour is refused" fail "light/spare: no \"color\""
palette 'P["targets"][0]["template"] = "t/none.in"'
check "a missing template is refused" fail "targets: t/none.in does not exist"
python3 -c 'import sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write(s.replace("\"bg\": { \"color\": \"#FFFFFF\" },", 2 * "\"bg\": { \"color\": \"#FFFFFF\" },", 1))' "$work/brand/palette.json"
check "a key given twice is refused" fail "key 'bg' given twice"

# Form of the palette, checked whole before anything else.
palette 'P["targets"] = ["t/a.in"]'
check "a target that is not an object is refused" fail "targets: 't/a.in' needs template, output, variant and comment as text"
palette 'P["variants"]["light"] = ["fg"]'
check "a variant that is not an object is refused" fail "variants/light: not an object of roles"
palette 'P["pairs"]["light"] = "fg on bg"'
check "pairs that are not a list are refused" fail "pairs/light: not a list of pairs"
palette 'del P["brand"]'
check "a palette without brand colours is refused" fail "brand: missing or not an object"
palette 'P["targets"] = {}'
check "targets that are not a list are refused" fail "targets: missing or not a list"
palette 'P["brand"]["dark"] = 16'
check "a brand colour that is not text is refused" fail "brand/dark: 16 is not #RRGGBB"
printf '[]\n' >"$work/brand/palette.json"
check "a palette that is not an object is refused" fail "palette: not an object"

# ANSI order.
palette 'P["variants"]["light"]["ansi-white"]["color"] = "#222222"'
check "ANSI white darker than bright black is refused" fail "light: ansi-bright-black must be darker than ansi-white"
palette 'P["variants"]["light"]["ansi-black"]["color"] = "#555555"'
check "ANSI black as light as bright black is refused" fail "light: ansi-black must be darker than ansi-bright-black"
palette 'P["variants"]["light"]["ansi-bright-white"]["color"] = "#999999"'
check "ANSI bright white darker than white is refused" fail "light: ansi-white must be darker than ansi-bright-white"

# Templates.
for lit in '#a1b2c3' '#abc' '#a1b2c3d4' '#FFFFFFFFFFFF' 'rgb(1,2,3)' 'rgba(1,2,3,1)' 'hsl(0,0%,0%)' \
	'hsla(0,0%,0%,1)' 'hwb(0 0% 0%)' 'lab(0 0 0)' 'lch(0 0 0)' 'oklab(0 0 0)' 'oklch(0 0 0)' \
	'color-mix(in srgb, red, blue)' 'color(srgb 0 0 0)' 'alpha(@x, 0.5)' 'shade(@x, 1.1)' \
	'mix(@x, @y, 0.5)' 'lighter(@x)' 'darker(@x)'; do
	printf 'x %s\n' "$lit" >>"$work/t/a.in"
	check "a colour literal $lit in a template is refused" fail "colour literal '${lit%%[(0-9]*}"
done
printf '%s\n' 'x #deadline #taskbar' >>"$work/t/a.in"
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true
check "a CSS id that starts with hex letters is not a colour" pass ""
printf '%s\n' 'x shade (@x, 1.1)' >>"$work/t/a.in"
check "a GTK function with a space before its bracket is refused" fail "colour literal 'shade ('"
printf '%s\n' 'x @@Bad@@' >>"$work/t/a.in"
check "a malformed token is refused" fail "malformed token"
printf '%s\n' 'x @@nope@@' >>"$work/t/a.in"
check "a template naming an unknown role is refused" fail "unknown role 'nope'"
palette 'P["variants"]["light"]["spare"] = {"color": "#123456"}'
check "a role no template uses is refused" fail "light/spare: role used by no template"
palette 'P["variants"]["light"]["fg"]["color"] = "ghost"'
check "a role pointing to a missing brand colour is refused" fail "light/fg: 'ghost' is neither"
palette 'P["brand"]["dark"] = "#10101"'
check "a brand colour that is not #RRGGBB is refused" fail "brand/dark: '#10101' is not #RRGGBB"
palette 'P["brand"]["dark"] = "#GGGGGG"'
check "a brand colour of letters beyond F is refused by name" fail "brand/dark: '#GGGGGG' is not #RRGGBB"
palette 'P["brand"]["dark"] = "#101010\n"'
check "a brand colour with a trailing newline is refused" fail "brand/dark: '#101010\\n' is not #RRGGBB"
palette 'P["variants"]["light"]["bg"]["color"] = "#FFFFFF\n"'
check "a role colour with a trailing newline is refused" fail "light/bg: '#FFFFFF"

# Outputs.
printf '%s\n' 'edited by hand' >>"$work/t/a-light"
check "an output edited by hand is refused as out of date" fail "t/a-light is out of date"
rm "$work/t/a-light"
check "a missing output is refused as out of date" fail "t/a-light is out of date"
rm "$work/t/a-light"
printf '%s\n' 'x @@nope@@' >>"$work/t/a.in"
python3 "$work/brand/tools/theme.py" >/dev/null 2>&1 || true
if [ -e "$work/t/a-light" ]; then fail "write mode with a refusal writes nothing"; else echo "PASS write mode with a refusal writes nothing"; fi
reset
palette 'P["variants"]["light"]["tint"]["color"] = "#a1b2c3"'
writes "a role colour is written in capitals" "fg #101010 on #FFFFFF tint #A1B2C3"
printf '%s\n' 'x @@tint/aa@@' >>"$work/t/a.in"
palette 'P["alpha-decor"] = {"tint/AA": "a shadow: nothing is drawn on it"}'
writes "a hex opacity is written in capitals" "x #204060AA"
printf '%s\n' 'x @@tint rgba 0.5@@' >>"$work/t/a.in"
palette 'P["alpha-decor"] = {"tint/80": "a shadow: nothing is drawn on it"}'
writes "rgba keeps the channels in order" "x rgba(32,64,96,0.5)"
printf '%s\n' 'x @@tint alpha 0.9@@' >>"$work/t/a.in"
palette 'P["alpha-decor"] = {"tint/E6": "a shadow: nothing is drawn on it"}'
writes "alpha writes the opacity alone, counted as /E6" "x 0.9"
palette 'P["targets"][0]["comment"] = "<!--"'
writes "an XML template gets an XML stamp" "<!-- Generated by brand/tools/theme.py from a.in and brand/palette.json; do not edit. -->"

# A consumer's targets: what the palette gives, checked from both sides.
consumer
check "a consumer's targets, what only they draw given, pass" pass ""
consumer
args=
check "the palette alone passes: a given role is no unused role" pass ""
consumer
palette 'P["given"]["light"].append("fg")'
check "a given role the palette's own templates draw is refused" fail "given/light: fg is drawn by the palette's own templates; remove it from given"
consumer
palette 'P["given"]["light"] = []'
check "a role only the consumer draws, not given, is refused" fail "given/light: deep is drawn only by templates of t/c.json; add it to given"
consumer
palette 'P["variants"]["light"]["spare"] = {"color": "#123456"}; P["given"]["light"].append("spare")'
check "a given role the consumer does not draw is refused" fail "given/light: spare is drawn by no template of t/c.json; remove it from given"
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/b.in"
palette 'P["given"]["light"].append("bg/40"); P["pairs"]["light"].append(["fg", "bg/40 over bg", "text"])'
write
check "a translucency only the consumer draws, given and judged, passes" pass ""
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/b.in"
palette 'P["given"]["light"].append("bg/40"); P["pairs"]["light"].append(["fg", "bg/40 over bg", "text"])'
args=
check "the palette alone keeps the pair of a given translucency" pass ""
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/b.in"
palette 'P["given"]["light"].append("bg/40"); P["alpha-decor"] = {"bg/40": "a shadow: nothing is drawn on it"}'
args=
check "the palette alone keeps the decor of a given translucency" pass ""
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/b.in"
palette 'P["given"]["light"].append("bg/40")'
write
check "a translucency the consumer draws and no pair judges is refused" fail "bg/40 is translucent in light and judged by no pair"
consumer
printf '%s\n' 'x @@bg/4A@@' >>"$work/t/b.in"
palette 'P["given"]["light"].append("bg/4a"); P["alpha-decor"] = {"bg/4A": "a shadow: nothing is drawn on it"}'
write
check "a given translucency in small letters is read as in capitals" pass ""
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/b.in"
palette 'P["given"]["light"].append("bg/40")'
args=
check "the palette alone asks that a given translucency is judged" fail "given/light: bg/40 is translucent in light and judged by no pair"
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/a.in"
palette 'P["given"]["light"].append("bg/40"); P["pairs"]["light"].append(["fg", "bg/40 over bg", "text"])'
write
check "a given translucency the palette's own templates draw is refused" fail "given/light: bg/40 is drawn by the palette's own templates; remove it from given"
consumer
printf '%s\n' 'x @@bg/40@@' >>"$work/t/b.in"
palette 'P["pairs"]["light"].append(["fg", "bg/40 over bg", "text"])'
write
check "a translucency only the consumer draws, not given, is refused" fail "given/light: bg/40 is drawn only by templates of t/c.json; add it to given"
consumer
printf '%s\n' '{ "targets": [], "pairs": {} }' >"$work/t/c.json"
check "a targets file with a key besides targets and about is refused" fail "t/c.json: unknown key 'pairs'"
consumer
palette 'P["given"] = ["deep"]'
check "given that is not an object of lists is refused" fail "given: each variant is a list"
consumer
palette 'P["given"]["dusk"] = []'
check "given of an unknown variant is refused" fail "given/dusk: no such variant"
consumer
palette 'P["given"]["light"].append("deep over bg")'
check "a given entry that is neither role nor role/AA is refused" fail "given/light: 'deep over bg' is not a role or role/AA"
consumer
palette 'P["given"]["light"].append("ghost")'
check "a given entry naming an unknown role is refused" fail "given/light: unknown role 'ghost'"
consumer
palette 'P["given"]["light"].append("deep")'
check "a given entry listed twice is refused" fail "given/light: deep is listed twice"
consumer
printf '[]\n' >"$work/t/c.json"
check "a targets file without a list of targets is refused" fail "t/c.json: targets: missing or not a list"
consumer
printf '%s\n' '{ "targets": [ "t/b.in" ] }' >"$work/t/c.json"
check "a consumer target that is not an object is refused" fail "t/c.json: targets: 't/b.in' needs template, output, variant and comment as text"
consumer
rm "$work/t/c.json"
check "a missing targets file is refused by its name" fail "t/c.json: [Errno 2]"
consumer
printf '{\n' >"$work/t/c.json"
check "a targets file that is no JSON is refused by its name" fail "t/c.json: Expecting"
consumer
sed 's/"variant": "light"/"variant": "dusk"/' "$work/t/c.json" >"$work/t/c2" && mv "$work/t/c2" "$work/t/c.json"
check "a consumer target of an unknown variant is refused" fail "targets: t/b-light: no such variant 'dusk'"
consumer
sed 's|"output": "t/b-light"|"output": "t/a-light"|' "$work/t/c.json" >"$work/t/c2" && mv "$work/t/c2" "$work/t/c.json"
check "a consumer output the palette lists too is refused" fail "targets: t/a-light is listed twice"
consumer
sed 's|"template": "t/b.in"|"template": "t/none.in"|' "$work/t/c.json" >"$work/t/c2" && mv "$work/t/c2" "$work/t/c.json"
check "a missing consumer template is refused" fail "targets: t/none.in does not exist"
consumer
printf '%s\n' 'x @@nope@@' >>"$work/t/b.in"
check "a consumer template naming an unknown role is refused" fail "t/b.in: unknown role 'nope'"
consumer
printf '%s\n' 'edited by hand' >>"$work/t/b-light"
check "a stale consumer output is refused, and the fix names the targets file" fail "t/b-light is out of date: run python3 brand/tools/theme.py --targets t/c.json"
consumer
rm -f "$work/t/b-light"
write
if grep -qxF 'deep #0E6E73 on #FFFFFF' "$work/t/b-light" 2>/dev/null; then echo "PASS write mode writes the consumer's outputs too"
else fail "write mode writes the consumer's outputs too"; fi
reset
for bad in '--bogus' '--targets' '--check --check' '--targets t/c.json --targets t/c.json'; do
	# shellcheck disable=SC2086 # bad: words without spaces, split on purpose
	python3 "$work/brand/tools/theme.py" $bad >"$work/out" 2>&1 && rc=0 || rc=$?
	if [ "$rc" = 2 ] && grep -q '^usage: theme.py' "$work/out"; then echo "PASS arguments '$bad' are a usage error"
	else fail "arguments '$bad' are a usage error (exit $rc)"; fi
done

python3 "$root/brand/tools/theme.py" --check --targets brand/theme-targets.json >"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 0 ]; then echo "PASS this repository's palette passes, with its targets"
else fail "this repository's palette passes, with its targets (exit $rc): $(tail -n 3 "$work/out" | tr '\n' ' ')"; fi
python3 "$root/brand/tools/theme.py" --check >"$work/out" 2>&1 && rc=0 || rc=$?
if [ "$rc" = 0 ]; then echo "PASS this repository's palette passes alone, as Chamarel will check it"
else fail "this repository's palette passes alone, as Chamarel will check it (exit $rc): $(tail -n 3 "$work/out" | tr '\n' ' ')"; fi

echo "test-theme: $failures failed"
[ "$failures" = 0 ]
