# /// script
# dependencies = ["pillow"]
# ///
"""Draw original looping balloon flights for the App Store screenshots."""

import math
import random
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps

FILMS = [
    ("Sky Journal.S01E01.First Light", "#305796", "#ffbf88"),
    ("Sky Journal.S01E02.Above the Pines", "#144378", "#ff8462"),
    ("Sky Journal.S02E01.Blue Hour", "#241d60", "#ce83bb"),
    ("Sky Journal.S02E02.Crosswind", "#006e88", "#ffdd92"),
    ("Wild Coast (2026)", "#19366d", "#82e2df"),
    ("Summer Drift (2025)", "#953d66", "#ffd47f"),
    ("The Last Ascent (2024)", "#223058", "#f26e44"),
]


def landscape(index, sky, horizon):
    rng = random.Random(index)
    image = ImageOps.colorize(
        Image.linear_gradient("L").resize((960, 540)), sky, horizon, whitepoint=185
    )
    draw = ImageDraw.Draw(image)
    sun = 150 + index * 93
    draw.ellipse((sun - 67, 129, sun + 67, 263), "#fff1c4")
    for layer, color in enumerate(("#855878", "#483e66", "#252e51", "#101f38")):
        y = 255 + layer * 62
        ridge = [(x, y + rng.randrange(-68, 60)) for x in range(-80, 1100, 100)]
        draw.polygon([*ridge, (1100, 540), (-80, 540)], color)
        if layer >= 2:
            for x in range(0, 960, 5):
                i, offset = divmod(x + 80, 100)
                base = ridge[i][1] + (ridge[i + 1][1] - ridge[i][1]) * offset / 100 + 3
                draw.polygon(
                    [(x - 6, base), (x, base - rng.randint(8, 40)), (x + 6, base)],
                    color,
                )
    return image


def flight(scene, phase, index):
    frame = scene.copy()
    draw = ImageDraw.Draw(frame)
    x = int(680 - index * 58 + 65 * math.sin(phase))
    y = int(140 + 24 * math.cos(phase))
    for side in (-1, 1):
        draw.line((x + side * 41, y + 62, x + side * 10, y + 117), "#402138", 3)
    draw.rectangle((x - 12, y + 114, x + 12, y + 132), "#522641")
    for width, color in [(84, "#bc2845"), (67, "#ffe298"), (40, "#ff5226")]:
        draw.ellipse((x - width, y - 86, x + width, y + 86), color)
    return frame.tobytes()


def render(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for index, (title, sky, horizon) in enumerate(FILMS):
        scene = landscape(index, sky, horizon)
        target = folder / f"{title}.mkv"
        command = [
            "ffmpeg",
            "-v",
            "error",
            "-f",
            "rawvideo",
            "-pix_fmt",
            "rgb24",
            "-s",
            "960x540",
            "-r",
            "15",
            "-i",
            "-",
            "-vf",
            "loop=9:size=120:start=0",
            "-c:v",
            "libx264",
            "-pix_fmt",
            "yuv420p",
            "-preset",
            "veryfast",
            "-g",
            "30",
            str(target),
        ]
        with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
            for frame in range(120):
                encoder.stdin.write(flight(scene, math.tau * frame / 120, index))
        if encoder.returncode:
            raise subprocess.CalledProcessError(encoder.returncode, command)
        if index == 1:
            target.with_suffix(".en.srt").write_text(
                "1\n00:00:00,100 --> 00:01:19,900\nWe cleared the ridge at dawn.\n"
            )


if __name__ == "__main__":
    render(Path(sys.argv[1]))
