#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the localisation demo's fonts: Noto Sans, Noto Sans JP and Noto
Sans Arabic, each cut down to the glyphs the demo's text needs, as
fonts/NotoSans-Regular-subset.ttf, fonts/NotoSansJP-Regular-subset.ttf and
fonts/NotoSansArabic-Regular-subset.ttf under the content root.

  subset_localization_fonts.py <source fonts> [content root]   (default: content/)

<source fonts> holds the fonts as Google Fonts publishes them
(github.com/google/fonts, ofl/notosans, ofl/notosansjp, ofl/notosansarabic):
NotoSans[wdth,wght].ttf, NotoSansJP[wght].ttf and
NotoSansArabic[wdth,wght].ttf, variable fonts this script instances at their
Regular weight and normal width. Each face keeps what it draws: Noto Sans,
the labels' font, the printable ASCII range, the separator the demo's list
of languages uses and the English and German text; each fallback face the
characters beyond ASCII of its own locale's string table under
localization/. The layout features shaping needs (Arabic's joining forms,
the marks, kerning) are kept. Run it again after the tables
change. Replaces what is there; the meta files are left to the asset
database. Needs fontTools (pip install fonttools).
"""

import json
import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

# Each font with the locales whose text it draws beyond ASCII: the Latin face is the labels' font and draws
# ASCII for every locale, and the others are its fallbacks, so they need only their own script's text.
FONTS = [
    ("NotoSans[wdth,wght].ttf", "NotoSans-Regular-subset.ttf", {"wght": 400, "wdth": 100}, ["en", "de"], True),
    ("NotoSansJP[wght].ttf", "NotoSansJP-Regular-subset.ttf", {"wght": 400}, ["ja"], False),
    ("NotoSansArabic[wdth,wght].ttf", "NotoSansArabic-Regular-subset.ttf", {"wght": 400, "wdth": 100}, ["ar"], False),
]

# What the demo writes besides its tables' text: the separator of its list of languages.
EXTRA_TEXT = "·"


def strings_of(value):
    """Every string under a table's nested "strings" object."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for entry in value.values():
            yield from strings_of(entry)


def demo_text(content, locales, ascii_too):
    """The characters a face draws: its locales' text, less ASCII unless it is the face that draws ASCII."""
    text = ""
    for table in sorted((content / "localization").glob("*.strings.json")):
        document = json.loads(table.read_text(encoding="utf-8"))
        if document["locale"] in locales:
            text += "".join(strings_of(document["strings"]))
    if ascii_too:
        text += "".join(chr(c) for c in range(0x20, 0x7F)) + EXTRA_TEXT
    else:
        text = "".join(c for c in text if ord(c) >= 0x80)
    return "".join(sorted(set(text)))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sources = Path(sys.argv[1])
    content = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("content")
    (content / "fonts").mkdir(parents=True, exist_ok=True)
    for source, target, location, locales, ascii_too in FONTS:
        text = demo_text(content, locales, ascii_too)
        font = instancer.instantiateVariableFont(TTFont(sources / source), location)
        options = subset.Options()
        options.name_IDs = ["*"]
        options.name_languages = ["*"]
        options.notdef_outline = True
        subsetter = subset.Subsetter(options)
        subsetter.populate(text=text)
        subsetter.subset(font)
        output = content / "fonts" / target
        font.save(output)
        print(f"{output}: {output.stat().st_size} bytes")


if __name__ == "__main__":
    main()
