# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow", "resvg-py>=0.5,<0.6"]
# ///
"""Build the App Store story: original videos, covers and a prefilled catalog for each language.

    uv run scripts/make-story.py FOLDER [LANGUAGE ...]

Everything is drawn here (story_art.py) and named here (story.json), so no real show, poster or
catalog answer appears in a screenshot. testStoreStory puts the result into the app's caches.
"""

import hashlib
import io
import json
import os
import subprocess
import sys
import time
from pathlib import Path

import resvg_py
import story_art
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
# Dates in the app's JSON count seconds from 2001-01-01.
NOW = time.time() - 978307200
# The catalog keeps Chinese under TMDB's regions; see ShowCatalog.tmdbLanguage.
TMDB_LANGUAGES = {"zh-Hans": "zh-CN", "zh-Hant": "zh-TW"}

# key: (year, rating, cover, {episode code: (scene, minutes)})
SHOWS = {
    "sky journal": (2026, 8.6, "sky-journal", {
        "S01E01": ("first-light", 48), "S01E02": ("above-the-pines", 42),
        "S02E01": ("blue-hour", 45), "S02E02": ("crosswind", 51),
    }),
    "gull rock": (2025, 7.9, "harbor-lights", {
        "S01E01": ("harbor-lights", 52), "S01E02": ("harbor-lights", 49), "S01E03": ("harbor-lights", 55),
    }),
    "cabin north": (2024, 8.2, "north-station", {
        "S01E01": ("north-station", 44), "S01E02": ("north-station", 47),
    }),
}  # fmt: skip
# key as the catalog spells it, title and year: (rating, cover, minutes)
MOVIES = {
    "summer drift-2025": (7.8, "summer-drift", 104),
    "the last ascent-2024": (8.1, "last-ascent", 118),
    "wild coast-2026": (7.6, "wild-coast", 96),
}


def encode(image, minutes, target):
    """A still scene as a full-length MKV: ten encoded seconds, repeated without re-encoding."""
    loop = target.with_suffix(".loop.mkv")
    ffmpeg = ["ffmpeg", "-v", "error", "-y"]
    subprocess.run(
        [
            *ffmpeg, "-loop", "1", "-framerate", "2", "-i", str(image), "-t", "10",
            "-c:v", "libx264", "-crf", "16", "-pix_fmt", "yuv420p", str(loop),
        ],
        check=True,
    )  # fmt: skip
    subprocess.run(
        [*ffmpeg, "-stream_loop", "-1", "-i", str(loop), "-c", "copy", "-t", str(minutes * 60), str(target)],
        check=True,
    )
    loop.unlink()


def details(entry, year, rating, scene):
    return {
        "title": entry["title"], "overview": entry["overview"], "year": year, "rating": rating,
        "backdropURL": f"story:{scene}",
    }  # fmt: skip


def catalog(text, language):
    shows = {}
    for key, (year, rating, cover, episodes) in SHOWS.items():
        entry = text[key]
        shows[key] = {
            "showID": 1, "info": details(entry, year, rating, cover), "seasonNames": {},
            "episodes": {
                code: {
                    "title": entry["episodes"][code][0], "overview": entry["episodes"][code][1],
                    "stillURL": f"story:{scene}", "runtime": minutes,
                }
                for code, (scene, minutes) in episodes.items()
            },
            "fetchedSeasons": sorted({int(code[1:3]) for code in episodes}),
            "language": language, "source": "tmdb", "fetchedAt": NOW,
        }  # fmt: skip
    movies = {
        key: {
            "movie": details(text[key], int(key[-4:]), rating, scene),
            "language": language, "fetchedAt": NOW,
        }
        for key, (rating, scene, _) in MOVIES.items()
    }  # fmt: skip
    return {"version": 2, "shows": shows, "movies": movies}


def label(strings, key, language):
    """The app's own translation of an interface text."""
    translations = strings[key]["localizations"]
    translation = translations.get(language) or translations.get(language.split("-")[0]) or {}
    return translation.get("stringUnit", {}).get("value", key)


def stamp(seconds, milliseconds):
    return f"{seconds // 3600:02}:{seconds // 60 % 60:02}:{seconds % 60:02},{milliseconds:03}"


def progress(files, *started):
    """Entries keyed by file size, as WatchProgress keeps them; the first one is the latest."""
    entries = {}
    for age, (name, fraction) in enumerate(started):
        file, minutes = files[name]
        seconds = minutes * 60
        entries[str(file.stat().st_size)] = {
            "position": seconds * fraction, "duration": seconds,
            "watched": fraction == 0, "updated": NOW - 3600 * (age + 1),
        }  # fmt: skip
    return entries


def render(folder, languages):
    masters = folder / "masters"
    masters.mkdir(parents=True, exist_ok=True)
    scenes = {}
    for name in story_art.SCENES:
        png = bytes(resvg_py.svg_to_bytes(svg_string=story_art.svg(name)))
        image = Image.open(io.BytesIO(png)).convert("RGB")
        scenes[name] = masters / f"{name}.png"
        image.save(scenes[name])
        digest = hashlib.sha256(f"story:{name}".encode()).hexdigest()[:32]
        image.resize((1280, 720), Image.Resampling.LANCZOS).save(
            masters / f"still-{digest}.jpg", quality=92
        )

    files = {}
    for key, (_, _, _, episodes) in SHOWS.items():
        for code, (scene, minutes) in episodes.items():
            # The title comes from the catalog, in the reader's language.
            name = f"{key.title().replace(' ', '.')}.{code}.mkv"
            files[name] = (masters / name, minutes)
            encode(scenes[scene], minutes, masters / name)
    for key, (_, scene, minutes) in MOVIES.items():
        name = f"{key[:-5].title()} ({key[-4:]}).mkv"
        files[name] = (masters / name, minutes)
        encode(scenes[scene], minutes, masters / name)

    story = json.loads((ROOT / "scripts/story.json").read_text())
    strings = json.loads((ROOT / "Folderframe/Localizable.xcstrings").read_text())["strings"]
    for language in languages or story:
        text, target = story[language], folder / language
        seed = target / "seed"
        (seed / "Thumbnails").mkdir(parents=True, exist_ok=True)
        for still in masters.glob("still-*.jpg"):
            (seed / "Thumbnails" / still.name).write_bytes(still.read_bytes())
        for name, (source, _) in files.items():
            library = target / text["folders"]["movies" if "(" in name else "shows"]
            library.mkdir(exist_ok=True)
            (library / name).unlink(missing_ok=True)
            os.link(source, library / name)
        cues = "".join(
            f"{number}\n{stamp(start, 0)} --> {stamp(start + 4, 990)}\n{text['subtitle']}\n\n"
            for number, start in enumerate(range(0, 42 * 60, 5), 1)
        )
        code = language.split("-")[0]
        srt = target / text["folders"]["shows"] / f"Sky.Journal.S01E02.{code}.srt"
        # Chinese has none: VLC cannot draw it, see docs/product.md.
        if text["subtitle"]:
            srt.write_text(cues)

        first, second = "Sky.Journal.S01E01.mkv", "Sky.Journal.S01E02.mkv"
        library = progress(files, (second, 0.46), (first, 0))
        resume = progress(
            files, (second, 0.46), ("Summer Drift (2025).mkv", 0.63),
            ("Gull.Rock.S01E02.mkv", 0.28), (first, 0), ("Gull.Rock.S01E01.mkv", 0),
        )  # fmt: skip
        for name, value in {
            "show-catalog": catalog(text, TMDB_LANGUAGES.get(language, language)),
            "progress": library,
            "progress-resume": resume,
            "labels": {
                "show": text["sky journal"]["title"],
                "episode": text["sky journal"]["episodes"]["S01E02"][0],
                "movie": text["summer drift-2025"]["title"],
                "details": label(strings, "Details", language),
            },
            "folders": [str(target / name) for name in text["folders"].values()],
        }.items():
            (seed / f"{name}.json").write_text(json.dumps(value, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    render(Path(sys.argv[1]).resolve(), sys.argv[2:])
