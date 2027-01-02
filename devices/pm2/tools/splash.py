#!/usr/bin/env python3
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

UNIT = 640 / 720
LEFT = 40
HEADER = (32, "Bold", 80)
BIG = (56, "Bold", 100)
NOTE = (30, "SemiBold", 152)
HEIGHT = 180
RAIL = (40, "#2e0b0f")

PAGES = {
    "wordmark": [("Micro OS", HEADER)],
    "starting": [("Starting up", HEADER)],
    "updating": [("Updating", HEADER)],
    "micro-dap": [("Micro DAP", HEADER)],
    "micro-emu": [("Micro EMU", HEADER)],
    "steam-os": [("Steam OS", HEADER)],
    "abl-prompt": [("Update bootloader?", BIG), ("Hold A for 1 s", NOTE)],
    "abl-updating": [("Updating bootloader", BIG)],
    "abl-failed": [("Update failed", BIG)],
    "abl-unrestored": [("Restore failed", BIG)],
}


def px(v):
    return round(v * UNIT)


def main():
    fonts, out = Path(sys.argv[1]), Path(sys.argv[2])
    for name, lines in PAGES.items():
        faces = [(text, ImageFont.truetype(fonts / f"Gabarito-{face}.ttf", px(size)), px(y)) for text, (size, face, y) in lines]
        width = max(px(LEFT) + int(face.getlength(text)) + 2 for text, face, _ in faces)
        image = Image.new("L", (width, px(HEIGHT)), 0)
        draw = ImageDraw.Draw(image)
        for text, face, y in faces:
            draw.text((px(LEFT), y), text, font=face, fill=255, anchor="ls")
        image.convert("RGB").save(out / f"{name}.png", optimize=True)
    Image.new("RGB", (px(RAIL[0]), 8), RAIL[1]).save(out / "rail.png", optimize=True)


main()
