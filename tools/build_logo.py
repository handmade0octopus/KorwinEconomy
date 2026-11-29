"""Makes the add-on's in-game picture from the artwork.

    py -3.13 tools\\build_logo.py

art\\logo.jpg, the whole picture, becomes Media\\Logo.tga: 128 by 128, 32 bits a pixel. That is
what the add-on list shows beside the add-on's name (## IconTexture in the .toc, 20 pixels there)
and the report panel shows at its top (64 pixels), so it is near the sizes it is drawn at and
sharp on a large UI scale too. The client reads TGA and BLP; a TGA needs no converter.
"""

import os
import struct

from PIL import Image, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SOURCE = os.path.join(ROOT, "art", "logo.jpg")
TARGET = os.path.join(ROOT, "Media", "Logo.tga")
SIZE = 128


def write_tga(image, path):
    """Writes image as an uncompressed 32-bit TGA, bottom row first, the form every client reads."""
    width, height = image.size
    rgba = image.convert("RGBA").tobytes()  # rows top to bottom; red, green, blue, alpha
    body = bytearray()
    for row in range(height - 1, -1, -1):
        start = row * width * 4
        pixels = rgba[start:start + width * 4]
        bgra = bytearray(pixels)
        bgra[0::4], bgra[2::4] = pixels[2::4], pixels[0::4]  # blue and red swap places
        body += bgra
    header = struct.pack(
        "<BBBHHBHHHHBB",
        0,        # no name field
        0,        # no colour map
        2,        # uncompressed true colour
        0, 0, 0,  # the colour map, unused
        0, 0,     # origin, unused
        width, height,
        32,       # bits a pixel
        8,        # 8 of them alpha; rows from the bottom, columns from the left
    )
    with open(path, "wb") as handle:
        handle.write(header)
        handle.write(body)


def main():
    picture = Image.open(SOURCE).convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)
    os.makedirs(os.path.dirname(TARGET), exist_ok=True)
    write_tga(picture, TARGET)

    # read back by a reader of its own: the file must show the picture, the right way up
    back = Image.open(TARGET).convert("RGBA")
    if back.size != (SIZE, SIZE) or ImageChops.difference(back, picture.convert("RGBA")).getbbox():
        raise SystemExit("Media\\Logo.tga does not read back as the picture")
    print(f"Media\\Logo.tga: {SIZE}x{SIZE}, 32-bit TGA, {os.path.getsize(TARGET)} bytes")


if __name__ == "__main__":
    main()
