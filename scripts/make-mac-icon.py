# Puts assets/donut.png on a white macOS icon tile and writes assets/AppIcon.iconset + AppIcon.icns.
# Run: python3 scripts/make-mac-icon.py
import subprocess
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

root = Path(__file__).resolve().parent.parent
S = 4096                      # draw at 4x, scale down at the end
tile, off = 3296, 400         # Apple's grid: 824 pt tile at 100 pt on a 1024 canvas

def squircle(size, n=5.0, steps=2000):
    import math
    r = size / 2
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = r + r * math.copysign(abs(c) ** (2 / n), c)
        y = r + r * math.copysign(abs(s) ** (2 / n), s)
        pts.append((x, y))
    return pts

mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).polygon([(x + off, y + off) for x, y in squircle(tile)], fill=255)

canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow.putalpha(mask.point(lambda a: a * 0.30))
shadow = shadow.transform((S, S), Image.AFFINE, (1, 0, 0, 0, 1, -40)).filter(ImageFilter.GaussianBlur(40))
canvas.alpha_composite(shadow)
white = Image.new("RGBA", (S, S), (255, 255, 255, 255))
white.putalpha(mask)
canvas.alpha_composite(white)

donut = Image.open(root / "assets/donut.png").convert("RGBA")
d = int(tile * 0.80)
donut = donut.resize((d, d), Image.LANCZOS)
canvas.alpha_composite(donut, ((S - d) // 2, (S - d) // 2))

master = canvas.resize((1024, 1024), Image.LANCZOS)
iconset = root / "assets/AppIcon.iconset"
for pt in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
        master.resize((pt * scale, pt * scale), Image.LANCZOS).save(iconset / name)
subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(root / "assets/AppIcon.icns")], check=True)
master.resize((512, 512), Image.LANCZOS).save(root / "docs/icon.png")
print("icon written")
