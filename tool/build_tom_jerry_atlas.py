from pathlib import Path
import subprocess
import tempfile
import argparse
from PIL import Image

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(
    description="Build the approved transparent 24 fps Tom/Jerry atlas (requires FFmpeg and Pillow)."
)
parser.add_argument(
    "--output", type=Path, default=root / "assets/images/theme_gallery/tom-jerry"
)
args = parser.parse_args()
out = args.output
out.mkdir(parents=True, exist_ok=True)
temporary = tempfile.TemporaryDirectory(prefix="tom-jerry-atlas-")
work = Path(temporary.name)
frames = []
# Extract genuine 24 fps motion-compensated samples from the reviewed preview.
video = str(root / "artwork/tom-jerry/approved-motion.mp4")
for name, start in [("opening", 0), ("run", 1), ("mouth", 4), ("glance", 8)]:
    d = work / name
    d.mkdir(exist_ok=True)
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-ss",
            str(start),
            "-i",
            video,
            "-t",
            "1",
            "-vf",
            "fps=24",
            "-frames:v",
            "24",
            str(d / "%03d.png"),
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
    )
# Resting artwork already has a real alpha channel; preserve it, including the
# opaque black outlines. Background RGB in transparent pixels is discarded.
source = Image.open(root / "artwork/tom-jerry/pause-resume-sheet.png")
for i in range(12):
    cell = source.crop(
        ((i % 3) * 512, (i // 3) * 256, (i % 3 + 1) * 512, (i // 3 + 1) * 256)
    )
    alpha = cell.getchannel("A").point(lambda a: 255 if a >= 220 else 0)
    alpha.paste(
        0, (0, 0, cell.width, 8)
    )  # Remove adjacent-cell foot tips above this pose.
    cell.putalpha(alpha)
    cell.thumbnail((362, 181))
    canvas = Image.new("RGBA", (400, 300))
    canvas.alpha_composite(cell, (35, 252 - cell.height))
    canvas.save(work / f"rest-{i}.png")
# Transition frames are separate from their terminal hold. The runtime never
# loops the wiping sequence; it holds frame 5 while breathing gently instead.
for name, indices in [("pause", list(range(6))), ("resume", [6, 7, 8, 9, 10, 11])]:
    d = work / name
    d.mkdir(exist_ok=True)
    for n, i in enumerate(indices):
        im = Image.open(work / f"rest-{i}.png").convert("RGBA")
        bg = Image.new("RGBA", im.size, "black")
        bg.alpha_composite(im)
        bg.convert("RGB").save(d / f"key-{n:03d}.png")
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-framerate",
            "4",
            "-i",
            str(d / "key-%03d.png"),
            "-vf",
            "minterpolate=fps=24:mi_mode=mci:mc_mode=aobmc:me_mode=bidir:mb_size=8:scd=none",
            "-frames:v",
            "24",
            str(d / "%03d.png"),
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
    )
# Edge-connected black is background; enclosed eye/mouth/outline pixels remain.
from collections import deque

for name in ["opening", "run", "mouth", "glance", "pause", "resume"]:
    paths = sorted(p for p in (work / name).glob("*.png") if p.stem.isdigit())
    if len(paths) < 24:
        raise RuntimeError(f"{name}: expected 24 frames, got {len(paths)}")
    for p in paths[:24]:
        im = Image.open(p).convert("RGBA")
        pix = im.load()
        w, h = im.size
        q = deque()
        seen = set()
        for x in range(w):
            q.extend([(x, 0), (x, h - 1)])
        for y in range(h):
            q.extend([(0, y), (w - 1, y)])
        while q:
            x, y = q.popleft()
            if (x, y) in seen or not (0 <= x < w and 0 <= y < h):
                continue
            seen.add((x, y))
            r, g, b, a = pix[x, y]
            if max(r, g, b) > 24:
                continue
            pix[x, y] = (0, 0, 0, 0)
            q.extend([(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)])
        im = im.crop((10, 35, 400, 275)).resize((128, 80), Image.Resampling.LANCZOS)
        frames.append(im)
# A small static seated hold is also the reduced-motion/initial paused pose.
im = (
    Image.open(work / "rest-5.png")
    .crop((10, 35, 400, 275))
    .resize((128, 80), Image.Resampling.LANCZOS)
)
frames.append(im)
atlas = Image.new("RGBA", (128 * 8, 80 * ((len(frames) + 7) // 8)))
for i, im in enumerate(frames):
    # Transparent gutters prevent linear sampling from bleeding across cells.
    clean = Image.new("RGBA", (128, 80))
    clean.alpha_composite(im.resize((124, 76), Image.Resampling.LANCZOS), (2, 2))
    atlas.alpha_composite(clean, ((i % 8) * 128, (i // 8) * 80))
atlas.save(out / "chase-atlas.png", optimize=True)
frames[0].save(out / "preview.png", optimize=True)
print("Atlas frames", len(frames), "size", atlas.size)

temporary.cleanup()
