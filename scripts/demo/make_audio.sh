#!/bin/zsh
# Rebuilds the demo library's audio clips from two public-domain LibriVox
# recordings on archive.org (see SpokenShelf/Demo/SOURCES.md).
#
# Each clip is cut by fetching a byte range of the 64 kbps MP3 (MP3 frames
# resynchronise, so a range is a clean cut to the nearest frame), then
# re-encoded with afconvert to mono AAC at 48 kbps in an .m4a container.
# Ranges start at byte 1000 to skip the ID3 tag and the Xing header frame:
# the header gives the full recording's length, and afconvert would then
# reserve a sample table for an hour of audio (hundreds of KB of padding).
#
# Usage: scripts/demo/make_audio.sh   (run from the repository root)
set -euo pipefail

out="SpokenShelf/Demo/Fixtures/Audio"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

pp="https://archive.org/download/pride_and_prejudice_librivox/prideandprejudice_01-03_austen_64kb.mp3"
holmes="https://archive.org/download/adventures_holmes/adventureholmes_01_doyle_64kb.mp3"

# About 225 s of Pride and Prejudice, chapters 1-3.
curl -sfL -r 1000-1799999 -o "$work/pride.mp3" "$pp"
# About 262 s of A Scandal in Bohemia, split into two parts of ~131 s.
curl -sfL -r 1000-1049999 -o "$work/holmes1.mp3" "$holmes"
curl -sfL -r 1050000-2099999 -o "$work/holmes2.mp3" "$holmes"

mkdir -p "$out"
afconvert -f m4af -d aac -c 1 -b 48000 -s 0 "$work/pride.mp3" "$out/demo-audio-pride-and-prejudice.m4a"
afconvert -f m4af -d aac -c 1 -b 48000 -s 0 "$work/holmes1.mp3" "$out/demo-audio-scandal-in-bohemia-1.m4a"
afconvert -f m4af -d aac -c 1 -b 48000 -s 0 "$work/holmes2.mp3" "$out/demo-audio-scandal-in-bohemia-2.m4a"

# The durations are copied into demo-catalog.json ("audio" section).
for f in "$out"/*.m4a; do
  print -r -- "$f: $(afinfo "$f" | awk '/estimated duration/ {print $3}') s"
done
