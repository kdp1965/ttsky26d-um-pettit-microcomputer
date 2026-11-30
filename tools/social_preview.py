#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""social_preview.py - writes docs/social-preview.svg (1280 x 640): the front panel of a 1970s minicomputer.
Render with: rsvg-convert docs/social-preview.svg -o docs/social-preview.png"""
import os

CREAM, PANEL, PANEL2, INK = "#efe4cf", "#2a2420", "#3a322c", "#2a2420"
ORANGE, RED, MUSTARD, BROWN, OFF = "#e2702a", "#c8372d", "#e0a526", "#7a4a2b", "#5a2018"
o = []
a = o.append
a('<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="640" viewBox="0 0 1280 640">')
a('<defs>'
  '<radialGradient id="led"><stop offset="0" stop-color="#ffd9c8"/><stop offset=".35" stop-color="#ff5a3c"/><stop offset="1" stop-color="#c8372d"/></radialGradient>'
  '<radialGradient id="halo"><stop offset="0" stop-color="#ff5a3c" stop-opacity=".55"/><stop offset="1" stop-color="#ff5a3c" stop-opacity="0"/></radialGradient>'
  '<linearGradient id="pan" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="%s"/><stop offset="1" stop-color="%s"/></linearGradient>'
  '<linearGradient id="lever" x1="0" x2="1"><stop offset="0" stop-color="#f6f1e6"/><stop offset="1" stop-color="#b9b0a0"/></linearGradient>'
  '<style>.f{font-family:Futura,"Avenir Next Condensed","Helvetica Neue",sans-serif} .m{font-family:Menlo,monospace}</style>'
  '</defs>' % (PANEL2, PANEL))
a('<rect width="1280" height="640" fill="%s"/>' % CREAM)
# the stripes of the decade, across the bottom and up the right side of the title
for i, c in enumerate((BROWN, RED, ORANGE, MUSTARD)):
    a('<rect x="0" y="%d" width="1280" height="14" fill="%s"/>' % (572 + 14 * i, c))

# ---- the front panel ---------------------------------------------------------
PX, PY, PW, PH = 56, 56, 560, 470
a('<rect x="%d" y="%d" width="%d" height="%d" rx="10" fill="#1a1613" opacity=".25"/>' % (PX + 8, PY + 10, PW, PH))
a('<rect x="%d" y="%d" width="%d" height="%d" rx="10" fill="url(#pan)" stroke="#15110e" stroke-width="2"/>' % (PX, PY, PW, PH))
for sx, sy in ((PX + 18, PY + 18), (PX + PW - 18, PY + 18), (PX + 18, PY + PH - 18), (PX + PW - 18, PY + PH - 18)):
    a('<circle cx="%d" cy="%d" r="6" fill="#8d8478"/><path d="M%d %dh8" stroke="#3a322c" stroke-width="1.6"/>' % (sx, sy, sx - 4, sy))
a('<rect x="%d" y="%d" width="%d" height="40" fill="%s"/>' % (PX, PY + 34, PW, ORANGE))
a('<text x="%d" y="%d" class="f" font-size="19" font-weight="bold" letter-spacing="4" fill="%s">MICROCOMPUTER</text>' % (PX + 40, PY + 61, CREAM))
a('<text x="%d" y="%d" class="f" font-size="14" letter-spacing="3" fill="%s" text-anchor="end">4-BIT · MODEL 26D</text>' % (PX + PW - 40, PY + 60, CREAM))


def leds(x, y, bits, value, label, gap=26, group=4):
    """a row of LEDs, most significant first, a wider gap between groups"""
    a('<text x="%d" y="%d" class="f" font-size="12" letter-spacing="2.5" fill="#cfc4b0">%s</text>' % (x, y - 20, label))
    cx = x + 8
    for i in range(bits - 1, -1, -1):
        on = (value >> i) & 1
        if on: a('<circle cx="%d" cy="%d" r="15" fill="url(#halo)"/>' % (cx, y))
        a('<circle cx="%d" cy="%d" r="8" fill="%s" stroke="#15110e" stroke-width="1.5"/>' % (cx, y, "url(#led)" if on else OFF))
        cx += gap + (10 if i % group == 0 else 0)
    return cx


leds(PX + 40, PY + 130, 16, 0x1A47, "PROGRAM COUNTER · 16 BITS")
x = PX + 40
for name, v in (("A", 0x9), ("R0", 0x5), ("R1", 0xC), ("R2", 0x3)):
    leds(x, PY + 200, 4, v, name)
    x += 4 * 26 + 10 + 16
x = PX + 40
leds(x, PY + 270, 4, 0x6, "R3")
leds(x + 130, PY + 270, 2, 0x2, "C  Z", gap=30, group=9)
leds(x + 260, PY + 270, 3, 0x5, "STACK", gap=26, group=9)
leds(x + 390, PY + 270, 1, 1, "RUN")

# the switches: ui_in
a('<path d="M%d %dH%d" stroke="#15110e" stroke-width="2"/>' % (PX + 30, PY + 310, PX + PW - 30))
a('<text x="%d" y="%d" class="f" font-size="12" letter-spacing="2.5" fill="#cfc4b0">IN 1</text>' % (PX + 48, PY + 340))
a('<text x="%d" y="%d" class="f" font-size="12" letter-spacing="2.5" fill="#cfc4b0">IN 0</text>' % (PX + 296, PY + 340))
for i, up in enumerate((1, 0, 1, 1, 0, 0, 1, 0)):
    sx = PX + 62 + i * 58 + (16 if i >= 4 else 0)
    a('<rect x="%d" y="%d" width="30" height="44" rx="5" fill="#15110e"/>' % (sx - 15, PY + 366))
    a('<circle cx="%d" cy="%d" r="9" fill="#8d8478"/>' % (sx, PY + 388))
    ty = PY + 352 if up else PY + 398
    a('<rect x="%d" y="%d" width="14" height="26" rx="6" fill="url(#lever)" stroke="#15110e" stroke-width="1.2"/>' % (sx - 7, ty))
    a('<text x="%d" y="%d" class="m" font-size="11" fill="#8d8478" text-anchor="middle">%d</text>' % (sx, PY + 438, 7 - i))
a('<text x="%d" y="%d" class="f" font-size="11" letter-spacing="2" fill="#8d8478" text-anchor="end">ui_in</text>' % (PX + PW - 34, PY + 455))

# ---- the words -----------------------------------------------------------------
TX = 672
a('<text x="%d" y="96" class="f" font-size="16" font-weight="bold" letter-spacing="5" fill="%s">TINY TAPEOUT · ttsky26d · SKY130</text>' % (TX, BROWN))
a('<text x="%d" y="196" class="f" font-size="104" font-weight="bold" fill="%s" letter-spacing="-2">Micro</text>' % (TX - 4, INK))
a('<text x="%d" y="290" class="f" font-size="104" font-weight="bold" fill="%s" letter-spacing="-2">Computer</text>' % (TX - 4, ORANGE))
for i, c in enumerate((BROWN, RED, ORANGE, MUSTARD)):
    a('<rect x="%d" y="%d" width="230" height="7" fill="%s"/>' % (TX, 314 + 7 * i, c))
a('<text x="%d" y="384" class="f" font-size="25" fill="%s">A complete 4-bit computer on one chip:</text>' % (TX, INK))
a('<text x="%d" y="416" class="f" font-size="25" fill="%s">the sky26e MicroCPU, with everything it needed.</text>' % (TX, INK))
facts = (("65,536", "PROGRAM WORDS"), ("256", "RAM NIBBLES"), ("8", "LEVEL STACK"), ("72", "I/O PINS"), ("24", "BIT TIMER"))
x = TX
for big, small in facts:
    a('<text x="%d" y="480" class="f" font-size="34" font-weight="bold" fill="%s">%s</text>' % (x, RED, big))
    a('<text x="%d" y="502" class="f" font-size="10.5" font-weight="bold" letter-spacing="1.6" fill="%s">%s</text>' % (x, BROWN, small))
    x += {"65,536": 150, "256": 124, "8": 112, "72": 92}.get(big, 0)
a('<text x="%d" y="546" class="f" font-size="14" letter-spacing="2.5" fill="%s">BIT-SERIAL · PROGRAM IN SPI FLASH · 2 x 2 TILES</text>' % (TX, BROWN))
a('<text x="1224" y="546" class="f" font-size="15" letter-spacing="2" fill="%s" text-anchor="end">Ken Pettit</text>' % INK)
a('</svg>')
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "social-preview.svg")
open(out, "w").write("\n".join(o))
