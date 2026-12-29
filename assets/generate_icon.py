#!/usr/bin/env python3
"""Generate the island + AI spark icon for 灵动岛AI.

Outputs (relative to the repository root):
  assets/island.png                                    512x512  (repo + Sileo icon)
  DynamicIslandAIPreferences/Resources/icon.png         29x29
  DynamicIslandAIPreferences/Resources/icon@2x.png      58x58
  DynamicIslandAIPreferences/Resources/icon@3x.png      87x87
  DynamicIslandAIPreferences/Resources/island.png      512x512  (panel header)

Requires Pillow:  pip install pillow
"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter

S = 1024  # supersampled canvas, downscaled for every output
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def diagonal_gradient(size, stops):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
                if p0 <= t <= p1:
                    px[x, y] = lerp(c0, c1, (t - p0) / max(p1 - p0, 1e-6))
                    break
            else:
                px[x, y] = stops[-1][1]
    return img


def sparkle(d, cx, cy, r, fill):
    d.polygon([(cx, cy - r), (cx + r * 0.28, cy - r * 0.28),
               (cx + r, cy), (cx + r * 0.28, cy + r * 0.28),
               (cx, cy + r), (cx - r * 0.28, cy + r * 0.28),
               (cx - r, cy), (cx - r * 0.28, cy - r * 0.28)], fill=fill)


def draw_icon():
    # Deep-space backdrop: navy -> indigo -> violet.
    img = diagonal_gradient(S, [
        (0.0, (18, 24, 64)),
        (0.5, (52, 48, 140)),
        (1.0, (110, 60, 190)),
    ]).convert("RGBA")

    overlay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)

    # Faint stars.
    for sx, sy, sr, a in [(150, 180, 7, 160), (860, 140, 6, 140),
                          (905, 760, 8, 120), (120, 830, 6, 130),
                          (760, 880, 5, 110), (250, 905, 5, 100)]:
        d.ellipse([sx - sr, sy - sr, sx + sr, sy + sr], fill=(255, 255, 255, a))

    # Phone outline, hinting at the device the island lives on.
    d.rounded_rectangle([252, 108, 772, 916], 92,
                        outline=(255, 255, 255, 90), width=10)

    # The Dynamic Island pill, expanded, near the top of the phone.
    pill = [322, 196, 702, 352]
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [pill[0], pill[1] + 22, pill[2], pill[3] + 22], 78, fill=(0, 0, 0, 140))
    overlay.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(22)))
    d = ImageDraw.Draw(overlay)
    d.rounded_rectangle(pill, 78, fill=(8, 8, 14, 255),
                        outline=(255, 255, 255, 70), width=4)

    # Listening dot + colourful waveform bars inside the pill.
    d.ellipse([362, 258, 390, 286], fill=(90, 190, 255, 255))
    bar_colors = [(90, 190, 255), (140, 140, 255), (215, 115, 255),
                  (255, 140, 190), (255, 190, 115)]
    heights = [44, 76, 104, 68, 40]
    for i, (color, h) in enumerate(zip(bar_colors, heights)):
        x = 424 + i * 34
        d.rounded_rectangle([x, 272 - h // 2, x + 18, 272 + h // 2], 9,
                            fill=color + (255,))

    # AI sparkles escaping the island.
    sparkle(d, 688, 470, 58, (255, 220, 130, 255))
    sparkle(d, 596, 560, 34, (255, 255, 255, 235))
    sparkle(d, 420, 520, 26, (170, 220, 255, 220))

    # Answer text lines below, like the reply shown in the island.
    for i, w in enumerate((300, 356, 232)):
        y = 648 + i * 58
        d.rounded_rectangle([512 - w // 2, y, 512 + w // 2, y + 26], 13,
                            fill=(255, 255, 255, 205 - i * 45))

    img.alpha_composite(overlay)
    return img.convert("RGB").convert("RGBA")  # fully opaque square icon


def main():
    icon = draw_icon()
    outputs = {
        os.path.join(ROOT, "assets", "island.png"): 512,
        os.path.join(ROOT, "DynamicIslandAIPreferences", "Resources", "icon.png"): 29,
        os.path.join(ROOT, "DynamicIslandAIPreferences", "Resources", "icon@2x.png"): 58,
        os.path.join(ROOT, "DynamicIslandAIPreferences", "Resources", "icon@3x.png"): 87,
        os.path.join(ROOT, "DynamicIslandAIPreferences", "Resources", "island.png"): 512,
    }
    for path, size in outputs.items():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        icon.resize((size, size), Image.LANCZOS).save(path, "PNG", optimize=True)
        print("wrote", os.path.relpath(path, ROOT), f"{size}x{size}")


if __name__ == "__main__":
    main()
