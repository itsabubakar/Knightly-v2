"""Knightly: the app's screens next to the design prototype's, to see what doesn't match yet.

Takes the app's screenshots from build/screenshots/ (written by the screenshot tests:
flutter test test/screenshots), renders the matching prototype screens of
design/knightly-minimal-mono.html with headless Edge, and writes each pair side by side to
build/screenshots/compare/, with an index.html showing them all.

  python scripts/compare_screens.py              # every pair
  python scripts/compare_screens.py 01 p1s       # only the pairs whose app shot or screen matches
  python scripts/compare_screens.py --light      # the prototype's light theme

Needs Pillow (pip install pillow) and Microsoft Edge.
"""

import argparse
import html
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
DESIGN = ROOT / 'design' / 'knightly-minimal-mono.html'
SHOTS = ROOT / 'build' / 'screenshots'
OUT = SHOTS / 'compare'

# The app's screenshot (build/screenshots/<name>.png) and the prototype screen it should match:
# (section id, screen id; the screen is found in whichever section has it). A screen of the
# prototype may match several app shots.
PAIRS = [
    ('20-train-tab', 'puzzles-proto', 'p0'),
    ('21-your-puzzles', 'puzzles-proto', 'p1'),
    ('22-start-sheet', 'puzzles-proto', 'p1s'),
    ('23-from-your-games', 'puzzles-proto', 'p2'),
    ('24-imported', 'puzzles-proto', 'p8'),
    ('24-imported', 'puzzles-proto', 'c13'),
    ('01-review-mistake', 'puzzles-proto', 'p9'),
    ('05-ct-setting-up', 'puzzles-proto', 't3'),
    ('06-ct-to-play', 'puzzles-proto', 'c10'),
    ('02-wrong', 'puzzles-proto', 'c11'),
    ('08-ct-solved', 'puzzles-proto', 'c12'),
    ('11-end-sheet', 'puzzles-proto', 'p9e'),
    ('12-ended-early', 'puzzles-proto', 'p10e'),
    ('13-done-for-today', 'puzzles-proto', 'p10'),
    ('30-weekly-plan', 'weekly-proto', 's6c'),
    ('30b-weekly-saving', 'weekly-proto', 's6c'),
    ('31-weekly-done', 'weekly-proto', 'done'),
    ('32-pdf-diagram-marked', 'books-proto', 'r5'),
    ('33-all-diagrams-marked', 'books-proto', 'r8'),
    # No prototype screen: shown on their own.
    ('34-corres-premove-queued', None, None),
    ('35-corres-premove-played', None, None),
]

# The app's screenshots are taken at a Galaxy A15's pixel ratio: the prototype is rendered at it too.
PIXEL_RATIO = 2.625

# Outside the phone's screen: cropped away.
CROP_COLOR = (255, 0, 255)

# Injected into the prototype: shows only the screen [sid] of section [sec], at the top left, on
# CROP_COLOR. The ancestors' classes are kept (the prototype's styles depend on them).
INJECT = """
<script>
window.addEventListener('load', function () { setTimeout(function () {
  var q = new URLSearchParams(location.search);
  // The screen, in whichever prototype section has it.
  var screen = document.querySelector('.ptp-s[data-sid="' + q.get('sid') + '"]');
  if (!screen) return;
  var stage = screen.closest('.ptp-stage');
  if (q.get('light') === null) stage.classList.add('Bd');
  stage.querySelectorAll('.ptp-s').forEach(function (s) { s.classList.toggle('on', s === screen); });
  var phone = screen.querySelector('.phone');
  var chain = [];
  for (var e = phone.parentElement; e && e !== document.body; e = e.parentElement) chain.unshift(e);
  var top = document.createElement('div'), cur = top;
  chain.forEach(function (a) {
    var d = document.createElement(a.tagName);
    d.className = a.className;
    if (a.id) d.id = a.id + '-x';
    cur.appendChild(d);
    cur = d;
  });
  cur.appendChild(phone.cloneNode(true));
  [].slice.call(document.body.children).forEach(function (c) {
    if (c.tagName !== 'SCRIPT') c.style.display = 'none';
  });
  document.body.insertBefore(top, document.body.firstChild);
  top.querySelectorAll('.ptp-stage,.ptp').forEach(function (x) {
    x.style.position = 'static'; x.style.display = 'block'; x.style.margin = '0';
  });
  top.querySelectorAll('.board').forEach(function (b) {
    if (b.offsetWidth) b.style.fontSize = (b.offsetWidth / 8 * 0.8) + 'px';
  });
  // The app's screenshots have no status bar or rounded corners: nor does the prototype's here.
  top.querySelectorAll('.sbar').forEach(function (b) { b.style.display = 'none'; });
  top.querySelector('.screen').style.borderRadius = '0';
  window.scrollTo(0, 0);
  var r = top.querySelector('.screen').getBoundingClientRect();
  var frame = document.createElement('div');
  frame.style.cssText = 'position:fixed;left:0;top:0;overflow:hidden;width:' + r.width +
    'px;height:' + r.height + 'px';
  top.style.cssText += ';position:absolute;left:' + (-r.left) + 'px;top:' + (-r.top) + 'px;width:' +
    document.documentElement.clientWidth + 'px';
  document.body.insertBefore(frame, top);
  frame.appendChild(top);
  document.documentElement.style.background = document.body.style.background = 'rgb(255,0,255)';
}, 400); });
</script>
"""


def find_edge():
    for path in [
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
        r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
        shutil.which('msedge') or '',
    ]:
        if path and Path(path).exists():
            return path
    sys.exit('Microsoft Edge not found.')


def prototype_page(work):
    """The prototype with INJECT, its links resolved from design/."""
    page = DESIGN.read_text(encoding='utf-8')
    base = '<base href="' + DESIGN.parent.as_uri() + '/">'
    page = page.replace('<head>', '<head>' + base, 1)
    end = page.rindex('</body>')
    path = work / 'prototype.html'
    path.write_text(page[:end] + INJECT + page[end:], encoding='utf-8')
    return path


def render(edge, page, work, sec, sid, light):
    """The prototype's screen [sid], cropped to the screen."""
    raw = work / f'raw-{sid}.png'
    url = page.as_uri() + f'?sec={sec}&sid={sid}' + ('&light' if light else '')
    # A profile of its own for each render: Edge hangs now and then when one is still in use.
    for attempt in range(2):
        try:
            subprocess.run(
                [
                    edge,
                    '--headless=new',
                    '--disable-gpu',
                    '--hide-scrollbars',
                    f'--user-data-dir={work / f"edge-{sid}-{attempt}"}',
                    f'--force-device-scale-factor={PIXEL_RATIO}',
                    '--window-size=520,1000',
                    '--virtual-time-budget=6000',
                    f'--screenshot={raw}',
                    url,
                ],
                check=True,
                capture_output=True,
                timeout=45,
            )
            break
        except subprocess.TimeoutExpired:
            if attempt == 1:
                sys.exit(f'Edge timed out rendering prototype screen {sid}.')
            print(f'  Edge timed out, trying {sid} again...', flush=True)
    image = Image.open(raw).convert('RGB')
    # No CROP_COLOR: the screen wasn't found, the page shows as it is.
    if image.getpixel((image.width - 1, image.height - 1)) != CROP_COLOR:
        sys.exit(f'Prototype screen {sid} not found in {DESIGN.name}.')
    # The screen: the box of what isn't CROP_COLOR.
    diff = ImageChops.difference(image, Image.new('RGB', image.size, CROP_COLOR)).convert('L')
    mask = diff.point(lambda v: 255 if v > 24 else 0)
    box = mask.getbbox()
    if box is None:
        sys.exit(f'Prototype screen {sid} rendered empty: is it in section {sec}?')
    return image.crop(box)


def side_by_side(app, proto, left_label, right_label):
    height = max(app.height, proto.height)
    app = app.resize((round(app.width * height / app.height), height))
    proto = proto.resize((round(proto.width * height / proto.height), height))
    gap, header = 60, 110
    sheet = Image.new('RGB', (app.width + gap + proto.width, header + height), (40, 40, 40))
    sheet.paste(app, (0, header))
    sheet.paste(proto, (app.width + gap, header))
    draw = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype('segoeui.ttf', 44)
    except OSError:
        font = ImageFont.load_default()
    draw.text((10, 30), left_label, fill=(230, 230, 230), font=font)
    draw.text((app.width + gap + 10, 30), right_label, fill=(230, 230, 230), font=font)
    return sheet


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('only', nargs='*', help='app shots or prototype screens to compare')
    parser.add_argument('--light', action='store_true', help="the prototype's light theme")
    args = parser.parse_args()

    pairs = [
        p for p in PAIRS
        if not args.only or any(o in p[0] or o == p[2] for o in args.only)
    ]
    if not pairs:
        sys.exit('Nothing to compare: see PAIRS in ' + Path(__file__).name)

    edge = find_edge()
    OUT.mkdir(parents=True, exist_ok=True)
    titles = {}
    page_text = DESIGN.read_text(encoding='utf-8')
    for _, _, sid in pairs:
        if sid is None:
            continue
        marker = f'data-sid="{sid}"'
        at = page_text.find(marker)
        title_at = page_text.find('data-title="', at) + len('data-title="')
        titles[sid] = page_text[title_at:page_text.find('"', title_at)] if at >= 0 else sid

    written, missing = [], []
    with tempfile.TemporaryDirectory(prefix='knightly-compare-') as tmp:
        work = Path(tmp)
        page = prototype_page(work)
        rendered = {}
        for shot, sec, sid in pairs:
            app_path = SHOTS / f'{shot}.png'
            if not app_path.exists():
                missing.append(shot)
                continue
            if sid is None:
                # No prototype screen: the app's alone.
                name = f'{shot}.png'
                shutil.copyfile(app_path, OUT / name)
                written.append((name, shot, sid))
                continue
            if sid not in rendered:
                print(f'Rendering prototype {sid}...', flush=True)
                rendered[sid] = render(edge, page, work, sec, sid, args.light)
            sheet = side_by_side(
                Image.open(app_path).convert('RGB'),
                rendered[sid],
                f'App · {shot}',
                f'Prototype · {sid} · {titles[sid]}',
            )
            name = f'{shot}__{sid}.png'
            sheet.save(OUT / name, optimize=True)
            written.append((name, shot, sid))

    rows = '\n'.join(
        (
            f'<h2>{html.escape(shot)} · no prototype screen</h2>'
            if sid is None
            else f'<h2>{html.escape(shot)} ↔ {html.escape(sid)} · {html.escape(titles[sid])}</h2>'
        )
        # The save time in the link: a refresh shows the new image, not the browser's cached one.
        + f'<img src="{html.escape(name)}?v={int((OUT / name).stat().st_mtime)}">'
        for name, shot, sid in written
    )
    (OUT / 'index.html').write_text(
        '<!doctype html><meta charset="utf-8"><title>Knightly · app vs prototype</title>'
        '<style>body{background:#222;color:#eee;font:15px system-ui;margin:20px}'
        'img{max-width:100%;max-height:92vh;display:block;margin-bottom:40px}</style>'
        + rows,
        encoding='utf-8',
    )
    print(f'Wrote {len(written)} comparisons to {OUT}')
    if missing:
        print('No app screenshot for: ' + ', '.join(sorted(set(missing)))
              + ' (run: flutter test test/screenshots)')


if __name__ == '__main__':
    main()
