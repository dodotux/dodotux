#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
"""Fill the theme templates from the palette roles.

Run:    python3 tools/theme.py [--check] [--targets FILE | --consumer FILE]
        without --check: write every target; with it: write nothing, exit 1 if a rule is broken
        --targets FILE: more targets, checked and written with the palette's own; a relative
        FILE, and every template and output it names, is taken from the root of Chamarel, never
        from the working directory, so it serves only targets inside this tree
        --consumer FILE: a program outside Chamarel, with a copy of a release's palette.json and
        tools/theme.py side by side: FILE, and every template and output it names, is taken from
        the working directory; only its targets are read and written, never the palette's own
Input:  palette.json beside tools/ (brand colours, roles, pairs, the palette's own targets), the
        consumer's targets file when given, and the targets' *.in templates
Output: the targets' output files, e.g. theme/labwc/frames-light (stdlib only)
Exit:   0 passed or written, 1 a rule is broken (nothing written), 2 a usage error

The palette belongs to Chamarel; programs outside it (a terminal, a login screen) take its roles
through a targets file of their own: {"targets": [...]}, each as in the palette ("about" may say
what it is; any other key is refused). "given" in the palette names, per variant, what only
consumers' templates draw, roles and translucent role/AA alike: the palette keeps their colours
and their pairs, and a check of the palette alone does not call them unused, yet still asks that
a given translucency is judged by a pair or listed in alpha-decor, as if it were drawn. A given entry that the palette's own templates draw is refused. With --targets,
given must hold exactly what the consumer draws and the palette's templates do not: an entry
missing or left over is refused.

With --consumer the palette's own templates are not there to read, and need not be: the check of a
release here (without --consumer) makes sure that, in each variant, every role, every translucency
a pair of that variant judges and every alpha-decor entry of it is drawn by the palette's own templates
or given, and that nothing given
is drawn by them. So the consumer's check asks the rest: each given entry is drawn by its templates;
each translucency they draw in a variant is judged by a pair or an alpha-decor entry of that
variant; every pair reaches its contrast; every output is fresh. "Used by no
template" and "drawn by no template" are left to the check of the release. given is written for one
consumer, Dodotux: it must hold exactly what that consumer draws and the palette does not.

The palette's form is checked first, whole (objects, lists and text where they belong); a palette
of the wrong form is refused by name before anything is computed from it.

A template names roles, never colours:
    @@primary@@           #0E6E73
    @@shadow/66@@         #0E262066   (hex alpha appended, for labwc)
    @@primary rgba 0@@    rgba(14,110,115,0)   (for GTK CSS, which has no #RRGGBBAA)
    @@term-bg alpha 0.9@@ 0.9         (the opacity alone, for a program that takes it apart)

--check fails when a template holds a colour literal, names an unknown role, a role is used
by no template, a role points to a missing brand colour, or an output differs from what the
templates give (someone edited a generated file, or forgot to run this tool). Write mode
refuses the same way and then writes nothing.

Both modes also check contrast (WCAG 2): "pairs" lists, per variant, [foreground, background,
kind] of colours drawn on each other, and each pair must reach its kind's ratio: "text" 4.5 (body
text), "graphic" 3.0 (symbols, borders, focus marks). Every variant has pairs. A colour in a pair
is a role, or a translucent role over what lies under it: "title-fg/33 over title-on" (a role or
#RRGGBB under it; an opacity given as 0.9 counts as its nearest /AA, here /E6). A role drawn
translucent is never judged as if it were solid: every translucent use in a template (role and
opacity) is judged by a pair over what lies under it, or is listed in "alpha-decor" under its variant
with the reason
nothing has to read on it (a shadow, a fade). A pair or a decor entry no template draws is refused.
The pairs are a list people keep, not a model of what is drawn on what: the tool checks every pair
it is given and that each translucency is judged at least once, never that the list is complete
(a colour drawn on two backgrounds needs a pair for each). Review reads the list.
Where a variant has terminal roles, ANSI black, bright black, white and bright white must go from
dark to light in that order, or programs that draw black on white (mc, htop, status lines) lose
their text.
"""
import json
import re
import shlex
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PALETTE = ROOT / "palette.json"

HEX = re.compile(r"#[0-9A-Fa-f]{6}")  # always fullmatch: "$" would let a trailing newline through
TOKEN = re.compile(r"@@([a-z][a-z0-9-]*)(?:/([0-9A-Fa-f]{2})|\s+(rgba|alpha)\s+([0-9.]+))?@@")
GIVEN = re.compile(r"([a-z][a-z0-9-]*)(?:/([0-9A-Fa-f]{2}))?")
OPACITY = re.compile(r"0|1|0?\.[0-9]+|1\.0+")
# A colour in a pair: a role, or a translucent role over a role or #RRGGBB.
ITEM = re.compile(r"([a-z][a-z0-9-]*)(?:/([0-9A-Fa-f]{2}) over (#[0-9A-Fa-f]{6}|[a-z][a-z0-9-]*))?")
# Colour literals a template must not hold. "#taskbar" is a CSS id, not a colour: a hex run
# counts only when no name character follows it. Any length: GTK and xfce also read 12 digits.
# GTK's own functions make a colour from a role that no pair would judge. GTK 3 reads a function
# with a space before "(" too, so one is refused with or without it; comments are checked as well,
# so a colour word before a bracket in prose ("the text color (…)") is refused: write it otherwise.
LITERAL = re.compile(r"#[0-9A-Fa-f]{3,}(?![0-9A-Za-z_-])"
                     r"|\b(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color-mix|color"
                     r"|alpha|shade|mix|lighter|darker)\s*\(")
# Least contrast per kind of pair (WCAG 2: 1.4.3 for text, 1.4.11 for graphics).
KINDS = {"text": 4.5, "graphic": 3.0}
# Dark to light, as terminal programs expect whatever the background.
ANSI_ORDER = ("ansi-black", "ansi-bright-black", "ansi-white", "ansi-bright-white")


def no_duplicates(pairs: list) -> dict:
    keys = [k for k, _ in pairs]
    for k in keys:
        if keys.count(k) > 1:
            raise ValueError(f"key '{k}' given twice")
    return dict(pairs)


def resolve_roles(palette: dict, variant: str, errors: list) -> dict:
    brand = palette["brand"]
    roles = {}
    for name, role in palette["variants"][variant].items():
        value = role["color"]
        if not HEX.fullmatch(value):
            if value not in brand:
                errors.append(f"{variant}/{name}: {value!r} is neither a hex colour nor a brand colour")
                continue
            value = brand[value]
            if not HEX.fullmatch(value):
                continue  # the brand colour is refused on its own line
        roles[name] = value.upper()
    return roles


def luminance(hex6: str) -> float:
    """Relative luminance of #RRGGBB (WCAG 2, IEC sRGB)."""
    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(int(hex6[i:i + 2], 16)) for i in (1, 3, 5))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a: str, b: str) -> float:
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def over(top: str, alpha: str, under: str) -> str:
    """#RRGGBB of top at opacity alpha (hex AA) laid over under, as a compositor blends them."""
    a = int(alpha, 16) / 255
    t = [int(top[i:i + 2], 16) for i in (1, 3, 5)]
    u = [int(under[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(x * a + y * (1 - a)):02X}" for x, y in zip(t, u))


def opacity_hex(value: str) -> str:
    return f"{round(float(value) * 255):02X}"


def check_targets_form(targets, where: str, errors: list) -> None:
    for t in targets:
        if not (isinstance(t, dict) and all(isinstance(t.get(k), str) for k in ("template", "output", "variant", "comment"))):
            errors.append(f"{where}: {t!r} needs template, output, variant and comment as text")


def check_form(p, errors: list) -> None:
    """The palette's form, whole: what every later step takes for granted."""
    if not isinstance(p, dict):
        errors.append("palette: not an object")
        return
    for key, kind, what in (("brand", dict, "an object"), ("variants", dict, "an object"),
                            ("pairs", dict, "an object"), ("targets", list, "a list")):
        if not isinstance(p.get(key), kind):
            errors.append(f"{key}: missing or not {what}")
    if errors:
        return
    for name, value in p["brand"].items():
        if not isinstance(value, str):
            errors.append(f"brand/{name}: {value!r} is not #RRGGBB")
    for variant, roles in p["variants"].items():
        if not isinstance(roles, dict):
            errors.append(f"variants/{variant}: not an object of roles")
            continue
        for name, role in roles.items():
            if not (isinstance(role, dict) and isinstance(role.get("color"), str)):
                errors.append(f"{variant}/{name}: no \"color\"")
    for variant, items in p["pairs"].items():
        if not isinstance(items, list):
            errors.append(f"pairs/{variant}: not a list of pairs")
            continue
        for pair in items:
            if not (isinstance(pair, list) and len(pair) == 3 and all(isinstance(x, str) for x in pair)):
                errors.append(f"pairs/{variant}: {pair!r} is not [foreground, background, kind] as text")
    check_targets_form(p["targets"], "targets", errors)
    given = p.get("given", {})
    if not isinstance(given, dict) or not all(isinstance(v, list) and all(isinstance(x, str) for x in v)
                                              for v in given.values()):
        errors.append("given: each variant is a list of \"role\" or \"role/AA\" as text")
    decor = p.get("alpha-decor", {})
    if not isinstance(decor, dict) or not all(
            isinstance(items, dict) and all(isinstance(why, str) and why.strip() for why in items.values())
            for items in decor.values()):
        errors.append("alpha-decor: each variant is an object of \"role/AA\": \"why nothing has to read on it\"")


def read_given(palette: dict, roles: dict, errors: list) -> dict:
    """Per variant, the set of given entries, a translucency as role/AA in capitals."""
    given = {v: set() for v in roles}
    for variant, items in palette.get("given", {}).items():
        if variant not in roles:
            errors.append(f"given/{variant}: no such variant")
            continue
        for item in items:
            m = GIVEN.fullmatch(item)
            if not m:
                errors.append(f"given/{variant}: {item!r} is not a role or role/AA")
                continue
            if m.group(1) not in roles[variant]:
                errors.append(f"given/{variant}: unknown role '{m.group(1)}'")
                continue
            key = m.group(1) + (f"/{m.group(2).upper()}" if m.group(2) else "")
            if key in given[variant]:
                errors.append(f"given/{variant}: {key} is listed twice")
            given[variant].add(key)
    return given


def check_given(given: dict, own: tuple, consumer: tuple, source: str, errors: list) -> None:
    """own and consumer: (used, drawn) of the palette's templates and of the consumer's (or None).
    own None (--consumer): the palette's templates are not read; what they draw is the release's to
    check, so only what the consumer draws is asked of given."""
    for variant, entries in given.items():
        if own is None:
            theirs = consumer[0][variant] | set(consumer[1][variant])
            for e in sorted(entries - theirs):
                errors.append(f"given/{variant}: {e} is drawn by no template of {source}; remove it from given")
            continue
        mine = own[0][variant] | set(own[1][variant])
        for e in sorted(entries & mine):
            errors.append(f"given/{variant}: {e} is drawn by the palette's own templates; remove it from given")
        if consumer is None:
            continue
        theirs = consumer[0][variant] | set(consumer[1][variant])
        for e in sorted(theirs - mine - entries):
            errors.append(f"given/{variant}: {e} is drawn only by templates of {source}; add it to given")
        for e in sorted(entries - mine - theirs):
            errors.append(f"given/{variant}: {e} is drawn by no template of {source}; remove it from given")


def check_shape(palette: dict, roles: dict, targets: list, errors: list) -> None:
    """Pairs and targets that name what does not exist: refused before anything is computed."""
    pairs = palette.get("pairs", {})
    for variant in roles:
        if not pairs.get(variant):
            errors.append(f"pairs/{variant}: no pairs: every variant is checked for contrast")
    for variant, items in pairs.items():
        if variant not in roles:
            errors.append(f"pairs/{variant}: no such variant")
            continue
        for pair in items:
            if pair[2] not in KINDS:
                errors.append(f"pairs/{variant}: kind {pair[2]!r} is not one of {', '.join(KINDS)}")
            for item in pair[:2]:
                m = ITEM.fullmatch(item)
                if not m:
                    errors.append(f"pairs/{variant}: {item!r} is not a role or 'role/AA over role or #RRGGBB'")
                    continue
                for name in (m.group(1), m.group(3)):
                    if name and not name.startswith("#") and name not in roles[variant]:
                        errors.append(f"pairs/{variant}: unknown role '{name}'")
    seen = set()
    for t in targets:
        if t["variant"] not in roles:
            errors.append(f"targets: {t['output']}: no such variant '{t['variant']}'")
        if t["output"] in seen:
            errors.append(f"targets: {t['output']} is listed twice: one output, one template and variant")
        seen.add(t["output"])


def colour(item: str, r: dict) -> tuple:
    """(#RRGGBB, "role/AA" or None) of a pair item already checked by check_shape."""
    name, alpha, under = ITEM.fullmatch(item).groups()
    if not alpha:
        return r[name], None
    alpha = alpha.upper()
    return over(r[name], alpha, under if under.startswith("#") else r[under]), f"{name}/{alpha}"


def check_pairs(palette: dict, roles: dict, drawn: dict, given: dict, errors: list, whole: bool = True) -> None:
    """whole False (--consumer): drawn holds the consumer's templates alone, so a pair or a decor entry
    they do not draw may be the palette's own; that is left to the check of the release."""
    # Per variant, as the pairs: decor keys in either case, as pair items: the opacity in capitals, as
    # templates are read.
    decor = {variant: {re.sub(r"/([0-9a-f]{2})$", lambda m: "/" + m.group(1).upper(), k): why
                       for k, why in items.items()}
             for variant, items in palette.get("alpha-decor", {}).items()}
    for variant, pairs in palette.get("pairs", {}).items():
        judged = set()
        for fg, bg, kind in pairs:
            (a, ka), (b, kb) = colour(fg, roles[variant]), colour(bg, roles[variant])
            for k in (ka, kb):
                if whole and k and k not in drawn[variant] and k not in given[variant]:
                    errors.append(f"pairs/{variant}: {k} is drawn by no template of {variant}; remove the pair")
                judged.add(k)
            ratio = contrast(a, b)
            if ratio < KINDS[kind]:
                errors.append(f"{variant}: {fg} on {bg} = {ratio:.2f} < {KINDS[kind]} ({kind})")
        # A given translucency counts as drawn: the palette alone must judge it too.
        translucent = {g: f"given/{variant}" for g in given[variant] if "/" in g}
        translucent.update(drawn[variant])
        for k, where in sorted(translucent.items()):
            if k not in judged and k not in decor.get(variant, {}):
                errors.append(f"{where}: {k} is translucent in {variant} and judged by no pair: add a pair"
                              f" '{k} over <what lies under it>' or list it in alpha-decor/{variant} with the reason")
    for variant, items in sorted(decor.items()):
        if variant not in drawn:
            errors.append(f"alpha-decor/{variant}: no such variant")
            continue
        for k in sorted(items if whole else ()):
            if k not in drawn[variant] and k not in given[variant]:
                errors.append(f"alpha-decor/{variant}: {k} is drawn by no template of {variant}; remove it")


def check_ansi(roles: dict, errors: list) -> None:
    for variant, r in roles.items():
        present = [n for n in ANSI_ORDER if n in r]
        for darker, lighter in zip(present, present[1:]):
            if luminance(r[darker]) >= luminance(r[lighter]):
                errors.append(f"{variant}: {darker} must be darker than {lighter}")


def fill(text: str, roles: dict, where: str, used: set, drawn: dict, errors: list) -> str:
    def sub(m):
        name, alpha, form, value = m.groups()
        if name not in roles:
            errors.append(f"{where}: unknown role '{name}'")
            return m.group(0)
        used.add(name)
        hex6 = roles[name]
        if alpha:
            drawn.setdefault(f"{name}/{alpha.upper()}", where)
            return hex6 + alpha.upper()
        if form:
            if not OPACITY.fullmatch(value):
                errors.append(f"{where}: opacity '{value}' of '{name}' is not a number from 0 to 1")
                return m.group(0)
            drawn.setdefault(f"{name}/{opacity_hex(value)}", where)
            if form == "alpha":
                return value
            r, g, b = (int(hex6[i:i + 2], 16) for i in (1, 3, 5))
            return f"rgba({r},{g},{b},{value})"
        return hex6

    for n, line in enumerate(text.splitlines(), 1):
        bare = TOKEN.sub("", line)
        if "@@" in bare:
            errors.append(f"{where}:{n}: malformed token")
        for lit in LITERAL.finditer(bare):
            errors.append(f"{where}:{n}: colour literal '{lit.group(0)}', use a role")
    return TOKEN.sub(sub, text)


def stamp(text: str, template: str, comment: str) -> str:
    """Put a do-not-edit line under the template's first line (the licence header)."""
    # The words of the stamp stay as the tool wrote them in the Dodotux monorepo, where it was born:
    # programs look for them there (the session's copies for users drop this line), so they do not
    # follow this repository's paths.
    note = f"Generated by brand/tools/theme.py from {Path(template).name} and brand/palette.json; do not edit."
    note = {"#": f"# {note}", "<!--": f"<!-- {note} -->"}.get(comment, f"/* {note} */")
    first, _, rest = text.partition("\n")
    return f"{first}\n{note}\n{rest}"


def report(errors: list, stale: list, run: str = "python3 tools/theme.py") -> int:
    for e in errors:
        print(f"theme: {e}", file=sys.stderr)
    for s in stale:
        print(f"theme: {s} is out of date: run {run}", file=sys.stderr)
    return 1


def parse(argv: list):
    """(check, targets file or None, consumer), or None when the arguments are not understood."""
    check, source, consumer, rest = False, None, False, list(argv)
    while rest:
        arg = rest.pop(0)
        if arg == "--check" and not check:
            check = True
        elif arg in ("--targets", "--consumer") and source is None and rest and rest[0]:
            source, consumer = rest.pop(0), arg == "--consumer"
        else:
            return None
    return check, source, consumer


def read_json(path: Path, errors: list):
    try:
        return json.loads(path.read_text(), object_pairs_hook=no_duplicates)
    except (OSError, ValueError) as e:
        errors.append(f"{path.relative_to(ROOT) if path.is_relative_to(ROOT) else path}: {e}")
        return None


def main() -> int:
    args = parse(sys.argv[1:])
    if args is None:
        print("usage: theme.py [--check] [--targets FILE | --consumer FILE]", file=sys.stderr)
        return 2
    check, source, alone = args
    # A consumer's paths are the working directory's; in Chamarel they are its root's.
    base = Path() if alone else ROOT
    if alone:
        run = f"python3 {shlex.quote(sys.argv[0])} --consumer {shlex.quote(source)}"
    else:
        run = "python3 tools/theme.py" + (f" --targets {source}" if source else "")
    errors = []
    palette = read_json(PALETTE, errors)
    if errors:
        return report(errors, [])
    check_form(palette, errors)
    extra = []
    if source is not None and not errors:
        consumer = read_json(base / source, errors)
        if consumer is not None:
            if not (isinstance(consumer, dict) and isinstance(consumer.get("targets"), list)):
                errors.append(f"{source}: targets: missing or not a list")
            elif set(consumer) - {"about", "targets"}:
                for key in sorted(set(consumer) - {"about", "targets"}):
                    errors.append(f"{source}: unknown key '{key}': a targets file holds targets (and about)")
            else:
                check_targets_form(consumer["targets"], f"{source}: targets", errors)
                extra = consumer["targets"]
    if errors:
        return report(errors, [])  # nothing below can be read from a palette of the wrong form
    for name, value in palette["brand"].items():
        if not HEX.fullmatch(value):
            errors.append(f"brand/{name}: {value!r} is not #RRGGBB")

    roles = {v: resolve_roles(palette, v, errors) for v in palette["variants"]}
    own = [] if alone else palette["targets"]
    check_shape(palette, roles, own + extra, errors)
    given = read_given(palette, roles, errors)
    if errors:
        return report(errors, [])  # nothing below can be computed from a broken palette

    # (used, drawn) per side: the palette's own templates, then the consumer's.
    sides = [({v: set() for v in roles}, {v: {} for v in roles}) for _ in range(2)]
    outputs = []
    for side, targets in ((sides[0], own), (sides[1], extra)):
        for t in targets:
            template, output, variant = base / t["template"], base / t["output"], t["variant"]
            if not template.is_file():
                errors.append(f"targets: {t['template']} does not exist")
                continue
            text = fill(template.read_text(), roles[variant], t["template"], side[0][variant], side[1][variant], errors)
            outputs.append((t["output"], output, stamp(text, t["template"], t["comment"])))
    used = {v: sides[0][0][v] | sides[1][0][v] for v in roles}
    drawn = {v: {**sides[1][1][v], **sides[0][1][v]} for v in roles}
    check_given(given, None if alone else sides[0], sides[1] if source is not None else None, source, errors)
    check_pairs(palette, roles, drawn, given, errors, whole=not alone)
    check_ansi(roles, errors)
    for variant, names in roles.items() if not alone else ():
        for name in sorted(set(names) - used[variant] - given[variant]):
            errors.append(f"{variant}/{name}: role used by no template; remove it or use it")

    stale = [name for name, path, text in outputs
             if check and (not path.is_file() or path.read_text() != text)]
    if errors or stale:
        return report(errors, stale, run)
    if check:
        print("theme: ok")
        return 0
    for _, path, text in outputs:
        path.write_text(text)
    print(f"theme: wrote {len(outputs)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
