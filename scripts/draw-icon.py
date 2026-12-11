#!/usr/bin/env python3
"""Generate Folderframe's Icon Composer layers from closed vector shapes.

The folder matches Foldertone's silhouette; its front panel is a film frame, with sprocket holes
along the top and bottom edges around a play symbol.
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


def hole(x: int, y: int, width: int = 40, height: int = 30, radius: int = 8) -> str:
    """A rounded sprocket hole whose top-left corner is at (x, y)."""
    right, bottom = x + width, y + height
    return (
        f"M{x + radius} {y} H{right - radius} Q{right} {y} {right} {y + radius} "
        f"V{bottom - radius} Q{right} {bottom} {right - radius} {bottom} "
        f"H{x + radius} Q{x} {bottom} {x} {bottom - radius} V{y + radius} "
        f"Q{x} {y} {x + radius} {y} Z"
    )


def main() -> None:
    # Seven holes per row, evenly spread inside the front panel's rounded corners.
    xs = [248 + round(i * (776 - 40 - 248) / 6) for i in range(7)]
    holes = " ".join(hole(x, y) for y in (392, 710) for x in xs)
    paths = {
        "back": "M184 340 V300 Q184 252 232 252 H388 Q412 252 428 272 "
        "L474 324 H792 Q840 324 840 372 V680 Q840 728 792 728 H232 "
        "Q184 728 184 680 Z",
        "front": "M184 408 Q184 360 232 360 H792 Q840 360 840 408 "
        "V724 Q840 772 792 772 H232 Q184 772 184 724 Z",
        "frame": holes
        + " M466 482 Q466 462 484 473 L612 551 Q631 562 612 573 "
        "L484 651 Q466 662 466 642 Z",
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
        # Topmost first. The frame is printed on the glass front, like Foldertone's play symbol.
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
