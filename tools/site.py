"""Compile the Enchant showcase and keep the book as a separate journal."""
import json, os, re, subprocess
from html import escape
from pathlib import Path
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

root = Path(__file__).resolve().parents[1]
out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
repo = 'https://github.com/undefine-org/stellar'
html = (root / 'research/2612-stellar-together.html').read_text()
for link in ('../JOBS.md', '../README.md', '2612-stellar-plan.ec.org', '2612-the-life-of-a-run.ec.org'):
    path = (root/'research'/link).resolve().relative_to(root)
    assert (root/path).exists()
    html = html.replace(f'href="{link}"', f'href="{repo}/blob/main/{path}"')
html = html.replace('</header>', f'''<p><a href="./">Stellar</a> · <a href="#take-a-turn">Run the tour</a> · <a href="{repo}/releases">Releases</a> · <a href="{repo}">Source</a></p></header>''')
html = html.replace('On a Linux computer with Nix and this project, open the project folder in a terminal and enter this line instead.', 'On x86-64 Linux with Nix flakes enabled, enter this line in a terminal.')
html = html.replace(' run .#stellar ', ' run github:undefine-org/stellar/v0.1.0#stellar ')
assert 'github:undefine-org/stellar/v0.1.0#stellar' in html
(out/'journal.html').write_text(html)
(out/'.nojekyll').touch()


def markup(node):
    """Serialize Enchant UI's normalized web tree."""
    if isinstance(node, str):
        return escape(node)
    tag, attrs, *children = node
    props = ''.join(f' {k}="{escape(v)}"' for k, v in attrs.items() if v is not None)
    if tag == 'br':
        return '<br>'
    return f'<{tag}{props}>' + ''.join(map(markup, children)) + f'</{tag}>'


source = root / 'site.ec.org'
ec = os.environ.get('EC') or os.environ.get('LOOM_TUI_EC') or 'enchant-native'
stellar = os.environ.get('STELLAR_BIN', str(root/'result/bin/stellar'))


def capture(route):
    # Each command starts and closes a separate temporary Stellar workspace.
    return subprocess.check_output([stellar, 'tour', route], text=True, timeout=240)


sys.path.insert(0, str(root / 'test'))
from release import exercise

with tempfile.TemporaryDirectory(prefix='stellar-scene-') as tmp, ThreadPoolExecutor(max_workers=2) as pool:
    tours = pool.map(capture, ['room', 'groups'])
    snapshots = exercise(Path(stellar).resolve(), Path(tmp))
    room, groups = tours
env = dict(os.environ, STELLAR_ROOM_RUN=room, STELLAR_GROUPS_RUN=groups,
           STELLAR_HANDOFF=json.dumps(snapshots))
model = json.loads(subprocess.check_output([ec, 'run', source], cwd=root, env=env))
(out/'scenario.json').write_text(json.dumps(model['runs'], indent=2) + '\n')
template, = re.findall(r'^#\+begin_export html\n(.*?)^#\+end_export', source.read_text(), re.M | re.S)
page = template.replace('<!--views-->', ''.join(map(markup, model.pop('pages'))))
page = page.replace('<!--messages-->', ''.join(map(markup, model.pop('messages'))))
(out/'index.html').write_text(page.replace('/*sky*/', json.dumps(model, separators=(',', ':'))))
