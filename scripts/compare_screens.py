"""Knightly: the app's screens next to the design prototype's, to see what doesn't match yet.

Takes the app's screenshots from build/screenshots/ (written by the screenshot tests:
flutter test test/screenshots), renders the matching prototype screens of
design/knightly-minimal-mono.html with headless Edge, and writes each pair side by side to
build/screenshots/compare/, with the hub, index.html: the screens being compared, grouped by
build step, with the differences found; the groups already confirmed, in one line each; and links
to the other pages. The design doc links to the hub ("Screen compare"). The user reviews there
(a verdict per screen, Fix or Keep per difference, notes) and copies the decisions into the chat.

The groups, their status and the notes are in scripts/compare_hub.json. A group marked confirmed
is no longer rendered, and its images are deleted.

  python scripts/compare_screens.py              # every group not confirmed
  python scripts/compare_screens.py 01 p1s       # only the pairs whose app shot or screen matches
  python scripts/compare_screens.py --light      # the prototype's light theme
  python scripts/compare_screens.py --hub        # only rewrite the hub (after editing the JSON)

Needs Pillow (pip install pillow) and Microsoft Edge.
"""

import argparse
import html
import json
import time
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parent.parent
DESIGN = ROOT / 'design' / 'knightly-minimal-mono.html'
SHOTS = ROOT / 'build' / 'screenshots'
OUT = SHOTS / 'compare'

# The groups of pairs to compare, their status and notes: see its "_help".
HUB = ROOT / 'scripts' / 'compare_hub.json'

STATUS_LABELS = {'building': 'Being built', 'review': 'Waiting for your OK'}
STEP_LABELS = {'planned': 'Planned', 'building': 'Being built', 'review': 'In review', 'done': 'Done'}


def load_hub():
    return json.loads(HUB.read_text(encoding='utf-8'))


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


def app_name(shot):
    return f'{shot}.app.png'


def proto_name(sid):
    return f'{sid}.design.png'


# The hub's page, drawn by HUB_SCRIPT from the data the script embeds (HUB_DATA): a sidebar of
# groups and screens; each group a grid of cards (the app's shot and the design's screen, the
# differences found). The user reviews there: a screen Looks right or Needs work, each difference
# Fix or Keep, a note of their own, a whole group OK'd. Kept in the browser (localStorage), and
# Copy decisions puts them on the clipboard as text to paste into the chat. A card opens large,
# side by side, flipped (the two in the same place) or with a slider, with the same buttons.
HUB_STYLE = """
*{box-sizing:border-box}
body{margin:0;background:#F4F3EF;color:#141413;font:14px/1.45 'Segoe UI',system-ui,sans-serif}
a{color:#2B4ACB;text-decoration:none}
button{font:600 12.5px 'Segoe UI',sans-serif;border:1px solid #CFCDC5;background:#FAFAF7;color:#141413;border-radius:4px;padding:4px 10px;cursor:pointer}
button:hover{border-color:#141413}
aside{position:fixed;inset:0 auto 0 0;width:280px;overflow:auto;border-right:1px solid #E3E2DC;padding:22px 18px 40px}
aside h1{font:italic 22px Georgia,serif;margin:0}
aside .sub{color:#66655F;font-size:12px;margin:2px 0 14px}
aside .g{margin:16px 0 4px;font-weight:700;font-size:13px}
aside .g a{color:inherit}
aside .s{display:flex;gap:6px;color:#4A4945;font-size:12.5px;padding:3px 0 3px 10px;border-left:2px solid #E3E2DC}
aside .s span{flex:1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
aside .s:hover{border-left-color:#141413;color:#141413}
aside .s i{font-style:normal;font-weight:700}
.i-ok{color:#2E7D32}.i-work{color:#B3261E}.i-none{color:#B9B7AE}.i-upd{color:#B08900;font-weight:700}
aside .sec{margin-top:26px;font-size:11px;letter-spacing:.14em;text-transform:uppercase;color:#66655F;font-weight:700}
aside ul{margin:6px 0;padding-left:16px;font-size:12.5px;color:#66655F}
.tally{position:sticky;top:0;z-index:3;background:#F4F3EF;border-bottom:1px solid #141413;padding:12px 0;display:flex;gap:18px;align-items:center}
.tally h2{font:400 30px Georgia,serif;margin:0;flex:1}
.tally .n{text-align:center}.tally .n b{display:block;font:400 22px Georgia,serif}.tally .n span{font-size:11.5px;color:#66655F}
.tally .copy{background:#141413;color:#FAFAF7;border-color:#141413;padding:8px 16px;font-size:13.5px}
main{margin-left:280px;padding:0 34px 80px}
.how{color:#66655F;font-size:13px;margin:12px 0 0}
section{margin-top:36px}
section > h3{font:400 24px Georgia,serif;margin:0 0 4px;display:flex;align-items:center;gap:12px;flex-wrap:wrap}
.pill{font:700 11px 'Segoe UI',sans-serif;letter-spacing:.06em;text-transform:uppercase;padding:3px 8px;border-radius:3px}
.pill.building{background:#F3E2A6;color:#5A4A12}.pill.review{background:#DCE3FA;color:#1F3590}.pill.ok{background:#D6EDD8;color:#1E5E22}
.gbar{display:flex;gap:10px;align-items:center;color:#66655F;font-size:13px;margin:0 0 14px}
.gbar button.on{background:#2E7D32;color:#fff;border-color:#2E7D32}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(340px,1fr));gap:18px}
.card{background:#FAFAF7;border:1px solid #E3E2DC;border-radius:6px;padding:12px;display:flex;flex-direction:column}
.card.ok{border-color:#2E7D32}.card.work{border-color:#B3261E}
.updated{background:#FFF4CC;border:1px solid #E0B400;border-radius:6px;padding:6px 8px;margin-bottom:8px;font-size:12.5px;font-weight:600}
.updated span{font-weight:400;color:#5C5A52}
.pair{display:grid;grid-template-columns:1fr 1fr;gap:8px;cursor:zoom-in}
.pair figure{margin:0}.pair img,.pair .none{width:100%;aspect-ratio:9/19.5;object-fit:cover;object-position:top;border-radius:4px;background:#111;display:block}
.pair .none{display:flex;align-items:center;justify-content:center;color:#999;font-size:12px;text-align:center;padding:10px}
figcaption{font-size:11px;letter-spacing:.12em;text-transform:uppercase;color:#66655F;font-weight:700;margin-top:4px}
.card h4{margin:10px 0 0;font-size:14.5px}.ids{font:11px Consolas,monospace;color:#66655F}
.rev{margin-top:10px;display:flex;flex-direction:column;gap:8px}
.verdict{display:flex;gap:6px}
.verdict button.ok.on{background:#2E7D32;color:#fff;border-color:#2E7D32}
.verdict button.work.on{background:#B3261E;color:#fff;border-color:#B3261E}
.diffs{display:flex;flex-direction:column;gap:6px}
.diff{display:flex;gap:8px;align-items:flex-start;font-size:12.5px}
.diff .t{flex:1}.diff .t.open{color:#B3261E}.diff .t.fixed{color:#2E7D32}.diff .t.why{color:#66655F}
.diff .b{display:flex;gap:4px;flex:none}
.diff button{padding:2px 8px;font-size:11.5px}
.diff button.fix.on{background:#B3261E;color:#fff;border-color:#B3261E}
.diff button.keep.on{background:#2E7D32;color:#fff;border-color:#2E7D32}
.nodiff{font-size:12.5px;color:#66655F}
textarea{width:100%;min-height:38px;resize:vertical;font:12.5px 'Segoe UI',sans-serif;border:1px solid #CFCDC5;border-radius:4px;padding:6px 8px;background:#fff}
.steps{margin-top:22px;background:#FAFAF7;border:1px solid #E3E2DC;border-radius:6px;padding:14px 18px}
.steps h3{font:400 20px Georgia,serif;margin:0 0 6px}
.steps ol{margin:0;padding-left:20px}.steps li{margin:6px 0}.steps li.done{color:#66655F}
.pill.planned{background:#E7E5DF;color:#4A4945}.pill.done{background:#D6EDD8;color:#1E5E22}
#lb{position:fixed;inset:0;background:rgba(20,20,19,.95);display:none;z-index:9;color:#eee}
#lb.on{display:flex;flex-direction:column}
#lb .bar{display:flex;gap:8px;align-items:center;padding:10px 18px}
#lb .bar b{flex:1;font-weight:600}
#lb .bar button{background:#2a2a28;color:#eee;border-color:#555}
#lb .bar button.on{background:#eee;color:#141413}
#lb .body{flex:1;display:flex;gap:20px;overflow:hidden;padding:0 18px 18px}
#lb .view{flex:1;display:flex;gap:20px;justify-content:center;align-items:flex-start;overflow:auto}
#lb .view figure{margin:0;text-align:center}
#lb .view img{height:calc(100vh - 100px);border-radius:6px;display:block}
#lb figcaption{color:#aaa}
#lb .slide{position:relative}
#lb .slide .over{position:absolute;inset:0 auto 0 0;overflow:hidden;border-right:2px solid #F3E2A6}
#lb .slide .over img{max-width:none}
#lb .slide input{width:100%}
#lb .side{width:360px;flex:none;overflow:auto;background:#FAFAF7;color:#141413;border-radius:6px;padding:14px}
#lb .side h4{margin:0 0 8px}
"""

HUB_SCRIPT = r"""
var KEY = 'knightly-screen-compare';
var DEC = JSON.parse(localStorage.getItem(KEY) || '{}');
DEC.screens = DEC.screens || {}; DEC.groups = DEC.groups || {};
function save() { localStorage.setItem(KEY, JSON.stringify(DEC)); tally(); sidebar(); }
function esc(s) { return String(s).replace(/[&<>"]/g, function (c) { return {'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c]; }); }
function cls(n) { return /^Fixed/.test(n) ? 'fixed' : /^Open/.test(n) ? 'open' : /^Differs/.test(n) ? 'why' : ''; }
function sd(k) { return DEC.screens[k] = DEC.screens[k] || {v: '', d: {}, note: ''}; }
var screens = [];
DATA.groups.forEach(function (g) { g.pairs.forEach(function (p) { p.group = g; screens.push(p); }); });
// A screen whose app shot changed since it was marked Needs work (a fix to look at): its verdict and
// Fix / Keep start again, its note is kept as the earlier one, and the card says Updated.
screens.forEach(function (p) {
  var d = sd(p.key);
  if (d.v === 'work' && p.app && d.seen !== p.app) {
    d.updated = true; d.v = ''; d.d = {};
    if (d.note) { d.was = d.note; d.note = ''; }
  }
  if (d.v) d.seen = p.app;
});
localStorage.setItem(KEY, JSON.stringify(DEC));

function reviewHtml(p) {
  var d = sd(p.key);
  var h = (d.updated ? '<div class="updated">Updated since you marked it Needs work' +
    (d.was ? '<br><span>Your note: ' + esc(d.was) + '</span>' : '') + '</div>' : '') + '<div class="verdict"><button class="ok' + (d.v === 'ok' ? ' on' : '') + '" data-k="' + p.key + '" data-v="ok">Looks right</button>' +
    '<button class="work' + (d.v === 'work' ? ' on' : '') + '" data-k="' + p.key + '" data-v="work">Needs work</button></div>';
  if (p.notes.length) {
    h += '<div class="diffs">' + p.notes.map(function (n, i) {
      var x = d.d[n] || '';
      return '<div class="diff"><span class="t ' + cls(n) + '">' + esc(n) + '</span><span class="b">' +
        '<button class="fix' + (x === 'fix' ? ' on' : '') + '" data-k="' + p.key + '" data-n="' + i + '" data-x="fix">Fix</button>' +
        '<button class="keep' + (x === 'keep' ? ' on' : '') + '" data-k="' + p.key + '" data-n="' + i + '" data-x="keep">Keep</button></span></div>';
    }).join('') + '</div>';
  } else {
    h += '<div class="nodiff">No differences listed yet. Write what you see below.</div>';
  }
  h += '<textarea data-k="' + p.key + '" placeholder="Anything else on this screen…">' + esc(d.note) + '</textarea>';
  return h;
}

function render() {
  var main = document.getElementById('groups');
  main.innerHTML = DATA.groups.map(function (g) {
    var ok = DEC.groups[g.id];
    return '<section id="' + g.id + '"><h3>' + esc(g.title) + '<span class="pill ' + (ok ? 'ok' : g.status) + '">' + (ok ? 'OK’d by you' : esc(g.label)) + '</span></h3>' +
      '<div class="gbar">' + g.pairs.length + ' screens' + (g.about ? ' · ' + esc(g.about) : '') +
      ' <button class="gok' + (ok ? ' on' : '') + '" data-g="' + g.id + '">' + (ok ? '✓ Whole group OK' : 'OK the whole group') + '</button></div>' +
      '<div class="grid">' + g.pairs.map(function (p) {
        var v = sd(p.key).v;
        return '<div class="card ' + v + '" id="c-' + p.key + '"><div class="pair" data-open="' + p.key + '">' +
          '<figure>' + (p.app ? '<img loading="lazy" src="' + p.app + '">' : '<div class="none">No app shot yet</div>') + '<figcaption>App</figcaption></figure>' +
          '<figure>' + (p.design ? '<img loading="lazy" src="' + p.design + '">' : '<div class="none">No design screen</div>') + '<figcaption>Design</figcaption></figure></div>' +
          '<h4>' + esc(p.title) + '</h4><div class="ids">' + esc(p.shot) + (p.sid ? ' · ' + esc(p.sid) : '') + '</div>' +
          '<div class="rev">' + reviewHtml(p) + '</div></div>';
      }).join('') + '</div></section>';
  }).join('');
  tally(); sidebar();
}

function sidebar() {
  document.getElementById('nav').innerHTML = DATA.groups.map(function (g) {
    return '<div class="g"><a href="#' + g.id + '">' + (DEC.groups[g.id] ? '✓ ' : '') + esc(g.title) + '</a></div>' +
      g.pairs.map(function (p) {
        var v = sd(p.key).v;
        return '<a class="s" href="#c-' + p.key + '"><span>' + esc(p.title) + '</span><i class="' + (v === 'ok' ? 'i-ok">✓' : v === 'work' ? 'i-work">✗' : sd(p.key).updated ? 'i-upd">↻' : 'i-none">·') + '</i></a>';
      }).join('');
  }).join('');
}

function tally() {
  var ok = 0, work = 0, fix = 0, keep = 0;
  screens.forEach(function (p) {
    var d = sd(p.key);
    if (d.v === 'ok') ok++; if (d.v === 'work') work++;
    Object.keys(d.d).forEach(function (n) { if (d.d[n] === 'fix') fix++; if (d.d[n] === 'keep') keep++; });
  });
  document.getElementById('t-ok').textContent = ok;
  document.getElementById('t-work').textContent = work;
  document.getElementById('t-fix').textContent = fix + ' / ' + keep;
  document.getElementById('t-left').textContent = screens.length - ok - work;
}

function copyText() {
  var out = ['Screen compare decisions · ' + new Date().toLocaleString()];
  DATA.groups.forEach(function (g) {
    var lines = [];
    g.pairs.forEach(function (p) {
      var d = sd(p.key), sub = [];
      p.notes.forEach(function (n) { if (d.d[n]) sub.push('  - ' + (d.d[n] === 'fix' ? 'Fix' : 'Keep') + ': ' + n.replace(/^(Open|Fixed|Differs):\s*/, '')); });
      if (d.note.trim()) sub.push('  - My note: ' + d.note.trim().replace(/\n+/g, ' / '));
      if (!d.v && !sub.length) return;
      lines.push('- ' + p.title + ' (' + p.shot + (p.sid ? ' ↔ ' + p.sid : '') + '): ' + (d.v === 'ok' ? 'looks right' : d.v === 'work' ? 'needs work' : 'no verdict'));
      lines = lines.concat(sub);
    });
    if (DEC.groups[g.id]) lines.unshift('- Whole group OK');
    if (lines.length) { out.push(''); out.push('## ' + g.title); out = out.concat(lines); }
  });
  return out.length > 1 ? out.join('\n') : '';
}

document.addEventListener('click', function (e) {
  var t = e.target.closest('button, [data-open]');
  if (!t) return;
  if (t.dataset.open) return openLb(screens.findIndex(function (p) { return p.key === t.dataset.open; }));
  if (t.dataset.v) {
    var d = sd(t.dataset.k); d.v = d.v === t.dataset.v ? '' : t.dataset.v;
    var p = screens.filter(function (x) { return x.key === t.dataset.k; })[0];
    if (p) d.seen = p.app;
    if (d.v) { d.updated = false; d.was = ''; }
    save(); refresh();
  }
  else if (t.dataset.x) {
    var p = screens.find(function (q) { return q.key === t.dataset.k; }), n = p.notes[+t.dataset.n], d2 = sd(p.key);
    d2.d[n] = d2.d[n] === t.dataset.x ? '' : t.dataset.x; if (!d2.d[n]) delete d2.d[n]; save(); refresh();
  }
  else if (t.dataset.g) {
    var g = t.dataset.g; DEC.groups[g] = !DEC.groups[g];
    if (DEC.groups[g]) screens.forEach(function (p) { if (p.group.id === g && !sd(p.key).v) sd(p.key).v = 'ok'; });
    save(); refresh();
  }
  else if (t.id === 'copy') {
    var txt = copyText();
    if (!txt) return alert('Nothing decided yet.');
    navigator.clipboard.writeText(txt).then(function () { t.textContent = 'Copied ✓'; setTimeout(function () { t.textContent = 'Copy decisions'; }, 1600); },
      function () { prompt('Copy these decisions:', txt); });
  }
  else if (t.id === 'clear') { if (confirm('Clear all your decisions on this page?')) { DEC = {screens: {}, groups: {}}; save(); refresh(); } }
});
document.addEventListener('input', function (e) {
  if (e.target.tagName === 'TEXTAREA') { sd(e.target.dataset.k).note = e.target.value; localStorage.setItem(KEY, JSON.stringify(DEC));
    document.querySelectorAll('textarea[data-k="' + e.target.dataset.k + '"]').forEach(function (x) { if (x !== e.target) x.value = e.target.value; }); }
  if (e.target.type === 'range') document.querySelector('#lb .over').style.width = e.target.value + '%';
});

// The large view.
var lb = document.getElementById('lb'), at = -1, mode = 'side', flipSide = 0;
function refresh() {
  var y = window.scrollY; render(); window.scrollTo(0, y);
  if (lb.classList.contains('on')) drawLb();
}
function openLb(i) { at = i; flipSide = 0; lb.classList.add('on'); drawLb(); }
function drawLb() {
  var p = screens[at];
  lb.querySelector('.bar b').textContent = p.title + '  ·  ' + (at + 1) + ' of ' + screens.length;
  lb.querySelectorAll('[data-m]').forEach(function (b) { b.classList.toggle('on', b.dataset.m === mode); });
  var fig = function (src, cap) { return src ? '<figure><img src="' + src + '"><figcaption>' + cap + '</figcaption></figure>' : ''; };
  var v = lb.querySelector('.view'), m = p.design ? mode : 'side';
  if (m === 'side') v.innerHTML = fig(p.app, 'App') + fig(p.design, 'Design');
  else if (m === 'flip') v.innerHTML = fig(flipSide ? p.design : p.app, (flipSide ? 'Design' : 'App') + ' · Space or click to flip');
  else v.innerHTML = '<figure><div class="slide"><img src="' + p.design + '"><div class="over" style="width:50%"><img src="' + p.app + '"></div></div>' +
    '<input type="range" min="0" max="100" value="50"><figcaption>App on the left of the line · design on the right</figcaption></figure>';
  lb.querySelector('.side').innerHTML = '<h4>' + esc(p.title) + '</h4><div class="ids">' + esc(p.group.title) + '</div><div class="rev">' + reviewHtml(p) + '</div>';
}
lb.querySelector('.view').addEventListener('click', function (e) { if (mode === 'flip' && e.target.tagName === 'IMG') { flipSide = 1 - flipSide; drawLb(); } });
lb.querySelectorAll('[data-m]').forEach(function (b) { b.onclick = function () { mode = b.dataset.m; flipSide = 0; drawLb(); }; });
lb.querySelector('[data-a=prev]').onclick = function () { openLb((at + screens.length - 1) % screens.length); };
lb.querySelector('[data-a=next]').onclick = function () { openLb((at + 1) % screens.length); };
lb.querySelector('[data-a=close]').onclick = function () { lb.classList.remove('on'); };
document.addEventListener('keydown', function (e) {
  if (!lb.classList.contains('on') || e.target.tagName === 'TEXTAREA') return;
  if (e.key === 'Escape') lb.classList.remove('on');
  if (e.key === 'ArrowRight') openLb((at + 1) % screens.length);
  if (e.key === 'ArrowLeft') openLb((at + screens.length - 1) % screens.length);
  if (e.key === '1') { mode = 'side'; drawLb(); } if (e.key === '2') { mode = 'flip'; drawLb(); } if (e.key === '3') { mode = 'slider'; drawLb(); }
  if (e.key === ' ') { e.preventDefault(); if (mode !== 'flip') mode = 'flip'; else flipSide = 1 - flipSide; drawLb(); }
});
render();
"""


def write_hub(hub, titles):
    esc = html.escape
    groups = [g for g in hub['groups'] if g['status'] != 'confirmed']

    def ver(name):
        path = OUT / name
        # The save time in the link: a refresh shows the new image, not a cached one.
        return f'{name}?v={int(path.stat().st_mtime)}' if path.exists() else ''

    data = {'groups': []}
    for g in groups:
        sids = [sid for _, _, sid in g['pairs']]
        pairs = []
        for shot, sec, sid in g['pairs']:
            title = titles.get(sid, shot) if sid else shot
            # Two app shots of one design screen: told apart by the shot.
            if sid and sids.count(sid) > 1:
                title += f' ({shot})'
            pairs.append({
                'key': f'{shot}--{sid}', 'shot': shot, 'sid': sid, 'title': title,
                'app': ver(app_name(shot)), 'design': ver(proto_name(sid)) if sid else '',
                'notes': g.get('notes', {}).get(shot, []),
            })
        data['groups'].append({
            'id': g['id'], 'title': g['title'], 'status': g['status'],
            'label': STATUS_LABELS.get(g['status'], g['status']), 'about': g.get('about', ''),
            'pairs': pairs,
        })

    side = [
        '<aside><h1>Knightly</h1><div class="sub">Screen compare · app vs design</div><div id="nav"></div>'
    ]
    if hub.get('confirmed'):
        side.append('<div class="sec">Confirmed</div><ul>' + ''.join(
            f'<li>{esc(c["title"])} · {esc(c.get("date", ""))}</li>' for c in hub['confirmed']) + '</ul>')
    if hub.get('links'):
        side.append('<div class="sec">Elsewhere</div><ul>' + ''.join(
            f'<li><a href="{esc(url)}">{esc(label)}</a></li>' for label, url in hub['links']) + '</ul>')
    side.append('<div class="sec">Your decisions</div><p style="margin:8px 0"><button id="clear">'
                'Clear them all</button></p></aside>')
    top = (
        '<div class="tally"><h2>Screen compare</h2>'
        '<div class="n"><b id="t-ok">0</b><span>look right</span></div>'
        '<div class="n"><b id="t-work">0</b><span>need work</span></div>'
        '<div class="n"><b id="t-fix">0</b><span>fix / keep</span></div>'
        '<div class="n"><b id="t-left">0</b><span>not reviewed</span></div>'
        '<button class="copy" id="copy">Copy decisions</button></div>'
        '<p class="how">The app on the left, the design on the right. For each screen: <b>Looks right</b> or '
        '<b>Needs work</b>; each difference I found: <b>Fix</b> or <b>Keep</b>; anything else in the box. '
        'A group that\'s all fine: <b>OK the whole group</b>. Your choices stay in this browser. When '
        'you\'re done, <b>Copy decisions</b> and paste them into the chat. Click the pictures to open them '
        'large: 1 side by side, 2 flip (Space), 3 slider, ← → next screen. '
        f'Updated {time.strftime("%d %b %Y, %H:%M")}.</p>'
    )
    group_ids = {g['id'] for g in groups}
    steps_html = ''
    if hub.get('steps'):
        steps_html = '<div class="steps"><h3>Build steps</h3><ol>' + ''.join(
            f'<li class="{esc(st["status"])}"><span class="pill {esc(st["status"])}">'
            f'{esc(STEP_LABELS.get(st["status"], st["status"]))}</span> {esc(st["title"])}'
            + (f' · <a href="{esc(st["design"])}">design</a>' if st.get('design') else '')
            + (f' · <a href="#{esc(st["id"])}">screens</a>' if st['id'] in group_ids else '')
            + '</li>' for st in hub['steps']) + '</ol></div>'
    lightbox = (
        '<div id="lb"><div class="bar"><b></b><button data-m="side">Side by side</button>'
        '<button data-m="flip">Flip</button><button data-m="slider">Slider</button>'
        '<button data-a="prev">←</button><button data-a="next">→</button>'
        '<button data-a="close">Close</button></div>'
        '<div class="body"><div class="view"></div><div class="side"></div></div></div>'
    )
    data_json = json.dumps(data, ensure_ascii=False).replace('</', '<\\/')
    (OUT / 'index.html').write_text(
        '<!doctype html><meta charset="utf-8"><title>Knightly · screen compare</title>'
        f'<style>{HUB_STYLE}</style>' + ''.join(side) + '<main>' + top
        + steps_html + '<div id="groups"></div></main>' + lightbox
        + f'<script>var DATA = {data_json};{HUB_SCRIPT}</script>',
        encoding='utf-8',
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('only', nargs='*', help='app shots or prototype screens to compare')
    parser.add_argument('--light', action='store_true', help="the prototype's light theme")
    parser.add_argument('--hub', action='store_true', help='only rewrite the hub page')
    args = parser.parse_args()

    hub = load_hub()
    OUT.mkdir(parents=True, exist_ok=True)
    page_text = DESIGN.read_text(encoding='utf-8')
    titles = {}
    for g in hub['groups']:
        for _, _, sid in g['pairs']:
            if sid is None or sid in titles:
                continue
            at = page_text.find(f'data-sid="{sid}"')
            title_at = page_text.find('data-title="', at) + len('data-title="')
            titles[sid] = page_text[title_at:page_text.find('"', title_at)] if at >= 0 else sid

    # A confirmed group's images go (a design screen another open group still shows stays).
    keep = {proto_name(sid) for g in hub['groups'] if g['status'] != 'confirmed'
            for _, _, sid in g['pairs'] if sid}
    for g in hub['groups']:
        if g['status'] == 'confirmed':
            for shot, _, sid in g['pairs']:
                (OUT / app_name(shot)).unlink(missing_ok=True)
                if sid and proto_name(sid) not in keep:
                    (OUT / proto_name(sid)).unlink(missing_ok=True)

    if args.hub:
        write_hub(hub, titles)
        print(f'Wrote the hub: {OUT / "index.html"}')
        return

    pairs = [
        tuple(p) for g in hub['groups'] if g['status'] != 'confirmed' for p in g['pairs']
        if not args.only or any(o in p[0] or o == p[2] for o in args.only)
    ]
    if not pairs:
        sys.exit('Nothing to compare: see ' + HUB.name)

    edge = find_edge()
    written, missing = 0, []
    with tempfile.TemporaryDirectory(prefix='knightly-compare-') as tmp:
        work = Path(tmp)
        page = prototype_page(work)
        rendered = set()
        for shot, sec, sid in pairs:
            app_path = SHOTS / f'{shot}.png'
            if app_path.exists():
                shutil.copyfile(app_path, OUT / app_name(shot))
                written += 1
            else:
                missing.append(shot)
            if sid and sid not in rendered:
                print(f'Rendering design {sid}...', flush=True)
                render(edge, page, work, sec, sid, args.light).save(OUT / proto_name(sid), optimize=True)
                rendered.add(sid)

    write_hub(hub, titles)
    print(f'Wrote {written} app shots, {len(rendered)} design screens and the hub: {OUT / "index.html"}')
    if missing:
        print('No app screenshot for: ' + ', '.join(sorted(set(missing)))
              + ' (run: flutter test test/screenshots)')


if __name__ == '__main__':
    main()
