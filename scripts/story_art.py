"""Original vector scenes for the App Store story: covers, episode stills and video frames."""

import math
import random

W, H = 1600, 900


def linear(name, *stops):
    """A top-to-bottom gradient; each stop is (offset, color) with an optional opacity."""
    body = "".join(
        f'<stop offset="{s[0]}" stop-color="{s[1]}" stop-opacity="{s[2] if len(s) > 2 else 1}"/>'
        for s in stops
    )
    return f'<linearGradient id="{name}" x1="0" y1="0" x2="0" y2="1">{body}</linearGradient>'


def sky(*colors):
    stops = [(i / (len(colors) - 1), c) for i, c in enumerate(colors)]
    return f'<defs>{linear("sky", *stops)}</defs><rect width="{W}" height="{H}" fill="url(#sky)"/>'


def glow(x, y, r, color, core=None, core_r=0):
    name = f"g{int(x)}{int(y)}{int(r)}"
    out = (
        f'<defs><radialGradient id="{name}"><stop offset="0" stop-color="{color}" stop-opacity=".85"/>'
        f'<stop offset=".35" stop-color="{color}" stop-opacity=".35"/>'
        f'<stop offset="1" stop-color="{color}" stop-opacity="0"/></radialGradient></defs>'
        f'<circle cx="{x}" cy="{y}" r="{r}" fill="url(#{name})"/>'
    )
    return out + (f'<circle cx="{x}" cy="{y}" r="{core_r}" fill="{core}"/>' if core else "")


def stars(seed, count, bottom, opacity=0.9):
    rng = random.Random(seed)
    return "".join(
        f'<circle cx="{rng.uniform(0, W):.0f}" cy="{rng.uniform(0, bottom):.0f}" '
        f'r="{rng.choice([1.2, 1.6, 2.2, 3])}" fill="#fff" opacity="{rng.uniform(0.25, opacity):.2f}"/>'
        for _ in range(count)
    )


def ridge(seed, y, height, rough=0.52, detail=7):
    """Midpoint displacement: a natural skyline as a list of points."""
    rng = random.Random(seed)
    points = [rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)]
    scale = 1.0
    for _ in range(detail):
        scale *= rough
        nxt = []
        for a, b in zip(points, points[1:]):
            nxt += [a, (a + b) / 2 + rng.uniform(-scale, scale)]
        points = [*nxt, points[-1]]
    step = W / (len(points) - 1)
    return [(i * step, y - p * height) for i, p in enumerate(points)]


def fill(points, color, opacity=1.0):
    body = " L".join(f"{x:.1f} {y:.1f}" for x, y in points)
    return f'<path d="M{body} L{W} {H} L0 {H}Z" fill="{color}" opacity="{opacity}"/>'


def height_at(points, x):
    step = points[1][0] - points[0][0]
    i = max(0, min(int(x / step), len(points) - 2))
    t = (x - points[i][0]) / step
    return points[i][1] + (points[i + 1][1] - points[i][1]) * t


def pines(seed, points, color, low, high, gap):
    rng = random.Random(seed)
    out, x = [], -20.0
    while x < W + 20:
        base = height_at(points, min(max(x, 0), W - 1)) + 14
        h = rng.uniform(low, high)
        for level, width in ((0.0, 0.17), (0.24, 0.24), (0.48, 0.31)):
            top = base - h * (1 - level)
            bottom = base - h * max(0.0, 0.52 - level)
            out.append(f"M{x:.1f} {top:.1f}L{x + h * width:.1f} {bottom:.1f}H{x - h * width:.1f}Z")
        x += rng.uniform(gap * 0.5, gap * 1.4)
    return f'<path d="{"".join(out)}" fill="{color}"/>'


def mist(y, height, color, opacity):
    name = f"m{int(y)}{int(height)}"
    return (
        f"<defs>{linear(name, (0, color, 0), (0.55, color, opacity), (1, color, 0))}</defs>"
        f'<rect y="{y}" width="{W}" height="{height}" fill="url(#{name})"/>'
    )


def clouds(seed, y, spread, color, opacity, count=9):
    rng = random.Random(seed)
    out = []
    for _ in range(count):
        cx, cy, rx = rng.uniform(-80, W + 80), y + rng.uniform(-spread, spread), rng.uniform(130, 330)
        out.append(f'<ellipse cx="{cx:.0f}" cy="{cy:.0f}" rx="{rx:.0f}" ry="{rx * 0.085:.0f}"/>')
    return (
        '<defs><filter id="soft" x="-20%" y="-200%" width="140%" height="500%">'
        '<feGaussianBlur stdDeviation="11"/></filter></defs>'
        f'<g fill="{color}" opacity="{opacity}" filter="url(#soft)">{"".join(out)}</g>'
    )


def balloon(x, y, size, a, b, dark="#3a1830"):
    """A hot-air balloon: envelope of six gores, shaded on the right, and a basket."""
    gores = []
    for i, k in enumerate((1.0, 0.68, 0.3)):
        gores.append(
            f'<path d="M0 -100C{100 * k * 1.34:.1f} -100 {100 * k * 1.2:.1f} 4 {22 * k:.1f} 92'
            f'H{-22 * k:.1f}C{-100 * k * 1.2:.1f} 4 {-100 * k * 1.34:.1f} -100 0 -100Z" '
            f'fill="{a if i % 2 == 0 else b}"/>'
        )
    shade = (
        '<path d="M0 -100C134 -100 120 4 22 92H8C70 0 70 -84 0 -100Z" fill="#2b0f33" opacity=".22"/>'
        '<path d="M-20 -93C-86 -78 -92 -20 -60 24C-74 -30 -58 -76 -20 -93Z" fill="#fff" opacity=".28"/>'
    )
    basket = (
        f'<path d="M-20 92L-13 126M20 92L13 126M0 92V126" stroke="{dark}" stroke-width="2.4"/>'
        f'<rect x="-16" y="124" width="32" height="24" rx="5" fill="{dark}"/>'
        '<rect x="-16" y="124" width="32" height="6" rx="3" fill="#c98a5a"/>'
    )
    return f'<g transform="translate({x} {y}) scale({size})">{"".join(gores)}{shade}{basket}</g>'


def water(y, top, bottom, light, sun_x, seed):
    rng = random.Random(seed)
    out = [
        f"<defs>{linear('sea', (0, top), (1, bottom))}</defs>",
        f'<rect y="{y}" width="{W}" height="{H - y}" fill="url(#sea)"/>',
    ]
    for i in range(46):
        t = (i / 46) ** 1.5
        yy = y + 5 + t * (H - y)
        width = rng.uniform(26, 84) * (0.7 + 2.4 * t)
        xx = sun_x + rng.gauss(0, 34 + 130 * t)
        out.append(
            f'<rect x="{xx - width / 2:.0f}" y="{yy:.0f}" width="{width:.0f}" height="{2 + 6 * t:.1f}" '
            f'rx="3" fill="{light}" opacity="{rng.uniform(0.35, 0.85):.2f}"/>'
        )
    return "".join(out)


def valley(seed, layers, trees=None):
    """Ridges from far to near, with mist between them."""
    out = []
    for i, (y, height, color, haze) in enumerate(layers):
        line = ridge(seed + i, y, height)
        out.append(fill(line, color))
        if trees and i >= len(layers) - len(trees):
            low, high, gap = trees[i - len(layers) + len(trees)]
            out.append(pines(seed + 50 + i, line, color, low, high, gap))
        if haze:
            out.append(mist(y - 20, 210, haze, 0.42))
    return "".join(out)


RED, CREAM, ORANGE = "#d8344a", "#ffe6b0", "#ff7a3c"


def sky_journal():
    return (
        sky("#2b3f86", "#8a6bb0", "#f59a86", "#ffd59a")
        + glow(1080, 520, 560, "#fff0b8", "#fff6d8", 74)
        + clouds(3, 330, 90, "#ffd9c4", 0.55)
        + valley(
            20,
            [
                (560, 70, "#a77aa8", "#ffd7b8"),
                (640, 80, "#74579a", "#f7b7a8"),
                (735, 70, "#46407c", "#b98ab0"),
                (835, 45, "#1f2550", None),
            ],
            [(26, 62, 20), (60, 130, 34)],
        )
        + balloon(560, 330, 1.75, RED, CREAM)
        + balloon(1010, 250, 0.82, "#2f8f9d", "#f7e3b4")
        + balloon(1290, 400, 0.5, "#f2a53a", "#fff1cf")
        + balloon(250, 470, 0.42, "#7b4fb5", "#ffd6a0")
    )


def first_light():
    return (
        sky("#31559a", "#7d9ccf", "#ffc6a0", "#ffe3b0")
        + glow(420, 545, 520, "#fff3c4", "#fffbe6", 66)
        + valley(
            31,
            [
                (585, 60, "#93a0cc", "#ffe0c0"),
                (670, 70, "#5f74ad", "#f5c4b0"),
                (790, 50, "#2c4478", None),
            ],
            [(30, 70, 24)],
        )
        + balloon(1040, 560, 1.9, "#f2a53a", "#fff1cf")
    )


def above_the_pines():
    return (
        sky("#17306c", "#5c5aa6", "#e0808c", "#ffbe86")
        + glow(470, 480, 520, "#ffe9b0", "#fff4d2", 78)
        + clouds(8, 250, 70, "#f7b9b0", 0.4)
        + valley(
            44,
            [
                (560, 95, "#8d6aa6", "#ffbfa0"),
                (660, 80, "#5a4a8c", "#d98fa0"),
                (760, 60, "#2f3068", "#7a5a94"),
                (850, 40, "#131a3e", None),
            ],
            [(40, 90, 22), (90, 210, 44)],
        )
        + balloon(1080, 330, 2.05, RED, CREAM)
    )


def blue_hour():
    return (
        sky("#0c1238", "#232a6e", "#5b4a9c", "#b77fb4")
        + stars(5, 170, 470)
        + glow(1230, 210, 260, "#dfe4ff", "#f4f2ff", 52)
        + valley(
            61,
            [
                (610, 70, "#4b4790", "#a583bd"),
                (710, 70, "#2b2c68", "#5a4f98"),
                (825, 45, "#0f1436", None),
            ],
            [(40, 110, 30)],
        )
        + glow(560, 380, 330, "#ffb060")
        + balloon(560, 380, 1.7, "#ff8a3c", "#ffe08a")
    )


def crosswind():
    return (
        sky("#0f6f8c", "#46b0b8", "#bfe6d2", "#fff0c4")
        + glow(900, 560, 480, "#fff6cc")
        + clouds(12, 280, 130, "#ffffff", 0.75, 14)
        + valley(
            72,
            [
                (640, 60, "#6fb7b4", "#eafbe4"),
                (735, 60, "#2f8a92", "#a9ddd0"),
                (840, 40, "#0d4f62", None),
            ],
            [(30, 80, 26)],
        )
        + f'<g transform="rotate(9 900 330)">{balloon(1010, 330, 1.5, "#fff1cf", RED)}</g>'
        + f'<g transform="rotate(12 380 260)">{balloon(400, 300, 0.85, ORANGE, CREAM)}</g>'
    )


def harbor_lights():
    rocks = ridge(91, 800, 60)
    lighthouse = (
        '<path d="M1130 720L1150 300H1230L1250 720Z" fill="#f6efe6"/>'
        '<path d="M1146.700 370L1143 445H1237L1233.300 370ZM1139 530L1135 610H1245L1241 530Z" fill="#d23c46"/>'
        '<path d="M1200 300H1230L1250 720H1205Z" fill="#20204a" opacity=".25"/>'
        '<rect x="1136" y="286" width="108" height="16" rx="4" fill="#1b1d3d"/>'
        '<rect x="1156" y="226" width="68" height="60" fill="#ffe9a0"/>'
        '<path d="M1156 226V286M1190 226V286M1224 226V286" stroke="#1b1d3d" stroke-width="6"/>'
        '<path d="M1146 228Q1190 160 1234 228Z" fill="#b52c3a"/>'
    )
    beam = (
        '<defs><linearGradient id="beam" x1="1" x2="0" y1="0" y2="0">'
        '<stop offset="0" stop-color="#ffedb0" stop-opacity=".85"/>'
        '<stop offset="1" stop-color="#ffedb0" stop-opacity="0"/></linearGradient></defs>'
        '<path d="M1185 246L0 60V420L1185 268Z" fill="url(#beam)"/>'
    )
    return (
        sky("#0a1434", "#1c2f66", "#3f5a94", "#7f93b8")
        + stars(7, 130, 420)
        + clouds(6, 480, 40, "#93a5cc", 0.4)
        + water(600, "#33508a", "#0a1636", "#ffe6a0", 640, 4)
        + beam
        + glow(1190, 256, 300, "#ffe08a")
        + f'<path d="M{" L".join(f"{x:.0f} {y - 150 * math.exp(-(((x - 1210) / 330) ** 2)):.0f}" for x, y in rocks)} L{W} {H} L0 {H}Z" fill="#0b1027"/>'
        + lighthouse
    )


def north_station():
    aurora = []
    for i, (color, y, seed) in enumerate(
        [("#4dffb5", 300, 1), ("#37d6d0", 240, 2), ("#a070ff", 180, 3)]
    ):
        rng = random.Random(seed)
        phase = rng.uniform(0, 6)
        top = [(x, y - 210 + 60 * math.sin(x / 210 + phase)) for x in range(-200, W + 201, 40)]
        low = [(x, y + 130 + 80 * math.sin(x / 260 + phase + 0.6)) for x in range(W + 200, -201, -40)]
        path = " L".join(f"{x} {yy:.0f}" for x, yy in top + low)
        aurora.append(
            f"<defs>{linear(f'au{i}', (0, color, 0), (0.72, color, 0.62), (1, color, 0))}"
            f'<filter id="ab{i}"><feGaussianBlur stdDeviation="20"/></filter></defs>'
            f'<path d="M{path}Z" fill="url(#au{i})" filter="url(#ab{i})"/>'
        )
    cabin = (
        '<path d="M560 700H800V790H560Z" fill="#3c2434"/>'
        '<path d="M530 706L680 612L830 706Z" fill="#e8f1ff"/><path d="M548 712L680 630L812 712Z" fill="#2a1a2c"/>'
        '<rect x="600" y="722" width="44" height="40" fill="#ffd27a"/>'
        '<rect x="716" y="722" width="44" height="40" fill="#ffd27a"/>'
        '<path d="M1010 780L1044 420L1078 780M1022 660H1066M1016 720H1072M1030 560H1058M1036 490H1052" '
        'stroke="#1b2444" stroke-width="7" fill="none"/><circle cx="1044" cy="414" r="9" fill="#ff5a5a"/>'
    )
    return (
        sky("#060d2a", "#0d2350", "#1d4a6e", "#2f6f80")
        + stars(9, 190, 560)
        + "".join(aurora)
        + valley(83, [(620, 110, "#1a3560", None), (700, 60, "#5f86ad", None)], [(30, 74, 30)])
        + fill(ridge(86, 780, 22), "#dfeafb")
        + glow(680, 745, 230, "#ffc870")
        + cabin
        + glow(1044, 414, 70, "#ff5a5a")
        + fill(ridge(87, 836, 16), "#c3d5ef")
    )


def summer_drift():
    boat = (
        '<path d="M620 640L600 236Q770 420 800 640Z" fill="#fff6e6"/>'
        '<path d="M700 640L600 236Q770 420 800 640Z" fill="#ff9c7a" opacity=".35"/>'
        '<path d="M584 636L590 280Q500 470 462 636Z" fill="#ffd9b4"/>'
        '<path d="M592 226V664" stroke="#4a1f3c" stroke-width="9"/>'
        '<path d="M430 660H842Q800 740 730 744H520Q456 734 430 660Z" fill="#5a1f3f"/>'
        '<path d="M430 660H842L834 678H437Z" fill="#fff1dc"/>'
    )
    return (
        sky("#5b2a78", "#c8487e", "#ff8a62", "#ffd584")
        + glow(1060, 540, 600, "#fff0ae", "#fff7d6", 118)
        + clouds(15, 260, 110, "#ffb79a", 0.55)
        + fill(ridge(101, 610, 34), "#a24b7c", 0.55)
        + water(610, "#e0656c", "#5a1f5c", "#ffe9a4", 1060, 6)
        + boat
        + '<path d="M440 752Q640 790 850 752" stroke="#ffd9a4" stroke-width="6" fill="none" opacity=".6"/>'
    )


def last_ascent():
    peak = [(180, 900), (470, 560), (560, 590), (800, 170), (890, 300), (950, 270), (1130, 560), (1230, 530), (1500, 900)]
    lit = "M800 170L560 590L470 560L180 900H760L800 620L740 470L830 330Z"
    path = " L".join(f"{x} {y}" for x, y in peak)
    return (
        sky("#1c2a5c", "#5a4a8a", "#ea7a5a", "#ffc27a")
        + stars(11, 60, 260, 0.6)
        + glow(300, 520, 560, "#ffd890", "#fff0c4", 62)
        + fill(ridge(111, 640, 90), "#7a5088", 0.75)
        + mist(560, 260, "#ffb48a", 0.5)
        + f'<path d="M{path}Z" fill="#2c2f62"/>'
        + f'<path d="{lit}" fill="#c96a72"/>'
        + '<path d="M800 170L690 362L742 338L770 392L812 330L858 384L890 342L926 372L950 270L890 300Z" fill="#fff4ea"/>'
        + '<path d="M800 170L812 330L858 384L890 342L926 372L950 270L890 300Z" fill="#b8bfe6"/>'
        + '<path d="M800 172V104" stroke="#2a1530" stroke-width="6"/><path d="M802 104L862 122L802 142Z" fill="#ff5a3c"/>'
        + mist(700, 220, "#f0a08a", 0.55)
        + valley(118, [(850, 40, "#171b40", None)], [(50, 120, 34)])
    )


def wild_coast():
    def cliff(points, color):
        return f'<path d="M{" L".join(f"{x} {y}" for x, y in points)}Z" fill="{color}"/>'

    foam = "".join(
        f'<path d="M{x} {y}q{w / 4} -14 {w / 2} 0t{w / 2} 0" stroke="#f2fffb" stroke-width="{s}" '
        f'fill="none" opacity="{o}" stroke-linecap="round"/>'
        for x, y, w, s, o in [
            (620, 700, 300, 9, 0.9), (900, 742, 420, 8, 0.75), (640, 784, 420, 10, 0.85),
            (1120, 812, 380, 9, 0.7), (700, 850, 460, 11, 0.8), (760, 640, 220, 6, 0.7),
        ]
    )  # fmt: skip
    birds = "".join(
        f'<path d="M{x} {y}q{s} -{s * 0.7:.0f} {s * 1.6:.0f} 0q{s * 0.7:.0f} -{s * 0.7:.0f} {s * 1.6:.0f} 0" '
        'stroke="#23405c" stroke-width="5" fill="none" stroke-linecap="round"/>'
        for x, y, s in [(760, 210, 20), (860, 260, 15), (690, 290, 13)]
    )
    return (
        sky("#2f86b8", "#7cc4d4", "#d9efdc", "#fff2cc")
        + glow(980, 430, 460, "#fffbe0", "#ffffff", 50)
        + clouds(21, 200, 100, "#ffffff", 0.8, 11)
        + water(560, "#3fb5b8", "#0c5a78", "#fffbe0", 980, 8)
        + cliff([(1010, 640), (1030, 440), (1070, 400), (1130, 410), (1160, 500), (1180, 640)], "#6d6a78")
        + cliff([(1080, 404), (1130, 410), (1160, 500), (1180, 640), (1110, 640)], "#4b4a62")
        + cliff([(1290, 610), (1306, 520), (1340, 500), (1370, 530), (1384, 610)], "#7d7a88")
        + cliff([(0, 900), (0, 250), (170, 262), (300, 330), (330, 440), (420, 520), (440, 640), (560, 720), (600, 900)], "#57566c")
        + cliff([(0, 250), (170, 262), (300, 330), (330, 440), (240, 420), (150, 350), (0, 340)], "#5fae62")
        + cliff([(330, 440), (420, 520), (440, 640), (560, 720), (600, 900), (380, 900), (340, 660)], "#3f3f58")
        + foam
        + birds
    )  # fmt: skip


SCENES = {
    f.__name__.replace("_", "-"): f
    for f in (
        sky_journal, first_light, above_the_pines, blue_hour, crosswind,
        harbor_lights, north_station, summer_drift, last_ascent, wild_coast,
    )
}  # fmt: skip


def svg(name):
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">'
        f"{SCENES[name]()}</svg>"
    )
