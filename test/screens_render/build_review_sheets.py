"""Stacks the screen renders into review sheets: one PNG per screen and size,
the three looks one above the other (side by side for phone and tablet
portrait), each labelled. Usage:

    python test/screens_render/build_review_sheets.py <captures dir> <sheets dir>

Captures are named `<look>__<screen>_<size>__<test>.png` by look_capture.dart.
"""

import glob
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

LOOKS = ['classic', 'glass', 'spotlight']
MAX_WIDTH = 1900
LABEL = 34


def font(size):
    for path in [
        os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'fonts', 'rubik', 'Rubik-VariableFont_wght.ttf'),
        'C:/Windows/Fonts/segoeui.ttf',
    ]:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def main(src, dst):
    os.makedirs(dst, exist_ok=True)
    groups = {}
    for path in glob.glob(os.path.join(src, '*.png')):
        m = re.match(r'(classic|glass|spotlight)__(.+?)__', os.path.basename(path))
        if not m:
            continue
        look, area = m.groups()
        groups.setdefault(area, {})[look] = path
    f = font(22)
    written = 0
    for area, looks in sorted(groups.items()):
        images = [(look, Image.open(looks[look]).convert('RGB')) for look in LOOKS if look in looks]
        tall = images[0][1].height > images[0][1].width
        if tall:
            # Side by side, scaled so the row fits the width.
            scale = min(1.0, (MAX_WIDTH - 20 * (len(images) - 1)) / sum(i.width for _, i in images))
            w = [int(i.width * scale) for _, i in images]
            h = int(images[0][1].height * scale)
            sheet = Image.new('RGB', (sum(w) + 20 * (len(images) - 1), h + LABEL), (40, 40, 40))
            x = 0
            for (look, im), width in zip(images, w):
                sheet.paste(im.resize((width, h), Image.LANCZOS), (x, LABEL))
                ImageDraw.Draw(sheet).text((x + 8, 5), f'{look.upper()} - {area}', fill='white', font=f)
                x += width + 20
        else:
            scale = min(1.0, MAX_WIDTH / images[0][1].width)
            w = int(images[0][1].width * scale)
            h = int(images[0][1].height * scale)
            sheet = Image.new('RGB', (w, (h + LABEL) * len(images)), (40, 40, 40))
            for n, (look, im) in enumerate(images):
                y = n * (h + LABEL)
                sheet.paste(im.resize((w, h), Image.LANCZOS), (0, y + LABEL))
                ImageDraw.Draw(sheet).text((8, y + 5), f'{look.upper()} - {area}', fill='white', font=f)
        sheet.save(os.path.join(dst, f'{area}.png'), optimize=True)
        written += 1
    print(f'{written} sheets in {dst}')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
