# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow", "playwright"]
# ///
"""Set captured screens into the App Store frames.

    uv run scripts/store-frames.py SCREENS_FOLDER OUTPUT_FOLDER [LANGUAGE ...]

SCREENS_FOLDER comes from scripts/capture-store.sh. Captions live in store-frames.json. Each frame
is a 1320x2868 PNG without alpha, as App Store Connect requires.
"""

import io
import json
import sys
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

SCRIPTS = Path(__file__).resolve().parent


def upright(path):
    """Turn a capture taken in landscape, which the Simulator stores unrotated, back up."""
    image = Image.open(path).convert("RGB")
    if image.height > image.width:
        image = image.rotate(90, expand=True)
    target = path.with_name(f"{path.stem}-upright.png")
    image.save(target)
    return target


def main(screens, output, languages):
    captions = json.loads((SCRIPTS / "store-frames.json").read_text())
    icon = SCRIPTS / "store-icon.svg"
    failed = False
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel="chrome")
        page = browser.new_page(viewport={"width": 660, "height": 1434}, device_scale_factor=2)
        page.goto((SCRIPTS / "store-frames.html").as_uri())
        for language in languages or captions:
            target = output / language
            target.mkdir(parents=True, exist_ok=True)
            for number, frame in enumerate(captions[language], 1):
                images = [screens / language / f"{name}.png" for name in frame["screens"]]
                if len(images) == 2:
                    images = [upright(image) for image in images]
                problems = page.evaluate(
                    "frame => draw(frame)",
                    {
                        **frame,
                        "language": language,
                        "icon": icon.as_uri(),
                        "image": images[0].as_uri(),
                        "second": images[1].as_uri() if len(images) == 2 else None,
                    },
                )
                if problems:
                    failed = True
                    print(f"{language} {number}: {', '.join(problems)}", file=sys.stderr)
                shot = Image.open(io.BytesIO(page.screenshot())).convert("RGB")
                assert shot.size == (1320, 2868), shot.size
                shot.save(target / f"{number:02}-{frame['name']}.png")
        browser.close()
    return failed


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3:]))
