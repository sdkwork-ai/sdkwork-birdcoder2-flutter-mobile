#!/usr/bin/env python3
"""Renders every app icon and brand raster from the canonical BirdCoder master.

Run from the repository root:

    python3 app/tool/make_app_icons.py

The single source of truth is `app/assets/brand/app-icon.png` (the BirdCoder bird,
the same raster as sdkwork-birdcoder2's `apps/web/public/favicon.png`). This script
derives the four launcher variants (mist, night, frost, ink) and writes every
platform's icons from them:

    app/assets/brand/mark.png, mark-mono.png, app-icon-<variant>.png, menu_bar.png
    app/android/app/src/main/res/mipmap-*/ic_launcher*.png, drawable-*/ic_launcher_monochrome_art.png,
        mipmap-*/ic_stat_dsh_art.png
    app/ios/Runner/Assets.xcassets/AppIcon*.appiconset/*-1024.png, LaunchIcon*.imageset/*.png
    app/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png
    app/windows/runner/resources/app_icon.ico
    app/linux/runner/resources/app_icon.png
    app/ohos/AppScope/resources/base/media/{background,foreground}.png (+ night/frost/ink),
        entry/src/main/resources/base/media/{icon,start_icon}.png

Needs Pillow. The Android background gradients (`drawable/ic_launcher*_background.xml`)
are written by hand next to AppIconArt in app/lib/ui/settings/appearance/app_icon_picker.dart;
keep their colours in step with VARIANTS below (app_icon_picker_test checks).
"""
import argparse
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOT = os.path.dirname(os.path.dirname(HERE))

# Top-left and bottom-right of the visible 72 square, per launcher variant.
VARIANTS = {
    'mist': ((0x0F, 0xB4, 0xFC), (0x2E, 0x12, 0xFB)),
    'night': ((0x2C, 0x3D, 0x6C), (0x0C, 0x12, 0x2D)),
    'frost': ((0xFC, 0xFD, 0xFF), (0xDD, 0xE5, 0xF8)),
    'ink': ((0x29, 0x2B, 0x30), (0x0D, 0x0E, 0x11)),
}
DENSITIES = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0}
MASTER = 'app/assets/brand/app-icon.png'


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def model(t):
    """The master tile's background gradient, as the classifier sees it."""
    return lerp((26, 174, 252), (42, 56, 251), t ** 0.85)


def load_master(root):
    """The master trimmed to its tile (alpha >= 32) and centred on a square."""
    im = Image.open(os.path.join(root, MASTER)).convert('RGBA')
    box = im.getchannel('A').point(lambda v: 255 if v >= 32 else 0).getbbox()
    tile = im.crop(box)
    side = max(tile.size)
    sq = Image.new('RGBA', (side, side), (0, 0, 0, 0))
    sq.paste(tile, ((side - tile.width) // 2, (side - tile.height) // 2))
    return sq


def analyse(base):
    """Per pixel: how much it is art (1) or tile background (0), and the gradient t."""
    w, h = base.size
    px = base.load()
    weight = [[0.0] * w for _ in range(h)]
    ts = [[0.0] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            t = (x + y) / (w + h - 2)
            ts[y][x] = t
            if a == 0:
                continue
            gr, gg, gb = model(t)
            d = math.sqrt((r - gr) ** 2 + (g - gg) ** 2 + (b - gb) ** 2)
            weight[y][x] = max(0.0, min(1.0, (d - 18) / 32))
    return weight, ts


def variant_images(base, weight, ts):
    """RGBA tile and opaque square for each variant, at the master's resolution."""
    w, h = base.size
    px = base.load()
    out = {}
    for name, (top, bot) in VARIANTS.items():
        tile = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        opaque = Image.new('RGB', (w, h), (0, 0, 0))
        tp, op = tile.load(), opaque.load()
        for y in range(h):
            for x in range(w):
                r, g, b, a = px[x, y]
                if a == 0:
                    continue
                aw, t = weight[y][x], ts[y][x]
                bg = lerp(top, bot, t)
                art = (r, g, b)
                if name == 'frost':
                    lum = 0.299 * r + 0.587 * g + 0.114 * b
                    sat = max(r, g, b) - min(r, g, b)
                    if lum > 195 and sat < 70:
                        art = lerp((0x5B, 0x7C, 0xF5), (0x3A, 0x52, 0xD8), t)
                elif name == 'ink':
                    lum = 0.299 * r + 0.587 * g + 0.114 * b
                    v = round(max(0, min(255, (lum - 110) * 2.0 + 40)))
                    art = (v, v, v)
                elif name == 'night':
                    art = (r, g, b)
                color = lerp(bg, art, aw)
                tp[x, y] = (color[0], color[1], color[2], a)
                if a == 255:
                    op[x, y] = color
                else:
                    op[x, y] = lerp(bg, color, a / 255)
        out[name] = (tile, opaque)
    return out


def art_layer(base, weight, variant_tile):
    """The art alone (background removed) on a transparent canvas, same size as base."""
    w, h = base.size
    px = variant_tile.load()
    out = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    op = out.load()
    for y in range(h):
        for x in range(w):
            aw = weight[y][x]
            if aw <= 0:
                continue
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            op[x, y] = (r, g, b, round(a * aw))
    return out


def silhouette(base, weight):
    """White silhouette of the art (alpha only), same size as base."""
    w, h = base.size
    out = Image.new('RGBA', (w, h), (255, 255, 255, 0))
    op = out.load()
    px = base.load()
    for y in range(h):
        for x in range(w):
            # Crisp shape: the art's soft glow falls away below half coverage.
            aw = max(0.0, min(1.0, (weight[y][x] - 0.35) / 0.3))
            if aw <= 0:
                continue
            a = px[x, y][3]
            if a == 0:
                continue
            op[x, y] = (255, 255, 255, round(a * aw))
    return out


def scaled(img, size):
    return img.resize((size, size), Image.LANCZOS)


def on_canvas(img, canvas, size, fill=None):
    """[img] resized to [size] centred on a transparent [canvas] square."""
    out = Image.new('RGBA', (canvas, canvas), fill or (0, 0, 0, 0))
    s = scaled(img, size)
    off = (canvas - size) // 2
    out.alpha_composite(s, (off, off))
    return out


def rounded_mask(size, radius):
    k = 4
    m = Image.new('L', (size * k, size * k), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle((0, 0, size * k - 1, size * k - 1), radius=radius * k, fill=255)
    return m.resize((size, size), Image.LANCZOS)


def circle_mask(size):
    k = 4
    m = Image.new('L', (size * k, size * k), 0)
    ImageDraw.Draw(m).ellipse((0, 0, size * k - 1, size * k - 1), fill=255)
    return m.resize((size, size), Image.LANCZOS)


def with_mask(img, mask):
    out = img.copy()
    out.putalpha(Image.composite(img.getchannel('A'), Image.new('L', img.size, 0), mask))
    return out


def save_png(img, path, optimize=True):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, format='PNG', optimize=optimize)


def write_android(root, variants, arts, silhouettes):
    res = os.path.join(root, 'app/android/app/src/main/res')
    for d, k in DENSITIES.items():
        canvas = round(48 * k)
        tile_size = round(canvas * 40 / 48)
        round_size = round(canvas * 44 / 48)
        fg = round(108 * k)
        for name in VARIANTS:
            tile, opaque = variants[name]
            suffix = '' if name == 'mist' else f'_{name}'
            save_png(on_canvas(tile, canvas, tile_size), os.path.join(res, f'mipmap-{d}/ic_launcher{suffix}.png'))
            disc = scaled(opaque, round_size).convert('RGBA')
            disc.putalpha(circle_mask(round_size))
            save_png(on_canvas(disc, canvas, round_size), os.path.join(res, f'mipmap-{d}/ic_launcher{suffix}_round.png'))
            art = arts[name]
            save_png(on_canvas(art, fg, round(fg * 72 / 108)), os.path.join(res, f'mipmap-{d}/ic_launcher{suffix}_foreground.png'))
        sil = silhouettes['mist']
        save_png(on_canvas(sil, fg, round(fg * 72 / 108)), os.path.join(res, f'mipmap-{d}/ic_launcher_monochrome_art.png'))
        # Status-bar notification icon: the silhouette in the 22 of 24 live area.
        save_png(on_canvas(sil, round(24 * k), round(22 * k)), os.path.join(res, f'mipmap-{d}/ic_stat_dsh_art.png'))


def macos_icon(tile, size):
    inset = round(size * 100 / 1024)
    side = size - 2 * inset
    body = scaled(tile, side)
    canvas = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    shadow = Image.new('L', (size, size), 0)
    shadow.paste(body.getchannel('A'), (inset, inset + max(1, round(size * 12 / 1024))))
    shadow = shadow.filter(ImageFilter.GaussianBlur(max(0.5, size * 7 / 1024))).point(lambda v: round(v * 0.30))
    layer = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    layer.putalpha(shadow)
    canvas = Image.alpha_composite(canvas, layer)
    canvas.alpha_composite(body, (inset, inset))
    return canvas


def write_desktop(root, variants, silhouettes):
    # macOS: the tile on Apple's grid (824 of 1024) with its drop shadow.
    icons = os.path.join(root, 'app/macos/Runner/Assets.xcassets/AppIcon.appiconset')
    for size in (16, 32, 64, 128, 256, 512, 1024):
        save_png(macos_icon(variants['mist'][0], size), os.path.join(icons, f'app_icon_{size}.png'))
    # Windows: PNG frames in an ICO container, Windows' 22% corner radius.
    win = os.path.join(root, 'app/windows/runner/resources')
    os.makedirs(win, exist_ok=True)
    sizes = [16, 24, 32, 48, 64, 128, 256]
    frames = []
    for s in sizes:
        img = scaled(variants['mist'][1], s).convert('RGBA')
        img.putalpha(rounded_mask(s, round(s * 0.22)))
        frames.append(img)
    frames[-1].save(os.path.join(win, 'app_icon.ico'), format='ICO', sizes=[(s, s) for s in sizes], append_images=frames[:-1])
    # Linux: a 256 px PNG of the rounded tile.
    save_png(scaled(variants['mist'][0], 256), os.path.join(root, 'app/linux/runner/resources/app_icon.png'))


def write_ios(root, variants):
    assets = os.path.join(root, 'app/ios/Runner/Assets.xcassets')
    names = {'mist': ('AppIcon.appiconset', 'AppIcon-1024.png', 'LaunchIconMist.imageset', 'LaunchIconMist.png'),
             'night': ('AppIconNight.appiconset', 'AppIconNight-1024.png', 'LaunchIconNight.imageset', 'LaunchIconNight.png'),
             'frost': ('AppIconFrost.appiconset', 'AppIconFrost-1024.png', 'LaunchIconFrost.imageset', 'LaunchIconFrost.png'),
             'ink': ('AppIconInk.appiconset', 'AppIconInk-1024.png', 'LaunchIconInk.imageset', 'LaunchIconInk.png')}
    for name, (appset, appfile, launchset, launchfile) in names.items():
        opaque = variants[name][1]
        save_png(scaled(opaque, 1024), os.path.join(assets, appset, appfile))
        save_png(scaled(opaque, 512), os.path.join(assets, launchset, launchfile))


def write_ohos(root, variants, arts):
    app_media = os.path.join(root, 'app/ohos/AppScope/resources/base/media')
    entry_media = os.path.join(root, 'app/ohos/entry/src/main/resources/base/media')
    for name, (top, bot) in VARIANTS.items():
        # Full-bleed background gradient, top-left to bottom-right.
        bg = Image.new('RGB', (1024, 1024))
        px = bg.load()
        for y in range(1024):
            for x in range(1024):
                px[x, y] = lerp(top, bot, (x + y) / 2046)
        prefix = '' if name == 'mist' else f'{name}_'
        save_png(bg, os.path.join(app_media, f'{prefix}background.png'))
        # Art in the visible 72 of the 108 grid.
        save_png(on_canvas(arts[name], 1024, round(1024 * 72 / 108)), os.path.join(app_media, f'{prefix}foreground.png'))
    save_png(scaled(variants['mist'][0], 192), os.path.join(entry_media, 'icon.png'))
    save_png(on_canvas(variants['mist'][0], 648, 540), os.path.join(entry_media, 'start_icon.png'))


def write_brand(root, variants, silhouettes):
    brand = os.path.join(root, 'app/assets/brand')
    save_png(scaled(variants['mist'][0], 512), os.path.join(brand, 'mark.png'))
    save_png(scaled(silhouettes['mist'], 512), os.path.join(brand, 'mark-mono.png'))
    for name in VARIANTS:
        save_png(scaled(variants[name][1], 512), os.path.join(brand, f'app-icon-{name}.png'))
    menu = on_canvas(silhouettes['mist'], 36, 34)
    r, g, b, a = menu.split()
    menu = Image.merge('RGBA', (Image.new('L', menu.size, 0), Image.new('L', menu.size, 0), Image.new('L', menu.size, 0), a))
    save_png(menu, os.path.join(brand, 'menu_bar.png'))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--root', default=DEFAULT_ROOT)
    args = parser.parse_args()
    root = os.path.abspath(args.root)
    base = load_master(root)
    weight, ts = analyse(base)
    variants = variant_images(base, weight, ts)
    arts = {name: art_layer(base, weight, variants[name][0]) for name in VARIANTS}
    silhouettes = {name: silhouette(base, weight) for name in VARIANTS}
    write_android(root, variants, arts, silhouettes)
    write_desktop(root, variants, silhouettes)
    write_ios(root, variants)
    write_ohos(root, variants, arts)
    write_brand(root, variants, silhouettes)
    print(f'wrote app icons from {MASTER}')


if __name__ == '__main__':
    main()
