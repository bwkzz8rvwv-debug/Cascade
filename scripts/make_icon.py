#!/usr/bin/env python3
"""Draws the application icon (three layered windows, two of them showing only an edge)
and writes Resources/AppIcon.iconset plus Resources/AppIcon.icns. Needs Pillow."""
import os
import sys
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "Resources")
SCALE = 4            # supersampling factor
SIZE = 1024


def s(value):
    return int(round(value * SCALE))


def rounded(draw, box, radius, fill):
    draw.rounded_rectangle([s(box[0]), s(box[1]), s(box[2]), s(box[3])], radius=s(radius), fill=fill)


def shadow(canvas, box, radius, blur, offset, alpha):
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rounded(d, (box[0], box[1] + offset, box[2], box[3] + offset), radius, (0, 0, 0, alpha))
    layer = layer.filter(ImageFilter.GaussianBlur(s(blur)))
    canvas.alpha_composite(layer)


def main():
    canvas = Image.new("RGBA", (s(SIZE), s(SIZE)), (0, 0, 0, 0))

    # Icon body: rounded square with a vertical gradient.
    body = (100, 100, 924, 924)
    shadow(canvas, body, 186, 18, 12, 90)
    gradient = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    gd = ImageDraw.Draw(gradient)
    top, bottom = (43, 49, 82), (20, 23, 43)
    for y in range(s(body[1]), s(body[3])):
        t = (y - s(body[1])) / float(s(body[3]) - s(body[1]))
        color = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        gd.line([(s(body[0]), y), (s(body[2]), y)], fill=color)
    mask = Image.new("L", canvas.size, 0)
    rounded(ImageDraw.Draw(mask), body, 186, 255)
    canvas.paste(gradient, (0, 0), mask)

    # Three windows, back to front. The two behind show only their left edge.
    windows = [
        ((196, 318, 706, 706), 34, (52, 211, 153, 255)),    # back: green
        ((264, 304, 774, 720), 36, (59, 130, 246, 255)),    # middle: blue
        ((332, 290, 842, 734), 38, (248, 250, 252, 255)),   # front: the active window
    ]
    for box, radius, color in windows:
        shadow(canvas, box, radius, 14, 8, 110)
        layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        rounded(ImageDraw.Draw(layer), box, radius, color)
        canvas.alpha_composite(layer)

    # Title bar and controls of the front window.
    front = windows[2][0]
    bar = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    bd = ImageDraw.Draw(bar)
    rounded(bd, (front[0], front[1], front[2], front[1] + 76), 38, (226, 232, 240, 255))
    bd.rectangle([s(front[0]), s(front[1] + 40), s(front[2]), s(front[1] + 76)], fill=(226, 232, 240, 255))
    canvas.alpha_composite(bar)
    d = ImageDraw.Draw(canvas)
    for index, color in enumerate([(255, 95, 87), (254, 188, 46), (40, 200, 64)]):
        cx = front[0] + 44 + index * 40
        cy = front[1] + 38
        d.ellipse([s(cx - 13), s(cy - 13), s(cx + 13), s(cy + 13)], fill=color + (255,))
    # A few content lines.
    for index, width in enumerate([300, 380, 240, 340]):
        y = front[1] + 130 + index * 62
        rounded(d, (front[0] + 44, y, front[0] + 44 + width, y + 22), 11, (203, 213, 225, 255))

    master = canvas.resize((SIZE, SIZE), Image.LANCZOS)

    iconset = os.path.join(RES, "AppIcon.iconset")
    os.makedirs(iconset, exist_ok=True)
    for points in (16, 32, 128, 256, 512):
        master.resize((points, points), Image.LANCZOS).save(os.path.join(iconset, "icon_%dx%d.png" % (points, points)))
        master.resize((points * 2, points * 2), Image.LANCZOS).save(os.path.join(iconset, "icon_%dx%d@2x.png" % (points, points)))
    master.save(os.path.join(RES, "AppIcon.icns"), format="ICNS")
    master.save(os.path.join(RES, "AppIcon-1024.png"))
    print("icon written to", RES)


if __name__ == "__main__":
    sys.exit(main())
