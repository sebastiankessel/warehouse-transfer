#!/usr/bin/env python3
"""Checks the mod's translations (dev only, not shipped).

Collects every _("...") and tr("...") literal in the mod's Lua files, the texts of the REASONS,
PROBLEMS and COMMAND_PROBLEMS tables, and every param text in mod.json, and reports each one that a
locale of strings.json lacks. Also checks that every translation keeps the {placeholders} of its key,
that the texts of fixed-width buttons are short enough, and that the mod's text files are UTF-8
without BOM. Exits 0 and prints OK when all is well.
"""
import json
import pathlib
import re
import sys
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "src" / "kesso247_warehouse_transfer"
LOCALES = ["en", "de", "fr", "it", "es", "nl", "ja", "ko", "pl", "pt_BR", "ru", "zh_CN", "zh_TW"]
TEXT_SUFFIXES = {".lua", ".json", ".txt", ".md", ".html"}

STRING = r'"((?:[^"\\]|\\.)*)"'
LITERAL = re.compile(r'(?<![\w.])(?:_|tr)\(\s*' + STRING + r'\s*[,)]')
FALLBACK = re.compile(r'(?<![\w.])tr\([A-Z_]+\[[^\]]+\]\s*or\s*' + STRING)
TABLE = re.compile(r'^local (?:REASONS|PROBLEMS|COMMAND_PROBLEMS) = \{\n(.*?)^\}', re.M | re.S)
FIELD = re.compile(r'^\s*\w+\s*=\s*' + STRING, re.M)
PLACEHOLDER = re.compile(r"\{\w+\}")

# Buttons have a fixed width in window.lua: the longest text that fits, in Latin letters (a Chinese,
# Japanese or Korean character counts as two). A number counts as five ("1,250"), a slot as two.
BUTTON_LIMITS = {
    "All": 10, "None": 10, "All goods": 18, "Clear": 18,
    "Cancel": 19, "Back": 19, "Done": 19, "New transfer": 19,
    "Move only {n}": 23, "Review transfer": 25, "Transfer": 25, "Transfer what fits": 25,
    "Keep slot {slot} as it is": 35, "Use slot {slot}": 35,
    "Skip": 19, "Use again": 19, "Copy slots": 25, "Empty This Warehouse": 35, "Copy Slot Setup": 47, "Don't copy slot setup": 47,
    "Free": 11, "Undo": 19, "Undo transfer": 25, "Start transfer": 23, "Settings": 19, "From here": 14, "To here": 14,
    "Find a Good": 32, "Undo Last Transfer": 32,
    "Pick on map": 47, "Change Warehouse": 47, "Picking: click a warehouse (click here to stop)": 47,
}


def width(text):
    text = text.replace("{n}", "1,250").replace("{slot}", "12")
    return sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in text)


def own_keys():
    keys = []
    for path in sorted(MOD.rglob("*.lua")):
        src = path.read_text(encoding="utf-8")
        found = LITERAL.findall(src) + FALLBACK.findall(src)
        for table in TABLE.findall(src):
            found += FIELD.findall(table)
        keys += [k.replace('\\"', '"').replace("\\n", "\n") for k in found]
    mod = json.loads((MOD / "mod.json").read_text(encoding="utf-8"))
    for param in mod.get("params") or []:
        keys += [param["name"], param["tooltip"]] + list(param.get("values") or [])
    return list(dict.fromkeys(keys))


def main():
    problems = []
    for path in sorted(MOD.rglob("*")):
        if path.is_file() and path.suffix in TEXT_SUFFIXES:
            data = path.read_bytes()
            if data.startswith(b"\xef\xbb\xbf"):
                problems.append(f"{path.relative_to(ROOT)}: starts with a BOM")
            try:
                data.decode("utf-8")
            except UnicodeDecodeError as err:
                problems.append(f"{path.relative_to(ROOT)}: not UTF-8 ({err})")
    strings = json.loads((MOD / "strings.json").read_text(encoding="utf-8"))
    keys = own_keys()
    for key in sorted(set(BUTTON_LIMITS) - set(keys)):
        problems.append(f"BUTTON_LIMITS: {key!r} is not a text of the mod")
    for locale in LOCALES:
        table = strings.get(locale)
        if table is None:
            problems.append(f"{locale}: locale missing")
            continue
        for key in keys:
            value = table.get(key)
            if value is None:
                problems.append(f"{locale}: missing {key!r}")
                continue
            if not value.strip():
                problems.append(f"{locale}: empty translation of {key!r}")
            if sorted(PLACEHOLDER.findall(value)) != sorted(PLACEHOLDER.findall(key)):
                problems.append(f"{locale}: placeholders differ in {key!r} -> {value!r}")
            if key in BUTTON_LIMITS and width(value) > BUTTON_LIMITS[key]:
                problems.append(f"{locale}: too wide for its button ({width(value)} > {BUTTON_LIMITS[key]}): {value!r}")
        for key in sorted(set(table) - set(keys)):
            problems.append(f"{locale}: unused key {key!r}")
    for locale in sorted(set(strings) - set(LOCALES)):
        problems.append(f"{locale}: not a game locale")
    if problems:
        print("\n".join(problems))
        print(f"{len(problems)} problem(s), {len(keys)} own keys")
        return 1
    print(f"OK ({len(keys)} own keys, {len(LOCALES)} locales)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
