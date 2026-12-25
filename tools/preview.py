#!/usr/bin/env python3
"""Preview of Arcanum's HUD: composites the addon's real textures following the layout in UI/Hud.lua.

Two scenes: the Arcane Fire peak, with everything up at once (both procs, four charges, three stacks of
Heating Up, the active buffs), and out of combat (reminders below the character).

This is not a game screenshot: spell icons are flat colours, and the rune arcs, which are an image from the
game, are replaced by plain arcs of about the same size. No dependencies.
Usage: python tools/preview.py   ->   docs/preview.png
"""
import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MEDIA = os.path.join(ROOT, "Arcanum", "Media")
OUT = os.path.join(ROOT, "docs", "preview.png")

K = 2.0                      # render scale
W, H = int(960 * K), int(500 * K)

C = dict(
    ink=(0.030, 0.024, 0.066), socket=(0.130, 0.108, 0.240), edge=(0.470, 0.380, 0.860),
    arcane=(0.690, 0.486, 1.000), arcaneHi=(0.900, 0.820, 1.000), hot=(0.870, 0.790, 1.000),
    barrage=(1.000, 0.450, 0.800), clear=(0.400, 0.860, 1.000), power=(1.000, 0.800, 0.400),
    pom=(0.560, 1.000, 0.840), fireHi=(1.000, 0.820, 0.400), purple=(0.780, 0.480, 1.000),
    text=(0.950, 0.930, 1.000), white=(1, 1, 1),
)

_cache = {}


def tga(name):
    if name in _cache:
        return _cache[name]
    data = open(os.path.join(MEDIA, name + ".tga"), "rb").read()
    w, h = struct.unpack("<HH", data[12:16])
    px = data[18:18 + w * h * 4]
    _cache[name] = (w, h, px)
    return _cache[name]


buf = [0.0] * (W * H * 3)


def background():
    for y in range(H):
        for x in range(W):
            u, v = x / W, y / H
            d = math.hypot(u - 0.5, v - 0.45)
            base = 0.085 - 0.05 * d
            i = (y * W + x) * 3
            buf[i], buf[i + 1], buf[i + 2] = base * 0.95, base * 1.0, base * 1.25


def blit(name, cx, cy, w, h, color, alpha=1.0, add=False, uv=(0, 1, 0, 1), rot=0.0, sweep=None):
    """Draws a texture centred on (cx, cy), size (w, h) in HUD units (y points down)."""
    if name is None:
        tw = th = 1
        px = None
    else:
        tw, th, px = tga(name)
    x0, y0 = (cx - w / 2) * K, (cy - h / 2) * K
    pw, ph = w * K, h * K
    u0, u1, v0, v1 = uv
    r, g, b = color
    for y in range(max(0, int(y0)), min(H, int(y0 + ph) + 1)):
        fy0 = (y + 0.5 - y0) / ph
        if fy0 < 0 or fy0 > 1:
            continue
        for x in range(max(0, int(x0)), min(W, int(x0 + pw) + 1)):
            fx = (x + 0.5 - x0) / pw
            fy = fy0
            if fx < 0 or fx > 1:
                continue
            if sweep is not None:
                # remaining arc, like the swipe of a Cooldown widget: starts at the top, clockwise
                ang = math.atan2(fx - 0.5, 0.5 - fy) % (2 * math.pi)
                if ang < (1 - sweep) * 2 * math.pi:
                    continue
            if rot:
                dx, dy = fx - 0.5, fy - 0.5
                fx = 0.5 + dx * math.cos(rot) + dy * math.sin(rot)
                fy = 0.5 - dx * math.sin(rot) + dy * math.cos(rot)
                if fx < 0 or fx > 1 or fy < 0 or fy > 1:
                    continue
            if px is None:
                tr = tg = tb = ta = 1.0
            else:
                gx = min(tw - 1.0, max(0.0, (u0 + (u1 - u0) * fx) * tw - 0.5))
                gy = min(th - 1.0, max(0.0, (v0 + (v1 - v0) * fy) * th - 0.5))
                ix, iy = int(gx), int(gy)
                jx, jy = min(tw - 1, ix + 1), min(th - 1, iy + 1)
                wx, wy = gx - ix, gy - iy
                tb = tg = tr = ta = 0.0
                for (qx, qy, wgt) in ((ix, iy, (1 - wx) * (1 - wy)), (jx, iy, wx * (1 - wy)),
                                      (ix, jy, (1 - wx) * wy), (jx, jy, wx * wy)):
                    o = (qy * tw + qx) * 4
                    al = px[o + 3] / 255 * wgt
                    tb += px[o] / 255 * al
                    tg += px[o + 1] / 255 * al
                    tr += px[o + 2] / 255 * al
                    ta += al
                if ta > 0:
                    tb, tg, tr = tb / ta, tg / ta, tr / ta
            a = ta * alpha
            if a <= 0:
                continue
            i = (y * W + x) * 3
            if add:
                buf[i] += tr * r * a
                buf[i + 1] += tg * g * a
                buf[i + 2] += tb * b * a
            else:
                buf[i] = buf[i] * (1 - a) + tr * r * a
                buf[i + 1] = buf[i + 1] * (1 - a) + tg * g * a
                buf[i + 2] = buf[i + 2] * (1 - a) + tb * b * a


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def round_icon(cx, cy, size, tint, ring, glow=0.0, cooldown=0.0):
    if glow:
        blit("glow", cx, cy, size * 2.0, size * 2.0, ring, glow, add=True)
    blit("circle", cx, cy, size + 4, size + 4, C["ink"], 0.96)
    blit("circle", cx, cy, size, size, mix(tint, C["ink"], 0.42 + 0.3 * cooldown), 1)
    blit("glow", cx - size * 0.12, cy - size * 0.14, size * 0.9, size * 0.9, mix(tint, C["white"], 0.5), 0.5 * (1 - cooldown), add=True)
    if cooldown > 0:
        blit("circle", cx, cy, size, size, (0.02, 0.01, 0.06), 0.76, sweep=cooldown)
    blit("circle-edge", cx, cy, size + 4, size + 4, ring, 0.95)


def rune_arc(cx, cy, side, left, color):
    """Stand-in for the game's rune arc, 128 x 256 like it: side -1 left, 1 right, 0 below (smaller, a quarter turn).
    left: the part still lit; the arc empties from top to bottom, or from left to right."""
    k = 1.0 if side else 0.72
    w, h = (128 * k, 256 * k) if side else (256 * k, 128 * k)
    for y in range(max(0, int((cy - h / 2) * K)), min(H, int((cy + h / 2) * K))):
        for x in range(max(0, int((cx - w / 2) * K)), min(W, int((cx + w / 2) * K))):
            dx, dy = ((x + 0.5) / K - cx) / k, ((y + 0.5) / K - cy) / k
            # along: -128..128, from the end that empties first; depth: 0 at the ends of the arc, 128 at its back
            along, depth = (dy, 64 + side * dx) if side else (dx, 64 + dy)
            outer = 1 - math.hypot(along / 124, depth / 118)
            inner = math.hypot(along / 108, depth / 84) - 1
            edge = min(outer * 118, inner * 84)          # distance to the nearest edge, in HUD units
            if edge <= 0:
                continue
            a = min(1.0, edge * K)
            if edge < 2.5:                                # a lighter rim, and engraved marks in between
                shade = 1.0
            else:
                turn = math.atan2(along / 116, depth / 101) * 16
                shade = 0.92 if abs(turn - round(turn)) < 0.09 and edge > 5 else 0.62
            lit = along >= 128 - 256 * left
            c, a = (color, a * 0.92) if lit else ((0.46, 0.43, 0.58), a * 0.34)
            i = (y * W + x) * 3
            for n in range(3):
                buf[i + n] = buf[i + n] * (1 - a) + c[n] * shade * a


SEGMENTS = {"0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc",
            "8": "abcdefg", "9": "abcdfg"}


def number(cx, cy, text, h, color):
    """A number in plain segments (no font here)."""
    w, t = h * 0.52, h * 0.13
    at = {"a": (0, -h / 2, w, t), "d": (0, h / 2, w, t), "g": (0, 0, w, t), "f": (-w / 2, -h / 4, t, h / 2 + t),
          "b": (w / 2, -h / 4, t, h / 2 + t), "e": (-w / 2, h / 4, t, h / 2 + t), "c": (w / 2, h / 4, t, h / 2 + t)}
    for i, digit in enumerate(text):
        x = cx + (i - (len(text) - 1) / 2) * w * 1.75
        for seg in SEGMENTS[digit]:
            dx, dy, sw, sh = at[seg]
            blit(None, x + dx, cy + dy, sw, sh, color, 1)


def crystals(cx, cy, n, w, h, gap, color, edge):
    for i in range(n):
        x = cx + (i - (n - 1) / 2) * gap
        blit("glow", x, cy, w * 3, h * 2.6, color, 0.65, add=True)
        blit("diamond", x, cy, w, h, C["socket"], 0.95)
        blit("diamond", x, cy, w, h, color, 1)
        blit("spark", x - w * 0.19, cy - h * 0.2, w * 0.77, w * 0.77, C["white"], 0.85, add=True)
        blit("diamond-edge", x, cy, w, h, edge, 1)


def mage(cx, cy):
    """The character (a silhouette: it is not part of the HUD)."""
    blit("circle", cx, cy + 80, 90, 16, (0.08, 0.07, 0.14), 0.9)
    blit("mage", cx + 4, cy, 84, 168, (0.24, 0.22, 0.36), 1)


SPREAD = 150


def fight(cx, cy):
    """Everything at once, as laid out by UI/Hud.lua with its default settings."""
    mage(cx, cy)
    # Clearcasting on the left, Missile Barrage on the right: the arc is the time left
    rune_arc(cx - SPREAD, cy, -1, 9.5 / 15, C["clear"])
    number(cx - SPREAD + 34, cy, "9", 18, mix(C["clear"], C["white"], 0.45))
    rune_arc(cx + SPREAD, cy, 1, 12.4 / 15, C["purple"])
    number(cx + SPREAD - 34, cy, "12", 18, mix(C["barrage"], C["white"], 0.45))
    # Heating Up below: three stacks
    rune_arc(cx, cy + SPREAD + 20, 0, 14.3 / 20, C["fireHi"])
    crystals(cx, cy + SPREAD - 6, 3, 22, 30, 28, C["fireHi"], C["fireHi"])
    number(cx, cy + SPREAD - 32, "14", 18, mix(C["fireHi"], C["white"], 0.45))
    # Arcane Blast charges above, and the bar of their 18 seconds
    top = cy - SPREAD
    crystals(cx, top, 4, 26, 34, 32, C["hot"], C["arcaneHi"])
    by, left = top + 27, 10.4 / 18
    blit(None, cx, by, 126, 6, C["socket"], 0.90)
    blit(None, cx - 62 + 62 * left, by, 124 * left, 4, C["hot"], 1)
    number(cx + 62 + 16, by, "10", 8, mix(C["text"], C["ink"], 0.35))
    # the active buffs, above the charges: Presence of Mind, Eureka, Arcane Power
    y = top - 17 - 12 - 23
    round_icon(cx - 56, y, 46, C["pom"], C["pom"], glow=0.50)
    round_icon(cx, y, 46, C["power"], C["power"], glow=0.50, cooldown=0.35)
    round_icon(cx + 56, y, 46, C["arcane"], C["arcane"], glow=0.50, cooldown=0.15)


def before(cx, cy):
    """Out of combat: three reminders."""
    mage(cx, cy)
    amber = (1.000, 0.700, 0.300)
    for i in range(3):
        round_icon(cx + (i - 1) * 38, cy + SPREAD, 30, mix(amber, C["ink"], 0.2), amber, glow=0.45)


def main():
    background()
    fight(320, 258)
    before(760, 258)
    save(OUT)


def save(out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    raw = bytearray()
    for y in range(H):
        raw.append(0)
        for x in range(W):
            i = (y * W + x) * 3
            for c in range(3):
                v = buf[i + c]
                raw.append(255 if v >= 1 else int(max(0.0, v) ** (1 / 1.0) * 255))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(out, "wb") as f:
        f.write(png)
    print("Preview written: " + out)


if __name__ == "__main__":
    main()
