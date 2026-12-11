#!/usr/bin/env python3
"""Generate Folderframe's Icon Composer layers from closed vector shapes.

The folder matches Foldertone's silhouette; its front panel is a strip of film: three frames
between rows of sprocket holes, where Foldertone shows a sound wave.
"""

import json
import logging
from pathlib import Path

log = logging.getLogger(__name__)
ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "Folderframe" / "AppIcon.icon"
WHITE = "srgb:1.00000,1.00000,1.00000,1.00000"
RED = "srgb:0.80000,0.25098,0.18039,1.00000"


def svg(path: str) -> str:
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" '
        'viewBox="0 0 1024 1024" fill="none">\n'
        f'  <path d="{path}" fill="white"/>\n</svg>\n'
    )


def layer(name: str, color: str, glass: bool = True) -> dict:
    return {
        "image-name": f"{name}.svg",
        "name": name,
        "glass": glass,
        "fill-specializations": [{"value": {"solid": color}}],
    }


def group(*layers: dict) -> dict:
    return {
        "layers": list(layers),
        "lighting": "individual",
        "shadow": {"kind": "neutral", "opacity": 0.5},
        "specular": True,
        "translucency": {"enabled": False, "value": 0.5},
    }


def rounded_rect(x: float, y: float, width: float, height: float, radius: float) -> str:
    """A closed rounded rectangle whose top-left corner is at (x, y)."""
    right, bottom = x + width, y + height
    return (
        f"M{x + radius:g} {y:g} H{right - radius:g} Q{right:g} {y:g} {right:g} {y + radius:g} "
        f"V{bottom - radius:g} Q{right:g} {bottom:g} {right - radius:g} {bottom:g} "
        f"H{x + radius:g} Q{x:g} {bottom:g} {x:g} {bottom - radius:g} V{y + radius:g} "
        f"Q{x:g} {y:g} {x + radius:g} {y:g} Z"
    )


# The film strip spans the front panel inside its rounded corners.
LEFT, RIGHT = 248, 776
HOLE, GAP = (40, 30), 24


def main() -> None:
    # Seven sprocket holes per row, and three frames between the rows.
    xs = [LEFT + round(i * (RIGHT - HOLE[0] - LEFT) / 6) for i in range(7)]
    holes = [rounded_rect(x, y, *HOLE, 8) for y in (392, 710) for x in xs]
    frame_width = (RIGHT - LEFT - 2 * GAP) / 3
    frames = [
        rounded_rect(LEFT + i * (frame_width + GAP), 450, frame_width, 232, 14) for i in range(3)
    ]
    paths = {
        "back": "M184 340 V300 Q184 252 232 252 H388 Q412 252 428 272 "
        "L474 324 H792 Q840 324 840 372 V680 Q840 728 792 728 H232 "
        "Q184 728 184 680 Z",
        "front": "M184 408 Q184 360 232 360 H792 Q840 360 840 408 "
        "V724 Q840 772 792 772 H232 Q184 772 184 724 Z",
        "frame": " ".join(holes + frames),
    }
    assets = ICON / "Assets"
    assets.mkdir(parents=True, exist_ok=True)
    for name, path in paths.items():
        (assets / f"{name}.svg").write_text(svg(path))
    document = {
        "fill-specializations": [
            {"value": {"linear-gradient": [
                "extended-srgb:1.00000,0.55294,0.47059,1.00000",
                "extended-srgb:0.80000,0.25098,0.18039,1.00000",
            ]}},
            {"appearance": "dark", "value": {"linear-gradient": [
                "extended-srgb:0.40000,0.12549,0.09412,1.00000",
                "extended-srgb:0.17647,0.05490,0.04314,1.00000",
            ]}},
        ],
        # Topmost first. The frame is printed on the glass front, like Foldertone's sound wave.
        "groups": [
            group(layer("frame", RED, glass=False), layer("front", WHITE)),
            group(layer("back", "srgb:1.00000,0.80392,0.76471,1.00000")),
        ],
        "supported-platforms": {"squares": "shared"},
    }
    (ICON / "icon.json").write_text(json.dumps(document, indent=2) + "\n")
    log.info("Generated %s", ICON.relative_to(ROOT))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    main()
