#!/usr/bin/env python3
"""Makes FishDings.ttf, a free stand-in for Wingdings: every typed character shows the symbol Wingdings has there.

The drawings come from the Noto fonts. Needs fonttools.

  make_fish_dings.py FishDings.ttf NotoSansSymbols2.ttf NotoSansSymbols.ttf NotoEmoji.ttf NotoSansDevanagari.ttf
"""
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

# From "!" to "~"
SYMBOLS = [
    0x1F589, 0x2702, 0x2701, 0x1F453, 0x1F56D, 0x1F56E, 0x1F56F, 0x1F57F, 0x2706, 0x1F582, 0x1F583, 0x1F4EA, 0x1F4EB, 0x1F4EC, 0x1F4ED,
    # 0 to 9, then the signs up to @
    0x1F5C0, 0x1F5C1, 0x1F5CE, 0x1F5CF, 0x1F5D0, 0x1F5C4, 0x231B, 0x1F5AE, 0x1F5B0, 0x1F5B2,
    0x1F5B3, 0x1F5B4, 0x1F5AB, 0x1F5AC, 0x2707, 0x270D, 0x1F58E,
    # A to Z, then the signs up to `
    0x270C, 0x1F58F, 0x1F44D, 0x1F44E, 0x261C, 0x261E, 0x261D, 0x261F, 0x1F590, 0x263A, 0x1F610, 0x2639, 0x1F4A3,
    0x2620, 0x1F3F3, 0x1F3F1, 0x2708, 0x263C, 0x1F4A7, 0x2744, 0x1F546, 0x271E, 0x1F548, 0x2720, 0x2721, 0x262A,
    0x262F, 0x0950, 0x2638, 0x2648, 0x2649, 0x264A,
    # a to z, then the signs up to ~
    0x264B, 0x264C, 0x264D, 0x264E, 0x264F, 0x2650, 0x2651, 0x2652, 0x2653, 0x1F670, 0x1F675, 0x25CF, 0x274D,
    0x25A0, 0x25A1, 0x1F790, 0x2751, 0x2752, 0x2B27, 0x29EB, 0x25C6, 0x2756, 0x2B25, 0x2327, 0x2BB9, 0x2318,
    0x1F3F5, 0x1F3F6, 0x1F676, 0x1F677,
]
assert len(SYMBOLS) == ord("~") - ord("!") + 1

target, *paths = sys.argv[1:]
sources = [TTFont(path) for path in paths]
glyphs = {".notdef": TTGlyphPen(None).glyph(), "space": TTGlyphPen(None).glyph()}
metrics = {".notdef": (600, 0), "space": (400, 0)}
characters = {0x20: "space", 0xA0: "space"}

for character, symbol in enumerate(SYMBOLS, ord("!")):
    source = next((font for font in sources if symbol in font.getBestCmap()), None)
    if source is None:
        sys.exit(f"No font has U+{symbol:04X}")
    drawings = source.getGlyphSet()
    drawing = drawings[source.getBestCmap()[symbol]]
    bounds = BoundsPen(drawings)
    drawing.draw(bounds)
    left, bottom, right, top = bounds.bounds
    # All about as large as each other, centred on the capitals of a usual typeface
    scale = min(860 / max(right - left, top - bottom), 1600 / source["head"].unitsPerEm)
    lines = DecomposingRecordingPen(drawings)
    drawing.draw(lines)
    pen = TTGlyphPen(None)
    lines.replay(TransformPen(pen, (scale, 0, 0, scale, 50 - left * scale, 350 - (top + bottom) / 2 * scale)))
    name = f"uni{character:04X}"
    glyphs[name] = pen.glyph()
    metrics[name] = (round((right - left) * scale) + 100, 50)
    characters[character] = name

font = FontBuilder(1000, isTTF=True)
font.setupGlyphOrder(list(glyphs))
font.setupCharacterMap(characters)
font.setupGlyf(glyphs)
font.setupHorizontalMetrics(metrics)
font.setupHorizontalHeader(ascent=950, descent=-250)
font.setupNameTable({
    "familyName": "FISH Dings",
    "styleName": "Regular",
    "copyright": "Drawings from the Noto fonts, Copyright 2022 The Noto Project Authors (https://github.com/notofonts)",
    "licenseDescription": "SIL Open Font License, Version 1.1",
    "licenseInfoURL": "https://openfontlicense.org",
})
font.setupOS2(sTypoAscender=950, sTypoDescender=-250, usWinAscent=950, usWinDescent=250)
font.setupPost()
font.save(target)
