#!/usr/bin/env python3
"""Draws the looping Lottie illustrations shown beside the status menu controls.

Each scene is one take: a cause the eye can see, what OmniWM does about it, then a return to the start so
the loop has no seam. Files are named after the StatusMenuControl they explain. Colors carry slot names, so
the app can follow the accent color and appearance while other Lottie players fall back to the light palette.
"""

import argparse
import json
import math
from pathlib import Path

OUTPUT = Path(__file__).resolve().parents[1] / "Sources/OmniWM/Resources"
WIDTH, HEIGHT, FPS = 216, 120, 60

SLOTS = {
    "accent": "0A84FF",
    "surface": "FFFFFF",
    "desk": "DDE4EF",
    "bezel": "AEB4BF",
    "ink": "3C3C43",
    "shade": "000000",
    "glow": "FFC53D",
    "onAccent": "FFFFFF",
    "pointer": "000000",
    "pointerEdge": "FFFFFF",
    "close": "FF5F57",
    "minimize": "FEBC2E",
    "zoom": "28C840",
}

INOUT = (0.65, 0, 0.35, 1)
OUT = (0.22, 1, 0.36, 1)
IN = (0.55, 0, 0.9, 0.6)
POP = (0.34, 1.5, 0.64, 1)
LINEAR = (0, 0, 1, 1)


# --- Values over time ---


class Track:
    """A value that holds still except during moves of (start, duration, target, ease)."""

    def __init__(self, value, *moves):
        self.value = value
        self.moves = sorted(moves, key=lambda move: move[0])

    def map(self, transform):
        return Track(transform(self.value), *[(s, d, transform(v), e) for s, d, v, e in self.moves])

    def json(self):
        def listed(value):
            return [rounded(v) for v in value] if isinstance(value, (tuple, list)) else [rounded(value)]

        values = [listed(self.value)] + [listed(move[2]) for move in self.moves]
        if all(value == values[0] for value in values):
            return {"a": 0, "k": values[0] if len(values[0]) > 1 else values[0][0]}
        frames, current = [], values[0]
        if self.moves[0][0] > 0:
            frames.append({"t": 0, "s": current, "h": 1})
        for index, (start, duration, _, ease) in enumerate(self.moves):
            target = values[index + 1]
            following = self.moves[index + 1][0] if index + 1 < len(self.moves) else None
            assert following is None or start + duration <= following, "moves overlap"
            frames.append(
                {
                    "t": start,
                    "s": current,
                    "o": {"x": [ease[0]], "y": [ease[1]]},
                    "i": {"x": [ease[2]], "y": [ease[3]]},
                }
            )
            if following is None or start + duration < following:
                frames.append({"t": start + duration, "s": target, "h": 1})
            current = target
        return {"a": 1, "k": frames}


def rounded(value):
    value = round(value, 3)
    return int(value) if value == int(value) else value


def track(value):
    return value if isinstance(value, Track) else Track(value)


def bezier(ease, x):
    low, high = 0.0, 1.0
    for _ in range(40):
        t = (low + high) / 2
        if 3 * (1 - t) ** 2 * t * ease[0] + 3 * (1 - t) * t * t * ease[2] + t**3 < x:
            low = t
        else:
            high = t
    return 3 * (1 - t) ** 2 * t * ease[1] + 3 * (1 - t) * t * t * ease[3] + t**3


def arc(start, duration, origin, target, height, ease=INOUT, step=2):
    """Moves along a parabola that rises by height."""
    moves = []
    for at in range(0, duration, step):
        p = bezier(ease, (at + step) / duration)
        point = (
            origin[0] + (target[0] - origin[0]) * p,
            origin[1] + (target[1] - origin[1]) * p - 4 * height * p * (1 - p),
        )
        moves.append((start + at, step, point, LINEAR))
    return moves


def pulse(*beats, rise=5, hold=8, fall=12, peak=1):
    moves = []
    for at in beats:
        moves += [(at, rise, peak, OUT), (at + rise + hold, fall, 0, INOUT)]
    return Track(0, *moves)


# --- Shapes ---


def rectangle(rect, radius=0):
    rect = track(rect)
    return {
        "ty": "rc",
        "d": 1,
        "p": rect.map(lambda r: (r[0] + r[2] / 2, r[1] + r[3] / 2)).json(),
        "s": rect.map(lambda r: (r[2], r[3])).json(),
        "r": track(radius).json(),
    }


def ellipse(center, size):
    size = track(size).map(lambda s: s if isinstance(s, tuple) else (s, s))
    return {"ty": "el", "d": 1, "p": track(center).json(), "s": size.json()}


def path(points, closed=False):
    """Points are (x, y) corners or (x, y, in x, in y, out x, out y) with tangents relative to the point."""
    points = [tuple(p) + (0, 0, 0, 0) if len(p) == 2 else tuple(p) for p in points]
    return {"ty": "sh", "ks": {"a": 0, "k": path_data(points, closed)}}


def path_data(points, closed):
    return {
        "c": closed,
        "v": [[rounded(p[0]), rounded(p[1])] for p in points],
        "i": [[rounded(p[2]), rounded(p[3])] for p in points],
        "o": [[rounded(p[4]), rounded(p[5])] for p in points],
    }


def rounded_path(x, y, w, h, r):
    k = r * 0.5523
    return path_data(
        [
            (x + r, y, -k, 0, 0, 0),
            (x + w - r, y, 0, 0, k, 0),
            (x + w, y + r, 0, -k, 0, 0),
            (x + w, y + h - r, 0, 0, 0, k),
            (x + w - r, y + h, k, 0, 0, 0),
            (x + r, y + h, 0, 0, -k, 0),
            (x, y + h - r, 0, k, 0, 0),
            (x, y + r, 0, 0, 0, -k),
        ],
        True,
    )


def color(slot):
    value = SLOTS[slot]
    return {"a": 0, "k": [rounded(int(value[i : i + 2], 16) / 255) for i in (0, 2, 4)] + [1], "sid": slot}


def percent(value):
    return track(value).map(lambda v: v * 100).json()


def fill(slot, opacity=1):
    return {"ty": "fl", "c": color(slot), "o": percent(opacity), "r": 1}


def stroke(slot, width, opacity=1):
    return {"ty": "st", "c": color(slot), "o": percent(opacity), "w": track(width).json(), "lc": 2, "lj": 2}


def trim(start, end):
    return {"ty": "tm", "s": percent(start), "e": percent(end), "o": {"a": 0, "k": 0}, "m": 1}


def transform(at=(0, 0), anchor=(0, 0), scale=1, rotation=0, opacity=1):
    return {
        "a": track(anchor).json(),
        "p": track(at).json(),
        "s": track(scale).map(lambda s: (s * 100, s * 100)).json(),
        "r": track(rotation).json(),
        "o": percent(opacity),
    }


def group(*items, **placement):
    """Paths come first and their paint after them; nested groups are listed back to front."""
    if all(item["ty"] == "gr" for item in items):
        items = items[::-1]
    return {"ty": "gr", "it": [*items, {"ty": "tr", **transform(**placement)}]}


class Scene:
    def __init__(self, control, length, rest):
        self.control, self.length, self.rest, self.layers = control, length, rest, []

    def add(self, *groups, clip=None):
        """Adds a layer in front of the ones before it. Clip is a rounded rectangle (x, y, w, h, radius)."""
        layer = {
            "ty": 4,
            "ind": 0,
            "ip": 0,
            "op": self.length,
            "st": 0,
            "ks": transform(),
            "shapes": list(groups[::-1]),
        }
        if clip:
            layer["hasMask"] = True
            layer["masksProperties"] = [
                {
                    "mode": "a",
                    "inv": False,
                    "o": {"a": 0, "k": 100},
                    "x": {"a": 0, "k": 0},
                    "pt": {"a": 0, "k": rounded_path(*clip)},
                }
            ]
        self.layers.append(layer)

    def json(self):
        layers = self.layers[::-1]
        for index, layer in enumerate(layers):
            layer["ind"] = index + 1
        return {
            "v": "5.7.0",
            "nm": self.control,
            "fr": FPS,
            "ip": 0,
            "op": self.length,
            "w": WIDTH,
            "h": HEIGHT,
            "ddd": 0,
            "assets": [],
            "markers": [{"cm": "rest", "tm": self.rest, "dr": 0}],
            "slots": {slot: {"p": {"a": 0, "k": color(slot)["k"]}} for slot in sorted(used_slots(layers))},
            "layers": layers,
        }


def used_slots(value):
    found = set()
    if isinstance(value, dict):
        found |= {value["sid"]} if "sid" in value else set()
        value = list(value.values())
    if isinstance(value, list):
        for item in value:
            found |= used_slots(item)
    return found


# --- Miniature interface ---


def window(rect, content, focus=0):
    """A window whose parts follow its rectangle, so it can move and resize like a tile."""
    rect = track(rect)
    small = rect.value[2] < 56 or rect.value[3] < 40
    pad, title, bar, gap = (4, 8, 2.6, 2.6) if small else (6.5, 11, 3.6, 3.4)
    dot, dot_x, dot_step = (2.2, 5, 3.5) if small else (2.8, 7, 4.6)

    def part(x, y, w, h):
        return rect.map(lambda r: (r[0] + pad + (r[2] - 2 * pad) * x, r[1] + title + y, (r[2] - 2 * pad) * w, h))

    def line(row, x, w, slot="ink", opacity=0.2):
        return group(rectangle(part(x, row * (bar + gap), w, bar), bar / 2), fill(slot, opacity))

    room = rect.value[3] - title - pad
    parts = [
        group(rectangle(rect, 5), stroke("ink", 0.75, 0.2), fill("surface")),
    ]
    for index, slot in enumerate(("close", "minimize", "zoom")):
        center = rect.map(lambda r, i=index: (r[0] + dot_x + dot_step * i, r[1] + (4.4 if small else 5.8)))
        parts.append(group(ellipse(center, dot), fill("ink", 0.18)))
        parts.append(group(ellipse(center, dot), fill(slot, focus)))

    rows = int((room + gap) // (bar + gap))
    if content == "text":
        parts.append(line(0, 0, 0.52, opacity=0.5))
        for row, width in zip(range(1, rows), (0.94, 0.82, 0.9, 0.55, 0, 0.94, 0.86, 0.9, 0.4, 0, 0.9, 0.7)):
            if width:
                parts.append(line(row, 0, width))
    elif content == "code":
        lines = [
            [(0, 0.3, "accent", 0.75), (0.36, 0.34, "ink", 0.2)],
            [(0.14, 0.5, "ink", 0.2)],
            [(0.14, 0.24, "ink", 0.4), (0.44, 0.36, "accent", 0.4)],
            [(0.28, 0.46, "ink", 0.2)],
            [(0.14, 0.18, "accent", 0.75)],
            [(0, 0.22, "ink", 0.2)],
            [],
            [(0, 0.4, "accent", 0.75)],
            [(0.14, 0.56, "ink", 0.2)],
            [(0.14, 0.34, "ink", 0.4)],
            [(0, 0.16, "ink", 0.2)],
        ]
        for row, spans in zip(range(rows), lines):
            parts += [line(row, x, w, slot, opacity) for x, w, slot, opacity in spans]
    elif content == "chat":
        height = bar * 2
        for row, (x, w, slot, opacity) in enumerate(
            [(0, 0.58, "ink", 0.16), (0.36, 0.64, "accent", 0.8), (0, 0.42, "ink", 0.16), (0.52, 0.48, "accent", 0.8)]
        ):
            y = row * (height + gap)
            if y + height <= room + 1:
                parts.append(group(rectangle(part(x, y, w, height), height / 2.4), fill(slot, opacity)))
    elif content == "grid":
        columns, height = 3, (room - gap) / 2
        for index in range(columns * 2):
            x, y = (index % columns) * 0.355, (index // columns) * (height + gap)
            slot, opacity = ("accent", 0.6) if index == 4 else ("ink", 0.15)
            parts.append(group(rectangle(part(x, y, 0.29, height), 2), fill(slot, opacity)))
    elif content == "photo":
        x, y, w, h = part(0, 0, 1, room).value
        parts.append(
            group(
                group(rectangle((x, y, w, h), 2.5), fill("accent", 0.2)),
                group(ellipse((x + w * 0.74, y + h * 0.3), min(w, h) * 0.24), fill("glow")),
                group(
                    path([(x + 2, y + h), (x + w * 0.34, y + h * 0.34), (x + w * 0.66, y + h)], True),
                    fill("accent", 0.85),
                ),
                group(
                    path([(x + w * 0.4, y + h), (x + w * 0.7, y + h * 0.56), (x + w - 2, y + h)], True),
                    fill("accent", 0.5),
                ),
                at=rect.map(lambda r: (r[0] - rect.value[0], r[1] - rect.value[1])),
            )
        )
    return group(*parts)


def ring(rect, opacity=1, drawn=1):
    """The focus border, with a soft glow around it."""
    outline = track(rect).map(lambda r: (r[0] - 1.25, r[1] - 1.25, r[2] + 2.5, r[3] + 2.5))
    shape = [rectangle(outline, 6)]
    if isinstance(drawn, Track):
        shape.append(trim(0, drawn))
    return group(
        group(*shape, stroke("accent", 6.5, 0.2)),
        group(*shape, stroke("accent", 2.25)),
        opacity=opacity,
    )


def display(x, y, w, h, stand=True):
    parts = []
    if stand:
        parts += [
            group(rectangle((x + w / 2 - 5, y + h - 1, 10, 8)), fill("bezel", 0.7)),
            group(rectangle((x + w / 2 - 15, y + h + 6.5, 30, 2.5), 1.25), fill("bezel")),
        ]
    r = 3.5
    left, top, right = x + 2, y + 2, x + w - 2
    k = r * 0.45
    parts += [
        group(rectangle((x, y, w, h), 5.5), fill("bezel")),
        group(rectangle((left, top, w - 4, h - 4), r), fill("desk")),
        group(rectangle((left, top, w - 4, h - 4), r), fill("accent", 0.14)),
        group(
            path(
                [
                    (left, top + 5),
                    (left, top + r, 0, 0, 0, -r + k),
                    (left + r, top, -r + k, 0, 0, 0),
                    (right - r, top, 0, 0, r - k, 0),
                    (right, top + r, 0, -r + k, 0, 0),
                    (right, top + 5),
                ],
                True,
            ),
            fill("ink", 0.12),
        ),
    ]
    return group(*parts)


def pointer(at, press=1, opacity=1):
    arrow = path([(0, 0), (0, 14.4), (3.3, 11.4), (5.5, 16.4), (7.9, 15.4), (5.7, 10.5), (10.2, 10.3)], True)
    return group(
        group(arrow, stroke("pointerEdge", 2.4), fill("pointerEdge")),
        group(arrow, fill("pointer")),
        at=at,
        scale=press,
        opacity=opacity,
    )


def tap(at):
    return (at, 5, 0.84, OUT), (at + 5, 14, 1, POP)


def ripple(center, *beats, size=26, slot="accent"):
    moves, fades = [], []
    for at in beats:
        moves += [(at, 1, 3, LINEAR), (at + 1, 26, size, OUT)]
        fades += [(at, 1, 0.75, LINEAR), (at + 1, 26, 0, INOUT)]
    return group(ellipse(center, Track(3, *moves)), stroke(slot, 1.75, Track(0, *fades)))


GLYPHS = {
    "left": ([(3.4, 0), (-3.4, 0)], [(-0.7, -2.7), (-3.4, 0), (-0.7, 2.7)]),
    "right": ([(-3.4, 0), (3.4, 0)], [(0.7, -2.7), (3.4, 0), (0.7, 2.7)]),
    "option": ([(-4, -2.8), (-1.5, -2.8), (1.6, 2.8), (4, 2.8)], [(1.2, -2.8), (4, -2.8)]),
    "shift": (
        [(0, -3.8), (3.9, 0.2), (1.8, 0.2), (1.8, 3.4), (-1.8, 3.4), (-1.8, 0.2), (-3.9, 0.2), (0, -3.8)],
    ),
    "one": ([(-1.6, -1.9), (0.4, -3.4), (0.4, 3.4)],),
    "two": ([(-2.1, -1.7, 0, 0, 0.1, -2.4), (2.1, -1.5, 0, -2.5, 0, 1.6), (-2.2, 3.4), (2.3, 3.4)],),
}


def keycaps(y, keys):
    """A centered row of keys. Each key is (glyph, pressed track)."""
    width, gap = 19, 5
    left = (WIDTH - len(keys) * width - (len(keys) - 1) * gap) / 2
    caps = []
    for index, (glyph, pressed) in enumerate(keys):
        x = left + index * (width + gap)
        lines = [path(points) for points in GLYPHS[glyph]]
        caps.append(group(rectangle((x, y + 1.6, width, 16), 4.5), fill("ink", 0.28)))
        caps.append(
            group(
                group(rectangle((x, y, width, 16), 4.5), stroke("ink", 0.75, 0.22), fill("surface")),
                group(rectangle((x, y, width, 16), 4.5), fill("accent", pressed)),
                group(*lines, stroke("ink", 1.5, 0.75), at=(x + width / 2, y + 8)),
                group(*lines, stroke("onAccent", 1.5, pressed), at=(x + width / 2, y + 8)),
                at=pressed.map(lambda p: (0, p * 1.4)),
            )
        )
    return group(*caps)


def held(*beats):
    """A modifier goes down just before the key it modifies and comes up with it."""
    return pulse(*[beat - 5 for beat in beats], hold=13)


# --- Scenes ---

LEFT = (14, 12, 90, 96)
TOP_RIGHT = (112, 12, 90, 44)
BOTTOM_RIGHT = (112, 64, 90, 44)


def focus_visits(*visits, start=0):
    """Focus opacity for a window visited during each (from, to)."""
    moves = []
    for begin, end in visits:
        if begin is not None:
            moves.append((begin, 10, 1, OUT))
        if end is not None:
            moves.append((end, 10, 0, OUT))
    return Track(start, *moves)


def borders():
    """The border draws itself around the focused window, then follows focus to the next two."""
    scene = Scene("bordersEnabled", 300, 80)
    scene.add(window(LEFT, "text", focus_visits((None, 122), (286, None), start=1)))
    scene.add(window(TOP_RIGHT, "photo", focus_visits((122, 196))))
    scene.add(window(BOTTOM_RIGHT, "code", focus_visits((196, 286))))
    rect = Track(LEFT, (120, 22, TOP_RIGHT, OUT), (194, 22, BOTTOM_RIGHT, OUT), (290, 1, LEFT, LINEAR))
    drawn = Track(0, (18, 44, 1, INOUT), (290, 1, 0, LINEAR))
    scene.add(ring(rect, opacity=Track(0, (16, 6, 1, LINEAR), (268, 18, 0, INOUT)), drawn=drawn))
    return scene


def workspace_bar():
    """The pointer clicks a workspace in the bar and its windows slide in: two, then three, then back to one."""
    scene = Scene("workspaceBarEnabled", 300, 0)
    pan = Track((0, 0), (54, 32, (-WIDTH, 0), INOUT), (132, 32, (-2 * WIDTH, 0), INOUT), (218, 38, (0, 0), INOUT))
    x, y, h = 14, 40, 70
    scene.add(
        group(
            window((x, y, 90, h), "text", 1),
            window((x + 98, y, 90, h), "chat"),
            window((x + WIDTH, y, 188, h), "photo", 1),
            window((x + 2 * WIDTH, y, 57, h), "code", 1),
            window((x + 2 * WIDTH + 65.5, y, 57, h), "grid"),
            window((x + 2 * WIDTH + 131, y, 57, h), "text"),
            at=pan,
        )
    )
    chips = [(49, 12, 38, 16), (89, 12, 38, 16), (129, 12, 38, 16)]
    scene.add(group(rectangle((46, 9, 124, 22), 8), stroke("ink", 0.75, 0.2), fill("surface")))
    active = Track(chips[0], (52, 20, chips[1], OUT), (130, 20, chips[2], OUT), (216, 22, chips[0], OUT))
    scene.add(group(rectangle(active, 5.5), fill("accent")))
    lit = [
        Track(1, (54, 8, 0, LINEAR), (220, 8, 1, LINEAR)),
        Track(0, (54, 8, 1, LINEAR), (132, 8, 0, LINEAR)),
        Track(0, (132, 8, 1, LINEAR), (218, 8, 0, LINEAR)),
    ]
    for chip, count, light in zip(chips, (2, 1, 3), lit):
        first = chip[0] + chip[2] / 2 - (count * 7 + (count - 1) * 3) / 2
        for index in range(count):
            icon = (first + index * 10, chip[1] + 4.5, 7, 7)
            scene.add(
                group(
                    group(rectangle(icon, 2.2), fill("ink", 0.38)),
                    group(rectangle(icon, 2.2), fill("onAccent", light)),
                )
            )
    home, second, third, first = (124, 84), (109, 24), (149, 24), (69, 24)
    at = Track(home, (14, 32, second, INOUT), (98, 26, third, INOUT), (180, 30, first, INOUT), (238, 44, home, INOUT))
    scene.add(ripple(second, 50), ripple(third, 128), ripple(first, 214))
    scene.add(pointer(at, Track(1, *tap(48), *tap(126), *tap(212))))
    return scene


def keep_awake():
    """The moon crosses the sky and dozes off, while the display and its coffee stay on."""
    scene = Scene("preventSleepEnabled", 300, 120)
    for index, (x, y, size) in enumerate(
        [(26, 26, 2.2), (46, 12, 1.6), (72, 20, 1.4), (146, 14, 1.6), (172, 30, 2.2), (196, 16, 1.6), (18, 58, 1.4)]
    ):
        first = 12 + index * 37 % 110
        twinkle = Track(
            0.25, (first, 40, 0.8, INOUT), (first + 40, 40, 0.25, INOUT), (first + 130, 24, 0.8, INOUT),
            (first + 154, 24, 0.25, INOUT),
        )
        scene.add(group(ellipse((x, y), size), fill("ink", twinkle)))

    # A disc of radius 8 with a smaller disc cut out of its upper right.
    moon = path(
        [
            (0.8, -8, 0, 0, -5, 0),
            (-8, 0.4, 0, -4.8, 0, 4.4),
            (0, 8, -4.4, 0, 4, 0),
            (7.8, 2.2, -0.9, 3.3, -1.2, 1),
            (3.6, 3.8, 1.8, 0, -3.8, 0),
            (-2.6, -2.4, 0, 3.4, 0, -2.4),
        ],
        True,
    )
    sky = arc(0, 300, (8, 78), (208, 78), 57, ease=LINEAR, step=10)
    scene.add(
        group(
            moon,
            fill("glow"),
            at=Track((8, 78), *sky),
            opacity=Track(0, (6, 34, 1, INOUT), (258, 34, 0, INOUT)),
        )
    )
    for start in (70, 110, 150, 190):
        x, y = next(point for at, step, point, _ in sky if at + step == start)
        rise = Track((x + 3, y - 9), (start, 70, (x - 1, y - 18), OUT), (298, 1, (x + 3, y - 9), LINEAR))
        seen = Track(0, (start, 16, 0.75, INOUT), (start + 40, 30, 0, INOUT))
        scene.add(
            group(
                path([(-1.8, -2.2), (1.8, -2.2), (-1.8, 2.2), (1.8, 2.2)]),
                stroke("ink", 1.3),
                at=rise,
                opacity=seen,
            )
        )

    x, y, w, h = 56, 34, 104, 66
    halo = Track(0.14, (0, 75, 0.3, INOUT), (75, 75, 0.14, INOUT), (150, 75, 0.3, INOUT), (225, 75, 0.14, INOUT))
    scene.add(group(rectangle((x - 3.5, y - 3.5, w + 7, h + 7), 9), fill("accent", halo)))
    scene.add(display(x, y, w, h))
    cup = [(-11, -6), (11, -6), (11, 1, 0, 0, 0, 6), (4, 9, 4, 0, 0, 0), (-4, 9, 0, 0, -4, 0), (-11, 1, 0, 6, 0, 0)]
    center = (x + w / 2 - 1.5, y + h / 2 + 7)
    scene.add(
        group(
            group(path([(11, -3.4), (14, -3.4, 0, 0, 5.4, 0), (10, 5, 6, 0, 0, 0)]), stroke("accent", 2.25), at=center),
            group(path(cup, True), stroke("accent", 1.5), fill("accent"), at=center),
            group(path([(-13, 13), (13, 13)]), stroke("accent", 2.25, 0.5), at=center),
        )
    )
    for index, offset in enumerate((-5, 1, 7)):
        steam = path([(0, 0, 0, 0, -3, -2.6), (0, -6, 3, 2.6, -3, -2.6), (0, -12, 3, 2.6, 0, 0)])
        head, tail, seen = [], [], []
        for cycle in range(3):
            at = 6 + index * 14 + cycle * 88
            head += [(at, 44, 1, INOUT), (at + 74, 1, 0, LINEAR)]
            tail += [(at + 26, 44, 1, INOUT), (at + 74, 1, 0, LINEAR)]
            seen += [(at, 8, 0.6, LINEAR), (at + 60, 8, 0, LINEAR)]
        scene.add(
            group(
                steam,
                trim(Track(0, *tail), Track(0, *head)),
                stroke("accent", 1.75, Track(0, *seen)),
                at=(center[0] + offset - 1, center[1] - 10),
            )
        )
    return scene


def focus_mouse():
    """The pointer wanders into each window and focus follows it, without a click."""
    scene = Scene("focusFollowsMouse", 270, 80)
    scene.add(window(LEFT, "chat", focus_visits((None, 44), (214, None), start=1)))
    scene.add(window(TOP_RIGHT, "code", focus_visits((44, 126))))
    scene.add(window(BOTTOM_RIGHT, "photo", focus_visits((126, 214))))
    scene.add(ring(Track(LEFT, (43, 18, TOP_RIGHT, OUT), (125, 18, BOTTOM_RIGHT, OUT), (213, 18, LEFT, OUT))))
    home, top, bottom = (54, 62), (152, 30), (160, 84)
    at = Track(
        home,
        *arc(20, 46, home, top, 8),
        *arc(104, 40, top, bottom, -4),
        *arc(188, 50, bottom, home, -10),
    )
    scene.add(pointer(at))
    return scene


def focus_edge():
    """Focus steps to the last window, and the next press carries it onto the neighboring display."""
    scene = Scene("focusCrossesMonitorAtEdge", 312, 100)
    beats = [22, 72, 122, 178, 228, 278]
    first, second = (6, 8, 96, 64), (114, 8, 96, 64)
    tiles = [(11, 18, 41.5, 49), (55.5, 18, 41.5, 49), (119, 18, 41.5, 49), (163.5, 18, 41.5, 49)]
    lag = 5
    order = [0, 1, 2, 3, 2, 1, 0]
    scene.add(display(*first), display(*second))
    for index, content in enumerate(("code", "text", "photo", "chat")):
        visits = []
        for step, tile in enumerate(order):
            if tile == index:
                visits.append(
                    (beats[step - 1] + lag if step else None, beats[step] + lag if step < len(beats) else None)
                )
        scene.add(window(tiles[index], content, focus_visits(*visits, start=1 if index == 0 else 0)))
    flash = pulse(beats[1] + 4, beats[4] + 4, rise=4, hold=2, fall=20)
    for x in (first[0] + first[2] - 3, second[0]):
        scene.add(group(rectangle((x, 16, 3, 48), 1.5), fill("accent", flash)))
    moves = [(beat + lag, 20, tiles[tile], OUT) for beat, tile in zip(beats, order[1:])]
    scene.add(ring(Track(tiles[0], *moves)))
    scene.add(
        keycaps(
            95, [("option", held(*beats)), ("left", pulse(*beats[3:])), ("right", pulse(*beats[:3]))]
        )
    )
    return scene


def mouse_to_focused():
    """A key moves focus first, then the pointer jumps into the window that got it."""
    scene = Scene("moveMouseToFocusedWindow", 236, 100)
    left, right = (14, 9, 90, 76), (112, 9, 90, 76)
    there, back = 24, 140
    scene.add(window(left, "text", focus_visits((None, there + 5), (back + 5, None), start=1)))
    scene.add(window(right, "photo", focus_visits((there + 5, back + 5))))
    scene.add(ring(Track(left, (there + 5, 20, right, OUT), (back + 5, 20, left, OUT))))
    home, away = (58, 50), (157, 50)
    flight, wait = 32, 28

    def streak(origin, target, at):
        third = (target[0] - origin[0]) / 3
        rise = 4 * 16 / 3
        return group(
            path([(*origin, 0, 0, third, -rise), (*target, -third, -rise, 0, 0)]),
            trim(
                Track(0, (at + 8, flight, 1, INOUT), (at + 50, 1, 0, LINEAR)),
                Track(0, (at, flight, 1, INOUT), (at + 50, 1, 0, LINEAR)),
            ),
            stroke("accent", 2.5, Track(0, (at, 6, 0.55, LINEAR), (at + 34, 6, 0, LINEAR))),
        )

    scene.add(streak(home, away, there + wait), streak(away, home, back + wait))
    scene.add(ripple(away, there + wait + flight - 4), ripple(home, back + wait + flight - 4))
    at = Track(
        home, *arc(there + wait, flight, home, away, 16), *arc(back + wait, flight, away, home, 16)
    )
    scene.add(pointer(at))
    scene.add(keycaps(95, [("option", held(there, back)), ("left", pulse(back)), ("right", pulse(there))]))
    return scene


def follow_monitor():
    """The focused window is sent to workspace 2 and the view goes with it instead of staying behind."""
    scene = Scene("focusFollowsWindowToMonitor", 260, 100)
    there, back = 24, 150
    x, y, w, h = 32, 5, 152, 84
    clip = (x + 2, y + 2, w - 4, h - 4, 3.5)
    top, height = 17.5, 66
    near, far, half, whole = 38, 110.5, 67.5, 140
    begin, span = 8, 40

    def travel(here, away, ease=INOUT, late=0):
        return Track(here, (there + begin + late, span, away, ease), (back + begin + late, span, here, ease))

    scene.add(display(x, y, w, h, stand=False))
    scene.add(window(travel((near, top, half, height), (near - w, top, half, height)), "code"), clip=clip)
    scene.add(window(travel((near + w, top, whole, height), (far, top, half, height)), "grid"), clip=clip)
    moved = travel((far, top, half, height), (near, top, half, height), late=5)
    lift = Track(1, (there + 2, 12, 1.06, OUT), (there + 44, 18, 1, POP), (back + 2, 12, 1.06, OUT),
                 (back + 44, 18, 1, POP))
    middle = (x + w / 2, top + height / 2)
    scene.add(group(window(moved, "photo", 1), ring(moved), at=middle, anchor=middle, scale=lift), clip=clip)

    first, second = (x + w / 2 - 11, y + 3.1, 9, 2.8), (x + w / 2 + 2, y + 3.1, 9, 2.8)
    for pill in (first, second):
        scene.add(group(rectangle(pill, 1.4), fill("ink", 0.3)))
    scene.add(group(rectangle(travel(first, second), 1.4), fill("accent")))
    modifier = held(there, back)
    scene.add(keycaps(98, [("option", modifier), ("shift", modifier), ("one", pulse(back)), ("two", pulse(there))]))
    return scene


def move_edge():
    """The focused window is pushed over the edge, and the tiles on both displays make room."""
    scene = Scene("moveCrossesMonitorAtEdge", 250, 100)
    there, back = 24, 142
    first, second = (6, 8, 96, 64), (114, 8, 96, 64)
    y, h, half, whole = 18, 49, 41.5, 86

    def travel(here, away, late, span):
        return Track(here, (there + late, span, away, INOUT), (back + late, span, here, INOUT))

    scene.add(display(*first), display(*second))
    scene.add(window(travel((11, y, half, h), (11, y, whole, h), 18, 30), "code"))
    scene.add(window(travel((119, y, whole, h), (163.5, y, half, h), 6, 30), "text"))
    flash = pulse(there + 16, back + 16, rise=4, hold=2, fall=20)
    for x in (first[0] + first[2] - 3, second[0]):
        scene.add(group(rectangle((x, 16, 3, 48), 1.5), fill("accent", flash)))
    moved = travel((55.5, y, half, h), (119, y, half, h), 6, 36)
    scene.add(group(window(moved, "photo", 1), ring(moved)))
    modifier = held(there, back)
    scene.add(
        keycaps(
            95, [("option", modifier), ("shift", modifier), ("left", pulse(back)), ("right", pulse(there))]
        )
    )
    return scene


def mouse_warp():
    """The pointer leaves through one display's edge and comes out of the matching edge on the other."""
    scene = Scene("mouseWarpEnabled", 250, 26)
    first, second = (6, 12, 84, 58), (126, 34, 84, 58)
    there, back = 20, 144
    scene.add(display(*first), display(*second))
    scene.add(window((16, 25, 50, 36), "text"), window((150, 47, 50, 36), "chat"))
    flash = pulse(there + 30, back + 30, rise=6, hold=6, fall=26)
    for x, y in ((first[0] + first[2] - 3, 24), (second[0], 46)):
        scene.add(group(rectangle((x - 2, y - 2, 7, 36), 3.5), fill("accent", flash.map(lambda v: v * 0.3))))
        scene.add(group(rectangle((x, y, 3, 32), 1.5), fill("accent", flash)))
    for index in range(4):
        p = (index + 0.5) / 4
        blink = pulse(there + 34 + index * 4, back + 34 + (3 - index) * 4, rise=4, hold=2, fall=18)
        center = (first[0] + first[2] + 3 + 30 * p, 40 + 22 * p)
        scene.add(group(ellipse(center, 3), fill("accent", blink.map(lambda v: 0.18 + 0.82 * v))))

    def inside(rect):
        x, y, w, h = rect
        return (x + 2, y + 2, w - 4, h - 4, 3.5)

    home, exit_point = (36, 44), (96, 40)
    entry, away = (114, 62), (170, 62)
    scene.add(
        pointer(Track(home, (there, 34, exit_point, IN), (back + 40, 40, home, OUT))), clip=inside(first)
    )
    scene.add(
        pointer(Track(entry, (there + 40, 40, away, OUT), (back, 34, entry, IN))), clip=inside(second)
    )
    return scene


def hidden_icons():
    """The menu bar icons tuck themselves behind OmniWM, and a click on it shows them in a bar below."""
    scene = Scene("hiddenBarEnabled", 330, 190)
    scene.add(window((14, 50, 84, 62), "text"))
    scene.add(group(rectangle((8, 9, 200, 25), 8), stroke("ink", 0.75, 0.2), fill("surface")))
    for x, w, opacity in ((17, 7, 0.65), (30, 22, 0.5), (57, 15, 0.25), (77, 15, 0.25)):
        scene.add(group(rectangle((x, 18 if w != 7 else 18, w, 7), 3.5), fill("ink", opacity)))
    home = (192, 21.5)

    def icon(kind, **placement):
        ink = stroke("ink", 1.6, 0.75)
        if kind == "ring":
            items = [
                group(ellipse((0, 0), 9.5), ink),
                group(ellipse((0, 0), 3), fill("ink", 0.75)),
            ]
        elif kind == "battery":
            items = [
                group(rectangle((-6, -3.6, 11, 7.2), 2), ink),
                group(rectangle((-4.2, -1.8, 5, 3.6), 0.8), fill("ink", 0.75)),
                group(path([(7, -1.2), (7, 1.2)]), ink),
            ]
        elif kind == "waves":
            items = [
                group(path([(-5.6, -1.6, 0, 0, 3.2, -3), (5.6, -1.6, -3.2, -3, 0, 0)]), ink),
                group(path([(-3, 1.2, 0, 0, 1.7, -1.6), (3, 1.2, -1.7, -1.6, 0, 0)]), ink),
                group(ellipse((0, 4), 2.2), fill("ink", 0.75)),
            ]
        else:
            items = [
                group(path([(x, 4), (x, top)]), ink) for x, top in ((-4.5, 0.5), (-1.5, -4), (1.5, -1.5), (4.5, -3))
            ]
        return group(*items, **placement)

    kinds = ["ring", "bars", "waves", "battery"]
    for index, kind in enumerate(kinds):
        x = 106 + index * 21
        leave, enter = 24 + (3 - index) * 7, 280 + (3 - index) * 6
        scene.add(
            icon(
                kind,
                at=Track((x, home[1]), (leave, 24, home, IN), (enter, 24, (x, home[1]), OUT)),
                scale=Track(1, (leave, 24, 0.2, IN), (enter, 24, 1, OUT)),
                opacity=Track(1, (leave + 14, 10, 0, LINEAR), (enter, 8, 1, LINEAR)),
            )
        )
    rays = []
    for index in range(8):
        angle = index * math.pi / 4
        inner, outer = 2.6, 6.4 if index % 2 == 0 else 5.4
        rays.append(path([(inner * math.cos(angle), inner * math.sin(angle)),
                          (outer * math.cos(angle), outer * math.sin(angle))]))
    scene.add(group(ellipse(home, 19), fill("accent", Track(0, (130, 8, 0.2, OUT), (244, 14, 0, INOUT)))))
    scene.add(
        group(
            *rays,
            stroke("accent", 1.9),
            at=home,
            rotation=Track(0, (26, 60, 180, INOUT), (278, 44, 0, INOUT)),
            scale=Track(1, (44, 16, 1.18, OUT), (62, 20, 1, INOUT), (128, 5, 0.84, OUT), (133, 14, 1, POP)),
        )
    )
    shelf = (108, 41, 96, 28)
    anchor = (home[0], shelf[1])
    shown = Track(0, (134, 8, 1, LINEAR), (246, 12, 0, LINEAR))
    grown = Track(0.7, (134, 20, 1, POP), (246, 12, 0.85, IN), (320, 1, 0.7, LINEAR))
    icons = [
        icon(
            kind,
            at=(122 + index * 22.5, 55),
            scale=Track(0.3, (142 + index * 5, 18, 1, POP), (320, 1, 0.3, LINEAR)),
            opacity=Track(0, (142 + index * 5, 8, 1, LINEAR), (320, 1, 0, LINEAR)),
        )
        for index, kind in enumerate(kinds)
    ]
    scene.add(
        group(
            group(rectangle(shelf, 9), stroke("ink", 0.75, 0.2), fill("surface")),
            group(rectangle(shelf, 9), stroke("accent", 1.5, 0.55)),
            *icons,
            at=anchor,
            anchor=anchor,
            scale=grown,
            opacity=shown,
        )
    )
    rest, target = (150, 98), (191, 23)
    scene.add(ripple((192, 21.5), 132))
    scene.add(
        pointer(
            Track(rest, *arc(94, 34, rest, target, -6), *arc(214, 40, target, rest, 6)),
            Track(1, *tap(128)),
            Track(0, (84, 14, 1, LINEAR), (250, 16, 0, LINEAR)),
        )
    )
    return scene


def dim_inactive():
    """Everything but the focused window dims, and the light moves along with focus."""
    scene = Scene("inactiveDimmingEnabled", 290, 60)
    turns = [(LEFT, "photo", 24, 98), (TOP_RIGHT, "chat", 98, 172), (BOTTOM_RIGHT, "code", 172, 250)]
    for index, (rect, content, begin, end) in enumerate(turns):
        focus = focus_visits((None, end), (252, None), start=1) if index == 0 else focus_visits((begin, end))
        scene.add(window(rect, content, focus))
        if index == 0:
            shade = Track(0, (98, 24, 0.42, INOUT), (250, 26, 0, INOUT))
        elif index == 1:
            shade = Track(0, (24, 24, 0.42, INOUT), (98, 24, 0, INOUT), (172, 24, 0.42, INOUT), (250, 26, 0, INOUT))
        else:
            shade = Track(0, (24, 24, 0.42, INOUT), (172, 24, 0, INOUT))
        scene.add(group(rectangle(rect, 5), fill("shade", shade)))
    return scene


SCENES = [
    borders,
    workspace_bar,
    keep_awake,
    focus_mouse,
    focus_edge,
    mouse_to_focused,
    follow_monitor,
    move_edge,
    mouse_warp,
    hidden_icons,
    dim_inactive,
]


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--output", type=Path, default=OUTPUT)
    output = parser.parse_args().output
    for draw in SCENES:
        scene = draw()
        text = json.dumps(scene.json(), separators=(",", ":")) + "\n"
        (output / f"control-example-{scene.control}.json").write_text(text)


if __name__ == "__main__":
    main()
