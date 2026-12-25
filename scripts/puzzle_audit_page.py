"""Knightly: the puzzle flows audit as a page: docs/puzzle_flows.md with the screenshots of each
screen, written to build/puzzle_audit/index.html.

  flutter test test/screenshots/puzzle_screens_test.dart test/screenshots/puzzle_audit_test.dart
  python scripts/puzzle_audit_page.py

Needs the markdown package (pip install markdown).
"""

import html
from pathlib import Path

import markdown

ROOT = Path(__file__).resolve().parent.parent
SHOTS = ROOT / 'build' / 'screenshots'
OUT = ROOT / 'build' / 'puzzle_audit'

# Each screen of the audit and its screenshots: (file, caption).
SCREENS = [
    ('1 · Review (your puzzles)', 'view/training/training_session_screen.dart', [
        ('01-review-mistake', 'Find the move'),
        ('02-wrong', 'Wrong: not played'),
        ('03-solution-shown', 'Solution shown'),
        ('04-right-after-miss', 'Right, after a miss'),
        ('06-ct-to-play', 'Imported (Chess Tempo)'),
        ('07-ct-next-move', 'A line: next move'),
        ('09-missed-comes-back', 'Missed, back at the end'),
        ('10-solved', 'Solved'),
        ('11-end-sheet', 'End early?'),
        ('13-done-for-today', 'Summary'),
    ]),
    ('2 · Weekly review › Redo', 'view/review/redo_screen.dart', [
        ('a06-redo', 'Find the move'),
        ('a07-redo-wrong', 'Wrong: played and answered'),
        ('a08-redo-answered', 'Found, the second time'),
    ]),
    ('3 · A puzzle\'s page', 'view/training/puzzle_detail_screen.dart', [
        ('a09-puzzle-detail', 'Not a solving screen'),
    ]),
    ('5 · Book: Guess the move', 'view/book/book_board_panel.dart', [
        ('a10-book-guess', 'Your guess'),
        ('a11-book-guess-wrong', 'The book plays…'),
    ]),
    ('9 · Lichess puzzle', 'view/puzzle/puzzle_screen.dart', [
        ('a01-lichess-puzzle', 'Your turn'),
        ('a02-lichess-wrong', 'That\'s not the move'),
        ('a03-lichess-after-wrong', 'Taken back'),
    ]),
    ('10 · Puzzle Streak', 'view/puzzle/streak_screen.dart', [('a04-streak', 'Your turn')]),
    ('11 · Puzzle Storm', 'view/puzzle/storm_screen.dart', [('a05-storm', 'Move to start')]),
]

CSS = '''
body{margin:0;background:#111110;color:#EDECE6;font:15px/1.5 system-ui,sans-serif}
main{max-width:1500px;margin:0 auto;padding:32px 28px 80px}
h1,h2{font-family:Georgia,serif;font-weight:500}
h1{font-size:34px;margin:0 0 6px} h2{font-size:24px;margin:44px 0 4px}
h3{font-size:17px;margin:28px 0 6px}
a{color:#8197FF} code{font-family:Consolas,monospace;font-size:13px;color:#A3A199}
table{border-collapse:collapse;width:100%;font-size:13.5px;margin:10px 0}
th,td{border-bottom:1px solid #2E2E2A;padding:7px 9px;text-align:left;vertical-align:top}
th{color:#A3A199;font-weight:600}
nav{position:sticky;top:0;background:#111110;padding:10px 0;border-bottom:1px solid #2E2E2A;
  display:flex;gap:16px;flex-wrap:wrap;font-size:13.5px;z-index:2}
.file{color:#A3A199;font-size:13px}
.shots{display:flex;gap:18px;overflow-x:auto;padding:12px 0 6px}
figure{margin:0;flex:none;width:250px}
figure img{width:250px;border-radius:14px;border:1px solid #2E2E2A;cursor:zoom-in}
figcaption{font-size:12.5px;color:#A3A199;margin-top:6px}
.missing{width:250px;height:540px;border:1px dashed #3C3C37;border-radius:14px;display:flex;
  align-items:center;justify-content:center;color:#77756E;font-size:12px;text-align:center}
#zoom{position:fixed;inset:0;background:rgba(0,0,0,.85);display:none;align-items:center;
  justify-content:center;z-index:9;cursor:zoom-out}
#zoom img{max-height:94vh;border-radius:16px}
'''


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    doc = markdown.markdown(
        (ROOT / 'docs' / 'puzzle_flows.md').read_text(encoding='utf-8'), extensions=['tables'])
    parts = []
    for title, file, shots in SCREENS:
        anchor = title.split(' ')[0]
        figs = []
        for name, caption in shots:
            png = SHOTS / f'{name}.png'
            if png.exists():
                src = f'../screenshots/{name}.png?v={int(png.stat().st_mtime)}'
                figs.append(f'<figure><img src="{src}" loading="lazy" alt="{html.escape(caption)}">'
                            f'<figcaption>{html.escape(caption)}</figcaption></figure>')
            else:
                figs.append(f'<div class="missing">{name}.png<br>not rendered yet</div>')
        parts.append(f'<h3 id="s{anchor}">{html.escape(title)} <span class="file">'
                     f'lib/src/{file}</span></h3><div class="shots">{"".join(figs)}</div>')
    nav = ''.join(f'<a href="#s{t.split(" ")[0]}">{html.escape(t)}</a>' for t, _, _ in SCREENS)
    page = (
        '<!doctype html><meta charset="utf-8"><title>Knightly · puzzle flows</title>'
        f'<style>{CSS}</style><main><nav><b>Screens</b>{nav}<a href="#doc">The audit</a></nav>'
        '<h1>Puzzle flows</h1><p class="file">Every screen that asks for a move, as the app draws '
        'it today. Tap a screenshot to enlarge it.</p>'
        '<h2>Screenshots</h2>' + ''.join(parts) +
        f'<div id="doc">{doc}</div></main>'
        '<div id="zoom"><img></div><script>'
        'var z=document.getElementById("zoom");'
        'document.querySelectorAll("figure img").forEach(function(i){i.onclick=function(){'
        'z.firstChild.src=i.src;z.style.display="flex"}});z.onclick=function(){z.style.display="none"}'
        '</script>'
    )
    (OUT / 'index.html').write_text(page, encoding='utf-8')
    print(OUT / 'index.html')


if __name__ == '__main__':
    main()
