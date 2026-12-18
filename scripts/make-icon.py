"""Draws the app icon and writes Resources/AppIcon.icns (plus a PNG preview).

    python scripts/make-icon.py        (needs Pillow; harness/.venv has it)

The .icns is committed, so building the app needs neither Python nor Pillow.
Design: a white microphone on a blue squircle, following the macOS icon grid
(824 px body on a 1024 px canvas, soft drop shadow).
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Resources"
S = 4                      # supersampling factor for smooth edges
N = 1024 * S


def px(v: float) -> int:
    return round(v * S)


def squircle_mask() -> Image.Image:
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle((px(100), px(100), px(924), px(924)), radius=px(185), fill=255)
    return mask


def gradient(top: tuple, bottom: tuple) -> Image.Image:
    col = Image.new("RGB", (1, N))
    for y in range(N):
        t = y / (N - 1)
        col.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return col.resize((N, N))


def draw() -> Image.Image:
    canvas = Image.new("RGBA", (N, N), (0, 0, 0, 0))

    # Drop shadow below the body.
    shadow = Image.new("L", (N, N), 0)
    ImageDraw.Draw(shadow).rounded_rectangle((px(100), px(112), px(924), px(936)), radius=px(185), fill=90)
    shadow = shadow.filter(ImageFilter.GaussianBlur(px(14)))
    canvas.paste(Image.new("RGBA", (N, N), (0, 0, 0, 255)), (0, 0), shadow)

    body = gradient((86, 132, 255), (40, 62, 200)).convert("RGBA")
    canvas.paste(body, (0, 0), squircle_mask())

    d = ImageDraw.Draw(canvas)
    white = (255, 255, 255, 255)
    stroke = px(40)
    # Capsule.
    d.rounded_rectangle((px(412), px(236), px(612), px(586)), radius=px(100), fill=white)
    # Holder: lower half of an ellipse around the capsule.
    d.arc((px(332), px(330), px(692), px(686)), start=0, end=180, fill=white, width=stroke)
    for x in (352, 672):   # round caps on the holder's ends
        d.ellipse((px(x - 20), px(488), px(x + 20), px(528)), fill=white)
    # Stem and base.
    d.rectangle((px(492), px(680), px(532), px(770)), fill=white)
    d.rounded_rectangle((px(402), px(758), px(622), px(798)), radius=px(20), fill=white)
    return canvas.resize((1024, 1024), Image.LANCZOS)


def main() -> None:
    OUT.mkdir(exist_ok=True)
    icon = draw()
    icon.save(OUT / "AppIcon.png")
    icon.save(OUT / "AppIcon.icns", sizes=[(16, 16), (32, 32), (64, 64), (128, 128),
                                          (256, 256), (512, 512), (1024, 1024)])
    print("wrote", OUT / "AppIcon.icns")


if __name__ == "__main__":
    main()
