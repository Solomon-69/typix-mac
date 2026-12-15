"""Typix app icon: the Typix logo (orange key-cap + speed lines) on Apple's own dark Terminal tile,
with Apple's lighting only (mac-app-icon skill, icon_kit). Run with /usr/bin/python3.
Usage: make_icon.py <glyph.png from render_glyph.mjs> <out_dir>"""
import sys, os
sys.path.insert(0, os.path.expanduser('~/.claude/skills/mac-app-icon/scripts'))
import numpy as np
from PIL import Image, ImageFilter
from icon_kit import Kit

glyph_png, out = sys.argv[1], sys.argv[2]
k = Kit(out_dir=out)
tile = k.tile_dark()
T = k.tileA > 0.5
ys, xs = np.where(T); x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
print('tile box', x0, x1, y0, y1)

g = Image.open(glyph_png).convert('RGBA')
g = g.crop(g.getbbox())
SCALE = 0.60          # glyph width as a share of the tile width (Apple glyphs sit well inside the tile)
tw = int((x1 - x0) * SCALE); th = round(g.height * tw / g.width)
g = g.resize((tw, th), Image.LANCZOS)
layer = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
cx, cy = (x0 + x1) // 2, (y0 + y1) // 2
layer.alpha_composite(g, (cx - tw // 2, cy - th // 2))  # 15 Dec: alpha_composite, not paste(g, mask=g), which squared the alpha and dimmed the see-through dashes; the mark is centred by its own box (the -8/-6 nudge made up for the old lopsided mark)
G = np.array(layer).astype(np.float32)
a = G[..., 3] / 255

res = tile.copy()
# soft contact shadow, same recipe as Kit.glyphs()
sh = np.array(Image.fromarray((a * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(9))).astype(np.float32) / 255
res[..., :3] *= (1 - np.roll(sh, 7, 0)[..., None] * 0.22)
# faint dark edge ring (Apple's emboss)
ring = k._outline(a, 3)
res[..., :3] *= (1 - ring[..., None] * 0.15)
# glyph colours exactly as the logo, gentle Apple top-to-bottom shade (2 percent)
shade = 1.0 - 0.02 * np.clip((np.arange(1024) - cy + th / 2) / th, 0, 1)[:, None, None]
res[..., :3] = res[..., :3] * (1 - a[..., None]) + G[..., :3] * shade * a[..., None]
lit, flat = k.save(res, 'Typix')
print(lit, flat)
