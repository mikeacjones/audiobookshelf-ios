#!/usr/bin/env python3
"""Builds the library the App Store screenshots are taken from.

Reads scripts/screenshots/catalog.json and writes, under .screenshot-library/
(not committed), one folder per book in the layout an Audiobookshelf server
scans: Author/Title or Author/Series/"N - Title", each with audio, a
cover.jpg and a metadata.json.

  originals/   the artwork, downloaded from the addresses in the catalogue
               (Wikimedia Commons' standard 1280 px renditions, which is
               what it asks scripts to fetch) and checked against the
               SHA-256 recorded there
  covers/      the covers make_covers.swift draws from it
  audio/       the two audio parts every book is cut from
  library/     the books

Audio: no audiobook is downloaded. Every book opens with the same short
public-domain LibriVox clip (the demo library's, already in the repository)
and is silent from there to its end, at 8 kHz mono in AAC, so a ten-hour
book is about 2.5 MB. Lengths and chapters are the catalogue's, so the app
shows realistic durations, time left and chapter names. ffmpeg is the one in
the Audiobookshelf Docker image, unless one is installed here.

The catalogue, a book at a time: "duration" is hours:minutes; "chapters"
is a count ("Chapter 1" and so on) or a list of titles; "files": "chapters"
makes one audio file a chapter instead of one file for the book; "series"
puts the book in Author/Series/"N - Title". "cover" names the artwork: the
file to fetch ("source"), its page and licence for SOURCES.md, its SHA-256,
where to crop ("crop": the point to centre on, as fractions from the top
left, and an optional "zoom"), and "tone" ("colour" or "ink", see
make_covers.swift). "designs" holds the panel colours, by series or
author. "state" is for server_state.py.

Usage: python3 -I scripts/screenshots/build_library.py [--force] [--covers-only]
Only what is missing is made; --force draws every cover and writes every
book again. Needs: python3, swift, curl, and ffmpeg or Docker.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
OUT = os.environ.get("SCREENSHOT_LIBRARY_DIR", os.path.join(REPO, ".screenshot-library"))
IMAGE = os.environ.get("SCREENSHOT_SERVER_IMAGE", "ghcr.io/advplyr/audiobookshelf:2.38.0")
FONTS = os.path.join(REPO, "SpokenShelf", "Resources", "Fonts")
DEMO_AUDIO = os.path.join(REPO, "SpokenShelf", "Demo", "Fixtures", "Audio")
# The opening of the LibriVox recording of Pride and Prejudice, as
# scripts/demo/make_audio.sh takes it; used only when the demo's clip is
# not in the checkout.
CLIP_URL = "https://archive.org/download/pride_and_prejudice_librivox/prideandprejudice_01-03_austen_64kb.mp3"
CLIP_RANGE = "1000-1799999"
# A plain client name: no project or personal details go to the image hosts.
USER_AGENT = "cover-fetch/1.0"
SILENCE_SECONDS = 20 * 3600


def fail(message):
    sys.exit("build_library: " + message)


def run(command, **kwargs):
    result = subprocess.run(command, **kwargs)
    if result.returncode != 0:
        fail("failed: " + " ".join(command))
    return result


def seconds(text):
    """"11:35" (hours and minutes) as seconds."""
    hours, minutes = text.split(":")
    return int(hours) * 3600 + int(minutes) * 60


def chapter_titles(book):
    chapters = book["chapters"]
    if isinstance(chapters, int):
        return ["Chapter %d" % (n + 1) for n in range(chapters)]
    return chapters


def chapter_times(book, clip_length):
    """Chapter boundaries in seconds: uneven the way real chapters are,
    the same on every run, and the first long enough to hold the clip."""
    titles = chapter_titles(book)
    total = seconds(book["duration"])
    seed = int(hashlib.sha256(book["id"].encode()).hexdigest(), 16)
    weights = []
    for n in range(len(titles)):
        seed = (seed * 6364136223846793005 + 1442695040888963407) % (1 << 64)
        weights.append(0.7 + 0.6 * ((seed >> 33) % 1000) / 1000)
    scale = total / sum(weights)
    lengths = [max(round(w * scale), 60) for w in weights]
    lengths[0] = max(lengths[0], int(clip_length) + 30)
    lengths[-1] += total - sum(lengths)
    if lengths[-1] < 60:
        fail("%s: chapters do not fit in %s" % (book["id"], book["duration"]))
    times, at = [], 0
    for title, length in zip(titles, lengths):
        times.append({"title": title, "start": at, "end": at + length})
        at += length
    return times


def folder(book):
    series = book.get("series")
    if series:
        return os.path.join(book["author"], series["name"], "%s - %s" % (series["sequence"], book["title"]))
    return os.path.join(book["author"], book["title"])


def ffmpeg_command():
    """How to run ffmpeg with OUT as its working directory: the local one,
    or the one in the server's image with OUT mounted at /work."""
    if shutil.which("ffmpeg") and shutil.which("ffprobe"):
        return None
    if not shutil.which("docker"):
        fail("needs ffmpeg, or Docker for the ffmpeg in " + IMAGE)
    return ["docker", "run", "--rm", "--entrypoint", "sh", "-v", OUT + ":/work", "-w", "/work", IMAGE]


def shell(script_name):
    """Runs a shell script that lives in OUT, with OUT as the directory."""
    docker = ffmpeg_command()
    if docker:
        run(docker + [script_name])
    else:
        run(["sh", script_name], cwd=OUT)


def quote(text):
    return "'" + text.replace("'", "'\\''") + "'"


def fetch_originals(books):
    directory = os.path.join(OUT, "originals")
    os.makedirs(directory, exist_ok=True)
    for book in books:
        cover = book["cover"]
        path = os.path.join(directory, cover["file"])
        if not os.path.exists(path):
            print("  fetching", cover["file"])
            part = path + ".part"
            # The host limits how fast a script may fetch: a pause between
            # files, and a longer one after a refusal.
            for attempt in range(5):
                result = subprocess.run(["curl", "-fsSL", "-A", USER_AGENT, "-o", part, cover["source"]])
                if result.returncode == 0:
                    break
                time.sleep(20 * (attempt + 1))
            else:
                fail("could not download " + cover["source"])
            os.replace(part, path)
            time.sleep(3)
        with open(path, "rb") as handle:
            digest = hashlib.sha256(handle.read()).hexdigest()
        if digest != cover["sha256"]:
            fail("%s is not the file the catalogue records (SHA-256 %s, expected %s). "
                 "If the source drew its rendition again or replaced the file, look at the new one and its "
                 "licence, then record its SHA-256 in the catalogue."
                 % (path, digest, cover["sha256"]))
        kind = subprocess.run(["file", "-b", "--mime-type", path], capture_output=True, text=True).stdout.strip()
        if not kind.startswith("image/"):
            fail("%s is %s, not an image" % (path, kind))


def make_covers(force):
    covers = os.path.join(OUT, "covers")
    if force and os.path.isdir(covers):
        shutil.rmtree(covers)
    run(["swift", os.path.join(HERE, "make_covers.swift"), os.path.join(HERE, "catalog.json"),
         os.path.join(OUT, "originals"), FONTS, covers])


def audio_parts():
    """The clip and a long silence, both AAC at 8 kHz mono so that books
    are joined from them without encoding anything again."""
    directory = os.path.join(OUT, "audio")
    os.makedirs(directory, exist_ok=True)
    clip, silence = os.path.join(directory, "clip.m4a"), os.path.join(directory, "silence.m4a")
    if not (os.path.exists(clip) and os.path.exists(silence)):
        source = os.path.join(directory, "clip-source")
        local = sorted(name for name in os.listdir(DEMO_AUDIO) if name.endswith(".m4a")) if os.path.isdir(DEMO_AUDIO) else []
        if local:
            shutil.copyfile(os.path.join(DEMO_AUDIO, local[0]), source)
        else:
            run(["curl", "-fsSL", "-A", USER_AGENT, "-r", CLIP_RANGE, "-o", source, CLIP_URL])
        with open(os.path.join(OUT, "parts.sh"), "w") as script:
            script.write("set -e\n")
            script.write("ffmpeg -hide_banner -loglevel error -y -i audio/clip-source -vn -ar 8000 -ac 1 -c:a aac -b:a 12k audio/clip.part.m4a\n")
            script.write("ffmpeg -hide_banner -loglevel error -y -f lavfi -i anullsrc=r=8000:cl=mono -t %d -c:a aac -b:a 4k audio/silence.part.m4a\n"
                         % SILENCE_SECONDS)
            script.write("mv audio/clip.part.m4a audio/clip.m4a\nmv audio/silence.part.m4a audio/silence.m4a\n")
            script.write("ffprobe -v error -show_entries format=duration -of csv=p=0 audio/clip.m4a > audio/clip.duration\n")
        shell("parts.sh")
    with open(os.path.join(directory, "clip.duration")) as handle:
        return float(handle.read().strip())


def metadata_tags(catalog, book, title, track=None):
    lines = [";FFMETADATA1", "title=" + title, "album=" + book["title"], "artist=" + book["author"], "album_artist=" + book["author"],
             "composer=" + catalog["narrator"], "date=" + book["year"], "genre=" + "/".join(book["genres"])]
    if book.get("series"):
        lines += ["series=" + book["series"]["name"], "series-part=" + book["series"]["sequence"]]
    if track:
        lines.append("track=%d" % track)
    return [line.replace("\n", " ") for line in lines]


def write_book(catalog, book, clip_length, script):
    """Writes the book's folder except its audio, and adds the commands
    that make the audio to `script`."""
    relative = folder(book)
    directory = os.path.join(OUT, "library", relative)
    os.makedirs(directory, exist_ok=True)
    shutil.copyfile(os.path.join(OUT, "covers", book["id"] + ".jpg"), os.path.join(directory, "cover.jpg"))
    chapters = chapter_times(book, clip_length)
    metadata = {
        "tags": [], "chapters": [{"id": n, "start": c["start"], "end": c["end"], "title": c["title"]} for n, c in enumerate(chapters)],
        "title": book["title"], "subtitle": book.get("subtitle"), "authors": [book["author"]], "narrators": [catalog["narrator"]],
        "series": ["%s #%s" % (book["series"]["name"], book["series"]["sequence"])] if book.get("series") else [],
        "genres": book["genres"], "publishedYear": book["year"], "publishedDate": None, "publisher": catalog["publisher"],
        "description": book["description"], "isbn": None, "asin": None, "language": "English", "explicit": False, "abridged": False,
    }
    with open(os.path.join(directory, "metadata.json"), "w") as handle:
        json.dump(metadata, handle, indent=2, ensure_ascii=False)

    work = os.path.join(OUT, "work", book["id"])
    os.makedirs(work, exist_ok=True)
    # One file a chapter for the books marked "files": "chapters", else one
    # file with chapter marks.
    if book.get("files") == "chapters":
        pieces = [(c["title"], c["start"], c["end"], [c]) for c in chapters]
    else:
        pieces = [(book["title"], 0, chapters[-1]["end"], chapters)]
    for index, (title, start, end, marks) in enumerate(pieces):
        many = len(pieces) > 1
        name = "%02d - %s.m4b" % (index + 1, title) if many else book["title"] + ".m4b"
        name = name.replace("/", "-").replace(":", " -")
        target = os.path.join(directory, name)
        if os.path.exists(target):
            continue
        tags = metadata_tags(catalog, book, title, track=index + 1 if many else None)
        for mark in marks:
            tags += ["[CHAPTER]", "TIMEBASE=1/1000", "START=%d" % ((mark["start"] - start) * 1000), "END=%d" % ((mark["end"] - start) * 1000),
                     "title=" + mark["title"]]
        with open(os.path.join(work, "%02d.meta" % index), "w") as handle:
            handle.write("\n".join(tags) + "\n")
        length = end - start
        parts = ["ffconcat version 1.0"]
        if index == 0:
            parts += ["file '../../audio/clip.m4a'"]
            length -= clip_length
        parts += ["file '../../audio/silence.m4a'", "outpoint %.3f" % length]
        with open(os.path.join(work, "%02d.list" % index), "w") as handle:
            handle.write("\n".join(parts) + "\n")
        inside = os.path.join("library", relative, name)
        script.write("ffmpeg -hide_banner -loglevel error -y -f concat -safe 0 -i work/%s/%02d.list -i work/%s/%02d.meta "
                     "-map 0:a -map_metadata 1 -map_chapters 1 -c copy -movflags +faststart+use_metadata_tags -f mp4 %s\n"
                     % (book["id"], index, book["id"], index, quote(inside + ".part")))
        script.write("mv %s %s\n" % (quote(inside + ".part"), quote(inside)))


def main():
    force = "--force" in sys.argv
    started = time.time()
    with open(os.path.join(HERE, "catalog.json")) as handle:
        catalog = json.load(handle)
    books = catalog["books"]
    os.makedirs(OUT, exist_ok=True)
    print("Artwork")
    fetch_originals(books)
    make_covers(force)
    if "--covers-only" in sys.argv:
        return
    if force and os.path.isdir(os.path.join(OUT, "library")):
        shutil.rmtree(os.path.join(OUT, "library"))
    print("Audio parts")
    clip_length = audio_parts()
    print("Books")
    with open(os.path.join(OUT, "books.sh"), "w") as script:
        script.write("set -e\n")
        for book in books:
            write_book(catalog, book, clip_length, script)
    shell("books.sh")
    shutil.rmtree(os.path.join(OUT, "work"), ignore_errors=True)
    size = sum(os.path.getsize(os.path.join(root, name)) for root, _, names in os.walk(os.path.join(OUT, "library")) for name in names)
    print("%d books, %.0f MB, in %s (%.0f s)" % (len(books), size / 1e6, os.path.join(OUT, "library"), time.time() - started))


if __name__ == "__main__":
    main()
