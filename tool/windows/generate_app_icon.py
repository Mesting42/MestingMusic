"""Compose the v1.1.86 adaptive launcher assets for Windows Explorer."""

from pathlib import Path
from xml.etree import ElementTree

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "android/app/src/main/res"
ANDROID = "{http://schemas.android.com/apk/res/android}"
SIZE = 512


def rgb(value):
    value = value[-6:]
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))


def mix(a, b, weight):
    return tuple(round(x + (y - x) * weight) for x, y in zip(a, b))


def fraction(x):
    return min(1, max(0, x))


def desktop_icon():
    # The public Android release names these foreground and background files
    # in mipmap-anydpi-v26/ic_launcher.xml. Reuse their coloration and artwork.
    glass = Image.open(
        RES / "drawable-xxxhdpi/mesting_launcher_glass_foreground.png"
    ).convert("RGBA")
    foreground = glass.crop(glass.getbbox())
    palette = ElementTree.parse(
        RES / "drawable/mesting_launcher_coral_glass.xml"
    ).getroot()
    linear, radial = list(palette.iter("gradient"))
    coral_start, coral_center, coral_end = (
        rgb(linear.get(ANDROID + name))
        for name in ("startColor", "centerColor", "endColor")
    )
    warm_glint = rgb(radial.get(ANDROID + "startColor"))
    gradient = Image.new("RGBA", (SIZE, SIZE))
    pixels = gradient.load()
    for y in range(SIZE):
        for x in range(SIZE):
            u, v = x / (SIZE - 1), y / (SIZE - 1)
            tone = (u * 0.37 + v * 0.63)
            fill = (
                mix(coral_start, coral_center, 2 * tone)
                if tone < 0.5
                else mix(coral_center, coral_end, 2 * tone - 1)
            )
            glint = fraction(1 - ((u - .16) ** 2 + (v - .09) ** 2) ** .5 / .49)
            pixels[x, y] = mix(fill, warm_glint, glint * .45) + (255,)

    # Control optical bounds and rim at desktop scale. Keep four pixels of
    # clear breathing room in the 48 px Explorer grid.
    tile = (26, 24, 485, 483)
    matte = Image.new("L", gradient.size)
    ImageDraw.Draw(matte).rounded_rectangle(tile, radius=119, fill=255)
    gradient.putalpha(matte)
    rim = Image.new("RGBA", gradient.size)
    ImageDraw.Draw(rim).rounded_rectangle(
        (28, 26, 483, 481), radius=117, outline=(255, 224, 210, 100), width=3
    )
    gradient.alpha_composite(rim)
    foreground = foreground.resize(
        (286, round(286 * foreground.height / foreground.width)),
        Image.Resampling.LANCZOS,
    )
    offset = ((SIZE - foreground.width) // 2, (SIZE - foreground.height) // 2 - 4)
    gradient.alpha_composite(foreground, offset)
    return gradient


if __name__ == "__main__":
    icon = desktop_icon()
    icon.resize((256, 256), Image.Resampling.LANCZOS).save(
        ROOT / "assets/branding/mesting-windows-icon.png", optimize=True
    )
    icon.save(
        ROOT / "windows/runner/resources/app_icon.ico",
        sizes=[(size, size) for size in (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)],
    )
