#!/usr/bin/env python3
"""Builds Isle/Resources/emoji.txt, the emoji picker's list, from Unicode's emoji-test.txt
and CLDR's English annotations (both under the Unicode license, unicode.org/license).

    python3 scripts/make-emoji.py [folder with the three files]

The folder needs emoji-test.txt (unicode.org/Public/emoji/latest/emoji-test.txt),
annotations.json and derived.json (cldr-json's cldr-annotations-full and
cldr-annotations-derived-full, en). Without one, they're downloaded into a temporary folder.

Each line: glyph|name|group|tone|keywords, in CLDR order. tone is 1 when Unicode lists
skin tone variants for the emoji; those variants aren't listed themselves, since the picker
applies the chosen tone.
"""
import json, os, re, sys, tempfile, urllib.request

SOURCES = {
    "emoji-test.txt": "https://unicode.org/Public/emoji/latest/emoji-test.txt",
    "annotations.json": "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/cldr-annotations-full/annotations/en/annotations.json",
    "derived.json": "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/cldr-annotations-derived-full/annotationsDerived/en/annotations.json",
}
GROUPS = {
    "Smileys & Emotion": "smileys", "People & Body": "people", "Animals & Nature": "nature",
    "Food & Drink": "food", "Travel & Places": "travel", "Activities": "activities",
    "Objects": "objects", "Symbols": "symbols", "Flags": "flags",
}
TONES = "\U0001F3FB\U0001F3FC\U0001F3FD\U0001F3FE\U0001F3FF"

folder = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp()
for name, url in SOURCES.items():
    path = os.path.join(folder, name)
    if not os.path.exists(path):
        urllib.request.urlretrieve(url, path)

def keywords(file):
    with open(os.path.join(folder, file), encoding="utf-8") as f:
        data = json.load(f)
    root = data.get("annotations") or data.get("annotationsDerived")
    return {k: v.get("default", []) for k, v in root["annotations"].items()}

words = keywords("annotations.json")
words.update({k: v for k, v in keywords("derived.json").items() if k not in words})

line = re.compile(r"^([0-9A-F ]+?)\s*;\s*fully-qualified\s*#\s*(\S+)\s+E[\d.]+\s+(.+)$")
entries, toned, group = [], set(), None
with open(os.path.join(folder, "emoji-test.txt"), encoding="utf-8") as f:
    for raw in f:
        raw = raw.rstrip("\n")
        if raw.startswith("# group:"):
            group = GROUPS.get(raw.split(":", 1)[1].strip())
            continue
        m = line.match(raw)
        if not m or group is None:
            continue
        glyph, name = m.group(2), m.group(3)
        if any(t in glyph for t in TONES):
            # A variant: mark its base (the same glyph without tones) as taking a tone.
            base = "".join(c for c in glyph if c not in TONES)
            toned.add(base)
            toned.add(base.replace("\ufe0f", ""))
            continue
        entries.append((glyph, name, group))

out = os.path.join(os.path.dirname(__file__), "..", "Isle", "Resources", "emoji.txt")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w", encoding="utf-8") as f:
    for glyph, name, group in entries:
        tone = 1 if (glyph in toned or glyph.replace("\ufe0f", "") in toned) and "\u200d" not in glyph else 0
        terms = words.get(glyph) or words.get(glyph.replace("\ufe0f", "")) or []
        terms = [t.replace("|", " ").replace(",", " ") for t in terms if t.lower() != name.lower()]
        f.write(f"{glyph}|{name.replace('|', ' ')}|{group}|{tone}|{','.join(terms)}\n")
print(f"{len(entries)} emoji in {os.path.normpath(out)}")
